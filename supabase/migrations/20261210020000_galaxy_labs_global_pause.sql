-- Persistent owner-only pause for every community connection, including new enrollments.
create table if not exists public.galaxy_labs_global_control(
 id boolean primary key default true check(id),paused boolean not null default false,
 revision bigint not null default 0 check(revision>=0),updated_at timestamptz not null default clock_timestamp()
);
insert into public.galaxy_labs_global_control(id) values(true) on conflict do nothing;
alter table public.galaxy_labs_global_control enable row level security;
revoke all on public.galaxy_labs_global_control from public,anon,authenticated;
grant all on public.galaxy_labs_global_control to service_role;

create or replace function public.galaxy_labs_guard_global_pause() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if coalesce((select paused from galaxy_labs_global_control where id),false) then
  if tg_table_name='galaxy_labs_connections' then
   if new.desired_state='active' then
    if tg_op='INSERT' then new.desired_state:='paused';else raise exception 'GLOBAL_PAUSED';end if;
   end if;
  elsif tg_table_name='galaxy_trade_preferences' then
   if new.auto_paused=false and exists(select 1 from galaxy_labs_connections where id::text=new.scope) then
    if tg_op='INSERT' then new.auto_paused:=true;else raise exception 'GLOBAL_PAUSED';end if;
   end if;
  end if;
 end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_global_entry_guard on public.galaxy_labs_connections;
create trigger galaxy_labs_global_entry_guard before insert or update of desired_state on public.galaxy_labs_connections
 for each row execute function public.galaxy_labs_guard_global_pause();
drop trigger if exists galaxy_labs_global_preference_guard on public.galaxy_trade_preferences;
create trigger galaxy_labs_global_preference_guard before insert or update of auto_paused on public.galaxy_trade_preferences
 for each row execute function public.galaxy_labs_guard_global_pause();

create or replace function public.galaxy_labs_seed_global_preference() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if (select paused from galaxy_labs_global_control where id) then
  insert into galaxy_trade_preferences(scope,auto_paused) values(new.id::text,true) on conflict do nothing;
 end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_global_preference_seed on public.galaxy_labs_connections;
create trigger galaxy_labs_global_preference_seed after insert on public.galaxy_labs_connections
 for each row execute function public.galaxy_labs_seed_global_preference();

do $$begin
 if to_regprocedure('public.get_galaxy_labs_before_global_pause()') is null then alter function public.get_galaxy_labs() rename to get_galaxy_labs_before_global_pause;end if;
 if to_regprocedure('public.get_galaxy_labs_admin_before_global_pause()') is null then alter function public.get_galaxy_labs_admin() rename to get_galaxy_labs_admin_before_global_pause;end if;
 if to_regprocedure('public.get_galaxy_trade_control_before_global_pause(text)') is null then alter function public.get_galaxy_trade_control(text) rename to get_galaxy_trade_control_before_global_pause;end if;
 if to_regprocedure('public.get_galaxy_trade_control_jobs_before_global_pause()') is null then alter function public.get_galaxy_trade_control_jobs() rename to get_galaxy_trade_control_jobs_before_global_pause;end if;
end;$$;

create or replace function public.get_galaxy_labs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 return get_galaxy_labs_before_global_pause()||jsonb_build_object('globalPaused',(select paused from galaxy_labs_global_control where id));
end;$$;

create or replace function public.galaxy_labs_global_pause_state() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare control galaxy_labs_global_control; total integer;confirmed integer;excluded integer;
begin
 select * into control from galaxy_labs_global_control where id;
 select count(*) into excluded from galaxy_labs_connections where desired_state='disconnected' or expires_at<=clock_timestamp();
 select count(*),count(*) filter(where c.last_heartbeat_at>clock_timestamp()-interval '15 seconds'
  and c.heartbeat->'commandVersion'=to_jsonb(c.version) and c.heartbeat->'entryEnabled'=to_jsonb(not control.paused)
  and r.as_of>clock_timestamp()-interval '10 seconds' and r.payload->'tradeControl'->'version'='2'::jsonb
  and r.payload->'tradeControl'->'autoPaused'=to_jsonb(control.paused)
  and r.payload->'tradeControl'->'preferenceRevision'=to_jsonb(coalesce(p.revision,0)))
 into total,confirmed from galaxy_labs_connections c
 left join galaxy_trade_preferences p on p.scope=c.id::text
 left join macro_news_runtime r on r.connection_id=c.id and r.target='slot-'||c.slot::text
 where c.desired_state<>'disconnected' and (control.paused or c.expires_at is null or c.expires_at>clock_timestamp());
 return jsonb_build_object('paused',control.paused,'revision',control.revision,'updatedAt',control.updated_at,
  'total',total,'confirmed',confirmed,'pending',total-confirmed,'excluded',excluded);
end;$$;

create or replace function public.get_galaxy_labs_admin() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if not is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED';end if;
 return get_galaxy_labs_admin_before_global_pause()||jsonb_build_object('globalControl',galaxy_labs_global_pause_state());
end;$$;

create or replace function public.get_galaxy_trade_control(p_scope text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snapshot jsonb;blocked boolean;
begin
 snapshot:=get_galaxy_trade_control_before_global_pause(p_scope);
 blocked:=exists(select 1 from galaxy_labs_connections where id::text=p_scope) and (select paused from galaxy_labs_global_control where id);
 return snapshot||jsonb_build_object('globalPaused',blocked,'autoPaused',blocked or coalesce((snapshot->>'autoPaused')::boolean,false));
end;$$;

create or replace function public.get_galaxy_trade_control_jobs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare jobs jsonb;
begin
 jobs:=get_galaxy_trade_control_jobs_before_global_pause();
 -- The independent gate covers concurrent enrollment/resume, missing preferences and reconnection.
 return (select coalesce(jsonb_agg(j.value||jsonb_build_object('autoPaused',
  coalesce((j.value->>'autoPaused')::boolean,false) or ((select paused from galaxy_labs_global_control where id)
  and exists(select 1 from galaxy_labs_connections c where c.id::text=j.value->>'scope')))),'[]'::jsonb) from jsonb_array_elements(jobs) j);
end;$$;

create or replace function public.admin_set_galaxy_labs_global_pause(p_paused boolean,p_revision bigint) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare control galaxy_labs_global_control;
begin
 perform require_registered_member();if not is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED';end if;
 if p_paused is null or p_revision is null or p_revision<0 then raise exception 'INVALID_REQUEST';end if;
 perform pg_advisory_xact_lock(20261206,5);
 select * into control from galaxy_labs_global_control where id for update;
 if p_revision<>control.revision then
  if p_paused=control.paused then return get_galaxy_labs_admin();end if;
  raise exception 'STATE_CHANGED';
 end if;
 if p_paused=control.paused then return get_galaxy_labs_admin();end if;
 update galaxy_labs_global_control set paused=p_paused,revision=revision+1,updated_at=clock_timestamp() where id;
 -- Preserve hold_break_even and volume; explicit resume lifts individual pauses only on eligible accounts.
 insert into galaxy_trade_preferences(scope,auto_paused)
 select id::text,p_paused from galaxy_labs_connections where desired_state<>'disconnected'
  and (p_paused or expires_at is null or expires_at>clock_timestamp())
 on conflict(scope) do update set auto_paused=excluded.auto_paused,revision=galaxy_trade_preferences.revision+1,updated_at=clock_timestamp();
 update galaxy_labs_connections set desired_state=case when p_paused then 'paused' else 'active' end,
  status=case when status='error' then status else 'provisioning' end,
  message_code=case when status='error' then message_code else 'PROVISIONING' end,
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
 where desired_state<>'disconnected' and (p_paused or expires_at is null or expires_at>clock_timestamp())
  and desired_state<>case when p_paused then 'paused' else 'active' end;
 update galaxy_trade_control_runtime set hot_until=greatest(coalesce(hot_until,clock_timestamp()),clock_timestamp()+interval '60 seconds') where id;
 return get_galaxy_labs_admin();
end;$$;

revoke all on function public.galaxy_labs_guard_global_pause(),public.galaxy_labs_seed_global_preference(),public.galaxy_labs_global_pause_state(),public.get_galaxy_labs_before_global_pause(),public.get_galaxy_labs_admin_before_global_pause(),public.get_galaxy_trade_control_before_global_pause(text),public.get_galaxy_trade_control_jobs_before_global_pause(),public.get_galaxy_labs(),public.get_galaxy_labs_admin(),public.get_galaxy_trade_control(text),public.get_galaxy_trade_control_jobs(),public.admin_set_galaxy_labs_global_pause(boolean,bigint) from public,anon,authenticated;
grant execute on function public.get_galaxy_labs(),public.get_galaxy_labs_admin(),public.get_galaxy_trade_control(text),public.admin_set_galaxy_labs_global_pause(boolean,bigint) to authenticated;
grant execute on function public.get_galaxy_trade_control_jobs() to service_role;
notify pgrst,'reload schema';
