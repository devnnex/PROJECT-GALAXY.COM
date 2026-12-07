-- Owner-only market entries, explicit automation pause and a fast control-channel lease.
alter table public.galaxy_trade_preferences add column if not exists auto_paused boolean not null default false;
alter table public.galaxy_trade_close_requests add column if not exists action text not null default 'CLOSE_PROFIT' check(action in ('CLOSE_PROFIT','BUY','SELL'));
alter table public.galaxy_trade_close_requests add column if not exists lot_cap numeric;
alter table public.galaxy_trade_close_requests add column if not exists executed_volume numeric;
alter table public.galaxy_trade_close_requests add column if not exists broker_ticket text;
alter table public.galaxy_trade_close_requests alter column ticket drop not null;
alter table public.galaxy_trade_close_requests alter column position_id drop not null;
alter table public.galaxy_trade_close_requests drop constraint if exists galaxy_trade_close_requests_result_check;
alter table public.galaxy_trade_close_requests add constraint galaxy_trade_close_requests_result_check check(result in
 ('CLOSED','OPENED','UNCONFIRMED','EXPIRED','POSITION_CHANGED','QUOTE_UNAVAILABLE','NOT_IN_PROFIT','TRADING_UNAVAILABLE','EXPOSURE_EXISTS','RISK_REJECTED','NEWS_BLOCKED','LOT_CHANGED','ORDER_REJECTED'));
alter table public.galaxy_trade_close_requests drop constraint if exists galaxy_trade_command_shape;
alter table public.galaxy_trade_close_requests add constraint galaxy_trade_command_shape check(
 (action='CLOSE_PROFIT' and ticket is not null and position_id is not null and lot_cap is null) or
 (action in ('BUY','SELL') and ticket is null and position_id is null and lot_cap is not null and lot_cap>0 and lot_cap<=1000000));
create table if not exists public.galaxy_trade_control_runtime(
 id boolean primary key default true check(id),worker_seen_at timestamptz,hot_until timestamptz
);
insert into public.galaxy_trade_control_runtime(id) values(true) on conflict do nothing;
alter table public.galaxy_trade_control_runtime enable row level security;
revoke all on public.galaxy_trade_control_runtime from public,anon,authenticated;
grant all on public.galaxy_trade_control_runtime to service_role;

do $$begin
 if to_regprocedure('public.get_galaxy_trade_control_before_manual_v2(text)') is null then
  alter function public.get_galaxy_trade_control(text) rename to get_galaxy_trade_control_before_manual_v2;
 end if;
 if to_regprocedure('public.get_galaxy_trade_control_jobs_before_manual_v2()') is null then
  alter function public.get_galaxy_trade_control_jobs() rename to get_galaxy_trade_control_jobs_before_manual_v2;
 end if;
end;$$;

create or replace function public.get_galaxy_trade_control(p_scope text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snapshot jsonb; command public.galaxy_trade_close_requests;
begin
 snapshot:=get_galaxy_trade_control_before_manual_v2(p_scope);
 update galaxy_trade_control_runtime set hot_until=greatest(coalesce(hot_until,clock_timestamp()),clock_timestamp()+interval '30 seconds') where id;
 select * into command from galaxy_trade_close_requests where scope=p_scope order by created_at desc limit 1;
 return snapshot||jsonb_build_object('canOperate',is_galaxy_labs_admin(),
  'autoPaused',coalesce((select auto_paused from galaxy_trade_preferences where scope=p_scope),false),
  'workerOnline',coalesce((select worker_seen_at>clock_timestamp()-interval '3 seconds' from galaxy_trade_control_runtime where id),false),
  'command',case when command.id is null then null else (snapshot->'command')||jsonb_build_object('action',command.action,'volume',command.executed_volume,'ticket',command.broker_ticket) end);
end;$$;

create or replace function public.get_galaxy_trade_controls(p_scopes text[]) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare scope text; snapshots jsonb:='[]'::jsonb;
begin
 perform require_registered_member();
 if coalesce(cardinality(p_scopes),0) not between 1 and 9 then raise exception 'INVALID_REQUEST';end if;
 foreach scope in array p_scopes loop snapshots:=snapshots||jsonb_build_array(get_galaxy_trade_control(scope));end loop;
 return jsonb_build_object('snapshots',snapshots);
end;$$;

create or replace function public.set_galaxy_automation_pause(p_scope text,p_paused boolean) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snapshot jsonb;
begin
 perform require_registered_member();if not is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED';end if;
 perform pg_advisory_xact_lock(20261206,5);snapshot:=get_galaxy_trade_control(p_scope);
 if p_paused is null then raise exception 'INVALID_REQUEST';end if;
 if snapshot->'fresh' is distinct from 'true'::jsonb or snapshot->'control'->'version' is distinct from '2'::jsonb then raise exception 'WORKER_OFFLINE';end if;
 if p_paused is false then
  if exists(select 1 from galaxy_labs_connections where id::text=p_scope and expires_at<=clock_timestamp()) then raise exception 'ACCOUNT_EXPIRED';end if;
  if exists(select 1 from galaxy_labs_connections where id::text=p_scope and desired_state='disconnected') then raise exception 'TRADING_UNAVAILABLE';end if;
  -- Only an explicit owner activation may lift a member pause; a manual exit never does.
  update galaxy_labs_connections set desired_state='active',status='provisioning',message_code='PROVISIONING',version=version+1,
   lease_token=null,lease_until=null,updated_at=clock_timestamp() where id::text=p_scope and desired_state='paused';
 end if;
 insert into galaxy_trade_preferences(scope,auto_paused) values(p_scope,p_paused)
 on conflict(scope) do update set auto_paused=excluded.auto_paused,revision=galaxy_trade_preferences.revision+1,updated_at=clock_timestamp()
 where galaxy_trade_preferences.auto_paused is distinct from excluded.auto_paused;
 return get_galaxy_trade_control(p_scope);
end;$$;

create or replace function public.request_galaxy_manual_entry(p_scope text,p_side text,p_identity_key text,p_request_id uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snapshot jsonb; previous public.galaxy_trade_close_requests; account_expiry timestamptz; cap numeric;
begin
 perform require_registered_member();if not is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED';end if;
 if p_side is null or p_side not in ('BUY','SELL') or p_request_id is null then raise exception 'INVALID_REQUEST';end if;
 perform pg_advisory_xact_lock(20261206,5);snapshot:=get_galaxy_trade_control(p_scope);
 select * into previous from galaxy_trade_close_requests where id=p_request_id;
 if found then
  if previous.requested_by<>auth.uid() or previous.scope<>p_scope or previous.action<>p_side or previous.identity_key is distinct from p_identity_key then raise exception 'INVALID_REQUEST';end if;
  return get_galaxy_trade_control(p_scope);
 end if;
 if snapshot->'fresh' is distinct from 'true'::jsonb or snapshot->'workerOnline' is distinct from 'true'::jsonb or
  snapshot->'control'->'version' is distinct from '2'::jsonb or snapshot->'control'->'ready' is distinct from 'true'::jsonb then raise exception 'WORKER_OFFLINE';end if;
 if p_identity_key is null or p_identity_key is distinct from snapshot->>'identityKey' then raise exception 'POSITION_CHANGED';end if;
 if snapshot->'control'->'accountEnabled' is distinct from 'true'::jsonb then raise exception 'TRADING_UNAVAILABLE';end if;
 if snapshot->'control'->'exposure' is distinct from 'false'::jsonb or snapshot->'control'->'uncertain' is distinct from 'false'::jsonb then raise exception 'EXPOSURE_EXISTS';end if;
 if snapshot->'control'->(case when p_side='BUY' then 'canBuy' else 'canSell' end) is distinct from 'true'::jsonb then raise exception 'TRADING_UNAVAILABLE';end if;
 select expires_at into account_expiry from galaxy_labs_connections where id::text=p_scope;
 if exists(select 1 from galaxy_labs_connections where id::text=p_scope and desired_state='disconnected') then raise exception 'TRADING_UNAVAILABLE';end if;
 if account_expiry is not null and account_expiry<=clock_timestamp() then raise exception 'ACCOUNT_EXPIRED';end if;
 if exists(select 1 from galaxy_trade_close_requests where scope=p_scope and result is null and expires_at>clock_timestamp()) then raise exception 'CLOSE_PENDING';end if;
 cap:=(snapshot->'control'->>'requestedLot')::numeric;
 if cap is null or not(cap between 0.00000001 and 1000000) then raise exception 'RISK_REJECTED';end if;
 insert into galaxy_trade_close_requests(id,scope,requested_by,identity_key,action,lot_cap,expires_at)
 values(p_request_id,p_scope,auth.uid(),p_identity_key,p_side,cap,least(clock_timestamp()+interval '10 seconds',coalesce(account_expiry,'infinity'::timestamptz)));
 return get_galaxy_trade_control(p_scope);
end;$$;

create or replace function public.touch_galaxy_trade_control_worker() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare hot boolean;
begin
 update galaxy_trade_control_runtime set worker_seen_at=clock_timestamp() where id returning coalesce(hot_until>clock_timestamp(),false) into hot;
 return jsonb_build_object('hot',coalesce(hot,false));
end;$$;

create or replace function public.ingest_galaxy_trade_reports(p_reports jsonb,p_as_of timestamptz) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare reports jsonb;
begin
 if jsonb_typeof(p_reports)<>'array' or jsonb_array_length(p_reports)>9 then raise exception 'INVALID_REQUEST';end if;
 select coalesce(jsonb_agg(item.value||jsonb_build_object('audit',coalesce(r.payload->'audit','[]'::jsonb))),'[]'::jsonb)
 into reports from jsonb_array_elements(p_reports) item left join macro_news_runtime r on r.target=item.value->>'target';
 return ingest_macro_news('[]'::jsonb,reports,p_as_of);
end;$$;

create or replace function public.get_galaxy_trade_control_jobs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare jobs jsonb;
begin
 update galaxy_trade_close_requests q set result=r.payload->'tradeControl'->>'lastResult',acknowledged_at=clock_timestamp(),
  executed_volume=case when r.payload->'tradeControl'->>'lastResult'='OPENED' then (r.payload->'tradeControl'->>'lastVolume')::numeric else null end,
  broker_ticket=nullif(r.payload->'tradeControl'->>'lastTicket','0')
 from macro_news_runtime r where (q.result is null or (q.result='UNCONFIRMED' and r.payload->'tradeControl'->>'lastResult' in ('OPENED','CLOSED','ORDER_REJECTED'))) and q.scope=coalesce(r.connection_id::text,r.target)
  and q.id::text=r.payload->'tradeControl'->>'lastRequest' and q.identity_key=r.payload->>'identityKey'
  and r.as_of>clock_timestamp()-interval '30 seconds'
  and r.payload->'tradeControl'->>'lastResult' in ('CLOSED','OPENED','UNCONFIRMED','EXPIRED','POSITION_CHANGED','QUOTE_UNAVAILABLE','NOT_IN_PROFIT','TRADING_UNAVAILABLE','EXPOSURE_EXISTS','RISK_REJECTED','NEWS_BLOCKED','LOT_CHANGED','ORDER_REJECTED');
 jobs:=get_galaxy_trade_control_jobs_before_manual_v2();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('autoPaused',coalesce(p.auto_paused,false),
  'command',case when j.value->'command' is null or j.value->'command'='null'::jsonb then null else j.value->'command'||jsonb_build_object('action',q.action,'lotCap',q.lot_cap,'expiresAt',floor(extract(epoch from q.expires_at))::bigint) end)),'[]'::jsonb)
 into jobs from jsonb_array_elements(jobs) j left join galaxy_trade_preferences p on p.scope=j.value->>'scope'
 left join galaxy_trade_close_requests q on q.id::text=j.value->'command'->>'id';
 return jobs;
end;$$;
-- The legacy job selector admitted v1 only; retain its attribution checks and add v2.
do $$declare definition text;begin
 select pg_get_functiondef('public.get_galaxy_trade_control_jobs_before_manual_v2()'::regprocedure) into definition;
 definition:=replace(definition,'r.payload->''tradeControl''->''version''=''1''::jsonb','r.payload->''tradeControl''->''version'' in (''1''::jsonb,''2''::jsonb)');
 execute definition;
 select pg_get_functiondef('public.request_galaxy_profit_close(text,text,text,text)'::regprocedure) into definition;
 definition:=replace(definition,'snapshot->''control''->''version'' is distinct from ''1''::jsonb',
  'coalesce(snapshot->''control''->''version'' not in (''1''::jsonb,''2''::jsonb),true)');
 execute definition;
end;$$;
revoke all on function public.get_galaxy_trade_control_before_manual_v2(text),public.get_galaxy_trade_control_jobs_before_manual_v2() from public,anon,authenticated,service_role;
revoke all on function public.get_galaxy_trade_control(text),public.get_galaxy_trade_controls(text[]),public.set_galaxy_automation_pause(text,boolean),public.request_galaxy_manual_entry(text,text,text,uuid),public.get_galaxy_trade_control_jobs(),public.touch_galaxy_trade_control_worker(),public.ingest_galaxy_trade_reports(jsonb,timestamptz) from public,anon,authenticated;
grant execute on function public.get_galaxy_trade_control(text),public.get_galaxy_trade_controls(text[]),public.set_galaxy_automation_pause(text,boolean),public.request_galaxy_manual_entry(text,text,text,uuid) to authenticated;
grant execute on function public.get_galaxy_trade_control_jobs(),public.touch_galaxy_trade_control_worker(),public.ingest_galaxy_trade_reports(jsonb,timestamptz) to service_role;
notify pgrst,'reload schema';
