-- Private, durable Labs telemetry. This never alters trading permissions or owner terminals.
create table if not exists public.galaxy_labs_analytics_accounts (
 connection_id uuid primary key,
 user_id uuid not null references public.profiles(id) on delete cascade,
 login text not null,account_type text not null,server text not null,
 created_at timestamptz not null,disconnected_at timestamptz,
 first_verified_at timestamptz,last_seen_at timestamptz,status text not null default 'pending',
 metrics jsonb,metrics_as_of bigint
);
create table if not exists public.galaxy_labs_analytics_daily (
 connection_id uuid not null references public.galaxy_labs_analytics_accounts(connection_id) on delete cascade,
 day date not null,metrics jsonb not null,as_of bigint not null,primary key(connection_id,day)
);
create table if not exists public.galaxy_labs_analytics_activity (
 id bigint generated always as identity primary key,
 connection_id uuid not null references public.galaxy_labs_analytics_accounts(connection_id) on delete cascade,
 state text not null check(state in ('active','paused')),
 started_at timestamptz not null,last_seen_at timestamptz not null,ended_at timestamptz
);
create index if not exists galaxy_labs_analytics_activity_lookup on public.galaxy_labs_analytics_activity(connection_id,started_at desc);
create table if not exists public.galaxy_labs_analytics_events (
 id bigint generated always as identity primary key,
 connection_id uuid not null references public.galaxy_labs_analytics_accounts(connection_id) on delete cascade,
 at timestamptz not null default clock_timestamp(),kind text not null,state text not null
);
create index if not exists galaxy_labs_analytics_events_lookup on public.galaxy_labs_analytics_events(connection_id,at desc);
alter table public.galaxy_labs_analytics_accounts enable row level security;
alter table public.galaxy_labs_analytics_daily enable row level security;
alter table public.galaxy_labs_analytics_activity enable row level security;
alter table public.galaxy_labs_analytics_events enable row level security;
revoke all on public.galaxy_labs_analytics_accounts,public.galaxy_labs_analytics_daily,public.galaxy_labs_analytics_activity,public.galaxy_labs_analytics_events from public,anon,authenticated;
grant all on public.galaxy_labs_analytics_accounts,public.galaxy_labs_analytics_daily,public.galaxy_labs_analytics_activity,public.galaxy_labs_analytics_events to service_role;

create or replace function public.observe_galaxy_lab_activity(p_id uuid,p_state text,p_at timestamptz) returns void
language plpgsql security definer set search_path=public as $$
declare v_last public.galaxy_labs_analytics_activity;
begin
 select * into v_last from public.galaxy_labs_analytics_activity where connection_id=p_id order by started_at desc,id desc limit 1 for update;
 if found and v_last.ended_at is null and v_last.state=p_state and p_at-v_last.last_seen_at<=interval '30 seconds' then
  update public.galaxy_labs_analytics_activity set last_seen_at=greatest(last_seen_at,p_at) where id=v_last.id;
 else
  if v_last.id is not null and v_last.ended_at is null then
   update public.galaxy_labs_analytics_activity set ended_at=least(p_at,last_seen_at+interval '30 seconds') where id=v_last.id;
  end if;
  insert into public.galaxy_labs_analytics_activity(connection_id,state,started_at,last_seen_at) values(p_id,p_state,p_at,p_at);
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(p_id,p_at,'verified',p_state);
 end if;
end;$$;

create or replace function public.track_galaxy_lab_analytics() returns trigger
language plpgsql security definer set search_path=public,auth as $$
declare v_first timestamptz;v_count integer;v_kind text;v_now timestamptz:=clock_timestamp();
begin
 if tg_op='DELETE' then
  update public.galaxy_labs_analytics_accounts set disconnected_at=v_now,status='disconnected' where connection_id=old.id;
  update public.galaxy_labs_analytics_activity set ended_at=least(v_now,last_seen_at+interval '30 seconds') where connection_id=old.id and ended_at is null;
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(old.id,v_now,'disconnected','disconnected');
  return old;
 end if;
 insert into public.galaxy_labs_analytics_accounts(connection_id,user_id,login,account_type,server,created_at,status,last_seen_at)
 values(new.id,new.user_id,new.login,new.account_type,new.server,new.created_at,new.status,new.last_heartbeat_at)
 on conflict(connection_id) do update set status=excluded.status,last_seen_at=excluded.last_seen_at;
 if tg_op='INSERT' then
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(new.id,v_now,'reserved','pending');
 elsif old.desired_state is distinct from new.desired_state then
  v_kind:=case when new.desired_state='disconnected' then 'requested_disconnect'
   when new.desired_state='paused' and new.expires_at is not null and new.expires_at<=v_now then 'expired'
   when new.desired_state='paused' then 'requested_pause' else 'requested_resume' end;
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(new.id,v_now,v_kind,new.desired_state);
 end if;
 -- last_heartbeat_at is advanced only by the fenced runtime-proof validator.
 if new.status in ('active','paused') and new.last_heartbeat_at is not null
  and (tg_op='INSERT' or old.last_heartbeat_at is distinct from new.last_heartbeat_at)
  and new.last_heartbeat_at>=v_now-interval '30 seconds'
  and new.heartbeat->>'commandVersion'=new.version::text
  and new.heartbeat->>'login'=new.login and new.heartbeat->>'server'=new.server
  and new.heartbeat->'entryEnabled'=to_jsonb(new.status='active') then
  perform public.observe_galaxy_lab_activity(new.id,new.status,new.last_heartbeat_at);
  if new.status='active' then
   update public.galaxy_labs_analytics_accounts set first_verified_at=v_now
    where connection_id=new.id and first_verified_at is null returning first_verified_at into v_first;
   if v_first is not null then
    select count(*) into v_count from public.galaxy_labs_connections;
    insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id)
    select u.id,new.user_id,'GALAXY_LABS_CONNECTED','Galaxy Labs · cuenta conectada',
     coalesce(nullif(p.username,''),nullif(p.name,''),'Miembro Galaxy')||' conectó la cuenta '||new.login||' ('||upper(new.account_type)||'). Bot verificado en XAUUSD / M5. Cupos disponibles: '||greatest(0,2-v_count)::text||' de 2.',
     'GalaxyLabs',new.id
    from auth.users u join public.profiles admin on admin.id=u.id join public.profiles p on p.id=new.user_id
    where lower(u.email)='elkin56ty@gmail.com' and admin.status='ACTIVE' and not admin.is_guest;
   end if;
  end if;
 end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_analytics_tracking on public.galaxy_labs_connections;
create trigger galaxy_labs_analytics_tracking after insert or update or delete on public.galaxy_labs_connections for each row execute function public.track_galaxy_lab_analytics();
-- Backfill metadata only; no invented activity or retroactive success notification.
insert into public.galaxy_labs_analytics_accounts(connection_id,user_id,login,account_type,server,created_at,status,last_seen_at)
 select id,user_id,login,account_type,server,created_at,status,last_heartbeat_at from public.galaxy_labs_connections on conflict(connection_id) do nothing;

-- Preserve all pre-existing notification categories and their delivery semantics.
create or replace function public.queue_notification_push() returns trigger
language plpgsql security definer set search_path=public as $$
begin
 if new.type in ('DIRECT_MESSAGE','MEETING_AVAILABLE','MEETING_INVITE','MEETING_ADMITTED','GALAXY_LABS_CONNECTED') then
  insert into public.push_delivery_jobs(notification_id,subscription_id)
   select new.id,s.id from public.push_subscriptions s join public.profiles p on p.id=s.user_id
   where s.user_id=new.user_id and p.status='ACTIVE' and not p.is_guest on conflict do nothing;
  perform public.dispatch_pending_push();
 end if;
 return new;
end;$$;

-- Enrich leased jobs without changing the existing allocation/expiry validator.
do $$begin
 if to_regprocedure('public.claim_galaxy_lab_jobs_before_analytics()') is null then
  alter function public.claim_galaxy_lab_jobs() rename to claim_galaxy_lab_jobs_before_analytics;
 end if;
end;$$;
create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_result jsonb;v_jobs jsonb;
begin
 v_result:=public.claim_galaxy_lab_jobs_before_analytics();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('createdAt',c.created_at) order by c.slot),'[]'::jsonb) into v_jobs
  from jsonb_array_elements(v_result->'jobs') j join public.galaxy_labs_connections c on c.id=(j.value->>'id')::uuid;
 return v_result||jsonb_build_object('jobs',v_jobs);
end;$$;

create or replace function public.valid_galaxy_lab_statistics(p_value jsonb) returns boolean
language plpgsql immutable set search_path=public as $$
declare v_key text;
begin
 if jsonb_typeof(p_value) is distinct from 'object' then return false;end if;
 foreach v_key in array array['netProfit','grossProfit','grossLoss','commission','swap','fees'] loop
  if jsonb_typeof(p_value->v_key) is distinct from 'number' or abs((p_value->>v_key)::numeric)>1e12 then return false;end if;
 end loop;
 foreach v_key in array array['closedTrades','winningTrades','losingTrades','breakevenTrades'] loop
  if jsonb_typeof(p_value->v_key) is distinct from 'number' or (p_value->>v_key)::numeric not between 0 and 10000000
   or trunc((p_value->>v_key)::numeric)<>(p_value->>v_key)::numeric then return false;end if;
 end loop;
 return (p_value->>'grossProfit')::numeric>=0 and (p_value->>'grossLoss')::numeric>=0
  and (p_value->>'closedTrades')::numeric=(p_value->>'winningTrades')::numeric+(p_value->>'losingTrades')::numeric+(p_value->>'breakevenTrades')::numeric
  and abs((p_value->>'netProfit')::numeric-((p_value->>'grossProfit')::numeric-(p_value->>'grossLoss')::numeric+(p_value->>'commission')::numeric+(p_value->>'swap')::numeric+(p_value->>'fees')::numeric))<=0.0001;
exception when others then return false;
end;$$;

create or replace function public.ingest_galaxy_lab_analytics(p_id uuid,p_version bigint,p_lease_token uuid,p_heartbeat jsonb,p_analytics jsonb) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections;v_archive public.galaxy_labs_analytics_accounts;v_day jsonb;v_key text;
 v_as_of bigint;v_since bigint;v_now bigint:=floor(extract(epoch from clock_timestamp()));v_date date;v_last date;v_clean jsonb;v_daily jsonb:='[]'::jsonb;
 v_stats text[]:=array['netProfit','grossProfit','grossLoss','commission','swap','fees','closedTrades','winningTrades','losingTrades','breakevenTrades'];
begin
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp()
  then return jsonb_build_object('accepted',false);end if;
 -- Independent telemetry uses the same identity/permission proof as operational success.
 if not coalesce(jsonb_typeof(p_heartbeat->'login')='string' and p_heartbeat->>'login'=v_row.login
  and p_heartbeat->>'server'=v_row.server and p_heartbeat->>'mode'=case when v_row.account_type='real' then '2' else '0' end
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb
  and jsonb_typeof(p_heartbeat->'entryEnabled')='boolean'
  and (v_row.desired_state='active' or p_heartbeat->'entryEnabled'='false'::jsonb),false) then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['mode','period','commandVersion','positions','orders'] loop
  if jsonb_typeof(p_heartbeat->v_key) is distinct from 'number' or trunc((p_heartbeat->>v_key)::numeric)<>(p_heartbeat->>v_key)::numeric
   or (p_heartbeat->>v_key)::numeric<0 or (v_key in ('positions','orders') and (p_heartbeat->>v_key)::numeric>10000) then return jsonb_build_object('accepted',false);end if;
 end loop;
 if jsonb_typeof(p_analytics) is distinct from 'object' or p_analytics->'schemaVersion' is distinct from '1'::jsonb or p_analytics->>'dayBasis' is distinct from 'broker'
  or coalesce(p_analytics->>'currency','')!~'^[A-Z][A-Z0-9]{2,7}$' or not public.valid_galaxy_lab_statistics(p_analytics)
  or jsonb_typeof(p_analytics->'daily') is distinct from 'array' then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['asOf','since','currencyDigits','serverUtcOffsetSeconds','excludedMixedPositions'] loop
  if jsonb_typeof(p_analytics->v_key) is distinct from 'number' or trunc((p_analytics->>v_key)::numeric)<>(p_analytics->>v_key)::numeric then return jsonb_build_object('accepted',false);end if;
 end loop;
 if (p_analytics->>'currencyDigits')::numeric not between 0 and 8 or (p_analytics->>'serverUtcOffsetSeconds')::numeric not between -50400 and 50400
  or (p_analytics->>'excludedMixedPositions')::numeric not between 0 and 10000000 then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['balance','equity','floatingBot'] loop
  if jsonb_typeof(p_analytics->v_key) is distinct from 'number' or abs((p_analytics->>v_key)::numeric)>1e12 then return jsonb_build_object('accepted',false);end if;
 end loop;
 v_as_of:=(p_analytics->>'asOf')::bigint;v_since:=(p_analytics->>'since')::bigint;
 if v_as_of<v_now-90 or v_as_of>v_now+10 or v_since<>floor(extract(epoch from v_row.created_at)) or v_since>v_as_of or jsonb_array_length(p_analytics->'daily')>92 then return jsonb_build_object('accepted',false);end if;
 v_last:=((to_timestamp(v_as_of) at time zone 'UTC')+(p_analytics->>'serverUtcOffsetSeconds')::integer*interval '1 second')::date;
 if (select count(distinct d->>'date') from jsonb_array_elements(p_analytics->'daily') d)<>jsonb_array_length(p_analytics->'daily') then return jsonb_build_object('accepted',false);end if;
 for v_day in select value from jsonb_array_elements(p_analytics->'daily') loop
  if not public.valid_galaxy_lab_statistics(v_day) or coalesce(v_day->>'date','')!~'^\d{4}-\d{2}-\d{2}$' then return jsonb_build_object('accepted',false);end if;
  v_date:=(v_day->>'date')::date;
  if v_date>v_last or v_date<v_last-91 or to_char(v_date,'YYYY-MM-DD')<>v_day->>'date'
   or (v_day->>'closedTrades')::numeric>(p_analytics->>'closedTrades')::numeric then return jsonb_build_object('accepted',false);end if;
  select jsonb_object_agg(key,value) into v_clean from jsonb_each(v_day) where key=any(v_stats||array['date']);
  v_daily:=v_daily||jsonb_build_array(v_clean);
 end loop;
 select jsonb_object_agg(key,value) into v_clean from jsonb_each(p_analytics) where key=any(v_stats||array['schemaVersion','asOf','since','currency','currencyDigits','dayBasis','serverUtcOffsetSeconds','balance','equity','floatingBot','excludedMixedPositions']);
 select * into v_archive from public.galaxy_labs_analytics_accounts where connection_id=p_id for update;
 if v_archive.metrics is not null and v_archive.metrics->>'currency' is distinct from v_clean->>'currency' then return jsonb_build_object('accepted',false);end if;
 if v_archive.metrics_as_of is not null and v_archive.metrics_as_of>=v_as_of then
  return jsonb_build_object('accepted',v_archive.metrics_as_of=v_as_of and v_archive.metrics=v_clean and not exists(
   select 1 from jsonb_array_elements(v_daily) d left join public.galaxy_labs_analytics_daily saved on saved.connection_id=p_id and saved.day=(d->>'date')::date where saved.metrics is distinct from d));
 end if;
 update public.galaxy_labs_analytics_accounts set metrics=v_clean,metrics_as_of=v_as_of where connection_id=p_id;
 for v_day in select value from jsonb_array_elements(v_daily) loop
  insert into public.galaxy_labs_analytics_daily(connection_id,day,metrics,as_of) values(p_id,(v_day->>'date')::date,v_day,v_as_of)
   on conflict(connection_id,day) do update set metrics=excluded.metrics,as_of=excluded.as_of where public.galaxy_labs_analytics_daily.as_of<excluded.as_of;
 end loop;
 return jsonb_build_object('accepted',true);
exception when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow then return jsonb_build_object('accepted',false);
end;$$;

create or replace function public.get_galaxy_labs_analytics(p_period_days integer default 30) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_rows jsonb;v_now timestamptz:=clock_timestamp();v_start timestamptz;
begin
 if not public.is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if p_period_days is null or p_period_days not in (0,7,30,90) then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 v_start:=case when p_period_days=0 then '-infinity'::timestamptz else v_now-make_interval(days=>p_period_days) end;
 with intervals as (
  select a.connection_id,a.state,greatest(a.started_at,v_start) as from_at,
   least(coalesce(a.ended_at,a.last_seen_at+interval '30 seconds'),v_now) as to_at
  from public.galaxy_labs_analytics_activity a
  where a.started_at<=v_now and coalesce(a.ended_at,a.last_seen_at+interval '30 seconds')>=v_start
 ), times as (
  select connection_id,coalesce(sum(greatest(0,extract(epoch from to_at-from_at))) filter(where state='active'),0) as active_seconds,
   coalesce(sum(greatest(0,extract(epoch from to_at-from_at))) filter(where state='paused'),0) as paused_seconds
  from intervals group by connection_id
 ) select coalesce(jsonb_agg(jsonb_build_object(
  'connectionId',a.connection_id,'userId',a.user_id,'name',p.name,'username',p.username,'email',u.email,
  'login',a.login,'accountType',a.account_type,'server',a.server,'createdAt',a.created_at,'disconnectedAt',a.disconnected_at,
  'status',case when a.disconnected_at is not null then 'disconnected' when c.id is not null then public.galaxy_lab_view(c)->>'status' else a.status end,
  'lastSeenAt',a.last_seen_at,'metrics',a.metrics,
  'daily',coalesce((select jsonb_agg(d.metrics order by d.day) from public.galaxy_labs_analytics_daily d where d.connection_id=a.connection_id and (p_period_days=0 or d.day>=(((v_now at time zone 'UTC')+coalesce((a.metrics->>'serverUtcOffsetSeconds')::integer,0)*interval '1 second')::date-(p_period_days-1)))),'[]'::jsonb),
  'activeSeconds',coalesce(t.active_seconds,0),'pausedSeconds',coalesce(t.paused_seconds,0),
  'unobservedSeconds',greatest(0,extract(epoch from least(coalesce(a.disconnected_at,v_now),v_now)-greatest(a.created_at,v_start))-coalesce(t.active_seconds,0)-coalesce(t.paused_seconds,0)),
  'activity',coalesce((select jsonb_agg(jsonb_build_object('state',i.state,'from',i.from_at,'to',i.to_at) order by i.from_at) from (select * from intervals where connection_id=a.connection_id and to_at>=from_at order by from_at desc limit 500) i),'[]'::jsonb),
  'activityTruncated',(select count(*)>500 from intervals where connection_id=a.connection_id),
  'events',coalesce((select jsonb_agg(jsonb_build_object('at',e.at,'kind',e.kind,'state',e.state) order by e.at) from (select * from public.galaxy_labs_analytics_events where connection_id=a.connection_id and at>=v_start order by at desc,id desc limit 200) e),'[]'::jsonb),
  'eventsTruncated',(select count(*)>200 from public.galaxy_labs_analytics_events where connection_id=a.connection_id and at>=v_start)
 ) order by a.created_at desc),'[]'::jsonb) into v_rows
 from public.galaxy_labs_analytics_accounts a join public.profiles p on p.id=a.user_id join auth.users u on u.id=a.user_id
 left join public.galaxy_labs_connections c on c.id=a.connection_id left join times t on t.connection_id=a.connection_id;
 return jsonb_build_object('canAdmin',true,'serverNow',v_now,'periodDays',p_period_days,'accounts',v_rows);
end;$$;

revoke all on function public.observe_galaxy_lab_activity(uuid,text,timestamptz),public.track_galaxy_lab_analytics(),public.queue_notification_push(),public.claim_galaxy_lab_jobs_before_analytics(),public.claim_galaxy_lab_jobs(),public.valid_galaxy_lab_statistics(jsonb),public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb),public.get_galaxy_labs_analytics(integer) from public,anon,authenticated;
grant execute on function public.claim_galaxy_lab_jobs(),public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb) to service_role;
grant execute on function public.get_galaxy_labs_analytics(integer) to authenticated;
notify pgrst,'reload schema';
