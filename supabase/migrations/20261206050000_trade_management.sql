-- Member-owned stop preference and owner-only, exact-position profit close requests.
create table if not exists public.galaxy_trade_preferences(
 scope text primary key, hold_break_even boolean not null default false,
 revision bigint not null default 1 check(revision>0), updated_at timestamptz not null default clock_timestamp()
);
create table if not exists public.galaxy_trade_close_requests(
 id uuid primary key default gen_random_uuid(),scope text not null,requested_by uuid not null,
 identity_key text not null check(identity_key ~ '^[a-f0-9]{64}$'),
 position_id text not null check(position_id ~ '^[1-9][0-9]{0,19}$'),
 ticket text not null check(ticket ~ '^[1-9][0-9]{0,19}$'),
 created_at timestamptz not null default clock_timestamp(),expires_at timestamptz not null default clock_timestamp()+interval '30 seconds'
);
create index if not exists galaxy_trade_close_scope on public.galaxy_trade_close_requests(scope,created_at desc);
alter table public.galaxy_trade_close_requests add column if not exists result text check(result in ('CLOSED','UNCONFIRMED','EXPIRED','POSITION_CHANGED','QUOTE_UNAVAILABLE','NOT_IN_PROFIT','TRADING_UNAVAILABLE'));
alter table public.galaxy_trade_close_requests add column if not exists acknowledged_at timestamptz;
alter table public.galaxy_trade_preferences enable row level security;
alter table public.galaxy_trade_close_requests enable row level security;
revoke all on public.galaxy_trade_preferences,public.galaxy_trade_close_requests from public,anon,authenticated;
grant all on public.galaxy_trade_preferences,public.galaxy_trade_close_requests to service_role;

create or replace function public.galaxy_trade_target(p_scope text) returns text
language plpgsql security definer set search_path=public,pg_temp as $$
declare member_id uuid; target_name text;
begin
 member_id:=require_registered_member();
 if p_scope in ('owner-demo','owner-real') then
  if not is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED';end if;
  return p_scope;
 end if;
 select 'slot-'||c.slot::text into target_name from galaxy_labs_connections c
  where c.id::text=p_scope and c.status<>'disconnected' and (c.user_id=member_id or is_galaxy_labs_admin());
 if target_name is null then raise exception 'CONNECTION_NOT_FOUND';end if;
 return target_name;
end;$$;

create or replace function public.get_galaxy_trade_control(p_scope text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare target_name text; r public.macro_news_runtime; preference public.galaxy_trade_preferences; command public.galaxy_trade_close_requests;
 can_configure boolean;
begin
 target_name:=galaxy_trade_target(p_scope);
 select * into r from macro_news_runtime where target=target_name
  and (p_scope in ('owner-demo','owner-real') or connection_id::text=p_scope);
 select * into preference from galaxy_trade_preferences where scope=p_scope;
 select * into command from galaxy_trade_close_requests where scope=p_scope order by created_at desc limit 1;
 can_configure:=p_scope in ('owner-demo','owner-real') or exists(select 1 from galaxy_labs_connections where id::text=p_scope and user_id=auth.uid());
 return jsonb_build_object('serverNow',clock_timestamp(),'scope',p_scope,'canClose',is_galaxy_labs_admin(),'canConfigure',can_configure,
  'holdBreakEven',coalesce(preference.hold_break_even,false),'revision',coalesce(preference.revision,0),
  'fresh',coalesce(r.as_of>clock_timestamp()-interval '30 seconds',false),'asOf',r.as_of,
  'identityKey',r.payload->'identityKey','control',r.payload->'tradeControl',
  'command',case when command.id is null then null else jsonb_build_object('id',command.id,
   'status',case when command.result is not null then command.result
    when r.payload->'tradeControl'->>'lastRequest'=command.id::text then r.payload->'tradeControl'->>'lastResult'
    when command.expires_at<clock_timestamp() then 'EXPIRED' else 'PENDING' end) end);
end;$$;

create or replace function public.set_galaxy_trade_preference(p_scope text,p_hold boolean) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snapshot jsonb;
begin
 perform pg_advisory_xact_lock(20261206,5);
 snapshot:=get_galaxy_trade_control(p_scope);
 if snapshot->'canConfigure' is distinct from 'true'::jsonb then raise exception 'ACCESS_DENIED';end if;
 if p_hold is null then raise exception 'INVALID_REQUEST';end if;
 if snapshot->'fresh' is distinct from 'true'::jsonb or not coalesce(snapshot->>'identityKey' ~ '^[a-f0-9]{64}$',false) then raise exception 'WORKER_OFFLINE';end if;
 insert into galaxy_trade_preferences(scope,hold_break_even) values(p_scope,p_hold)
 on conflict(scope) do update set hold_break_even=excluded.hold_break_even,revision=galaxy_trade_preferences.revision+1,updated_at=clock_timestamp()
 where galaxy_trade_preferences.hold_break_even is distinct from excluded.hold_break_even;
 return get_galaxy_trade_control(p_scope);
end;$$;

create or replace function public.request_galaxy_profit_close(p_scope text,p_ticket text,p_position_id text,p_identity_key text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snapshot jsonb; position jsonb;
begin
 perform require_registered_member();
 if not is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED';end if;
 perform pg_advisory_xact_lock(20261206,5);
 snapshot:=get_galaxy_trade_control(p_scope);position:=snapshot->'control'->'position';
 if snapshot->'fresh' is distinct from 'true'::jsonb or snapshot->'control'->'version' is distinct from '1'::jsonb then raise exception 'WORKER_OFFLINE';end if;
 if p_ticket is null or p_position_id is null or p_identity_key is null or
  position->>'ticket' is distinct from p_ticket or position->>'positionId' is distinct from p_position_id or
  snapshot->>'identityKey' is distinct from p_identity_key then raise exception 'POSITION_CHANGED';end if;
 if position->'inProfit' is distinct from 'true'::jsonb or jsonb_typeof(position->'net') is distinct from 'number'
  or not coalesce((position->>'net')::numeric between 0.000000001 and 1000000000000,false) then raise exception 'NOT_IN_PROFIT';end if;
 if exists(select 1 from galaxy_trade_close_requests where scope=p_scope and result is null and expires_at>clock_timestamp()
  and id::text is distinct from snapshot->'control'->>'lastRequest') then raise exception 'CLOSE_PENDING';end if;
 insert into galaxy_trade_close_requests(scope,requested_by,identity_key,position_id,ticket)
 values(p_scope,auth.uid(),p_identity_key,p_position_id,p_ticket);
 return get_galaxy_trade_control(p_scope);
end;$$;

create or replace function public.get_galaxy_trade_control_jobs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare jobs jsonb;
begin
 update galaxy_trade_close_requests q set result=r.payload->'tradeControl'->>'lastResult',acknowledged_at=clock_timestamp()
 from macro_news_runtime r where q.result is null and q.scope=coalesce(r.connection_id::text,r.target)
  and q.id::text=r.payload->'tradeControl'->>'lastRequest' and q.identity_key=r.payload->>'identityKey'
  and r.as_of>clock_timestamp()-interval '30 seconds'
  and r.payload->'tradeControl'->>'lastResult' in ('CLOSED','UNCONFIRMED','EXPIRED','POSITION_CHANGED','QUOTE_UNAVAILABLE','NOT_IN_PROFIT','TRADING_UNAVAILABLE');
 select coalesce(jsonb_agg(jsonb_build_object('scope',s.scope,'target',r.target,'connectionId',r.connection_id,
  'identityKey',r.payload->'identityKey','holdBreakEven',coalesce(p.hold_break_even,false),'revision',coalesce(p.revision,0),
  'command',case when command.id is null then null else jsonb_build_object('id',command.id,'ticket',command.ticket,
   'positionId',command.position_id,'identityKey',command.identity_key,'expiresAt',extract(epoch from command.expires_at)::bigint) end)),'[]'::jsonb) into jobs
 from macro_news_runtime r
 left join galaxy_labs_connections c on c.id=r.connection_id and r.target='slot-'||c.slot::text and c.status<>'disconnected'
 cross join lateral (select case when r.target in ('owner-demo','owner-real') then r.target else c.id::text end scope) s
 left join galaxy_trade_preferences p on p.scope=s.scope
 left join lateral(select * from galaxy_trade_close_requests q where q.scope=s.scope and q.result is null and q.expires_at>clock_timestamp()
   and q.identity_key=r.payload->>'identityKey' order by q.created_at desc limit 1) command on true
 where s.scope is not null and r.as_of>clock_timestamp()-interval '30 seconds' and r.payload->'tradeControl'->'version'='1'::jsonb;
 return jobs;
end;
$$;
revoke all on function public.galaxy_trade_target(text),public.get_galaxy_trade_control(text),public.set_galaxy_trade_preference(text,boolean),public.request_galaxy_profit_close(text,text,text,text),public.get_galaxy_trade_control_jobs() from public,anon,authenticated;
grant execute on function public.get_galaxy_trade_control(text),public.set_galaxy_trade_preference(text,boolean),public.request_galaxy_profit_close(text,text,text,text) to authenticated;
grant execute on function public.get_galaxy_trade_control_jobs() to service_role;
notify pgrst,'reload schema';
