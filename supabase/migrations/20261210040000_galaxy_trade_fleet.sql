-- One authorized batch, independent native receipts. No broker-side atomicity is implied.
alter table public.galaxy_trade_close_requests add column if not exists batch_id uuid;
alter table public.galaxy_trade_close_requests add column if not exists sl_distance numeric;
alter table public.galaxy_trade_close_requests add column if not exists tp_distance numeric;
alter table public.galaxy_trade_close_requests add column if not exists trailing_distance numeric;
alter table public.galaxy_trade_close_requests drop constraint if exists galaxy_trade_close_requests_action_check;
alter table public.galaxy_trade_close_requests add constraint galaxy_trade_close_requests_action_check check(action in ('BUY','SELL','CLOSE_PROFIT','CLOSE','MODIFY','BE_ONE'));
alter table public.galaxy_trade_close_requests drop constraint if exists galaxy_trade_close_requests_result_check;
alter table public.galaxy_trade_close_requests add constraint galaxy_trade_close_requests_result_check check(result in ('CLOSED','OPENED','MODIFIED','BE_ARMED','BE_APPLIED','UNCONFIRMED','EXPIRED','POSITION_CHANGED','QUOTE_UNAVAILABLE','NOT_IN_PROFIT','TRADING_UNAVAILABLE','EXPOSURE_EXISTS','RISK_REJECTED','NEWS_BLOCKED','LOT_CHANGED','ORDER_REJECTED','INVALID_STOPS'));
alter table public.galaxy_trade_close_requests drop constraint if exists galaxy_trade_command_shape;
alter table public.galaxy_trade_close_requests add constraint galaxy_trade_command_shape check(
 (action in ('CLOSE_PROFIT','CLOSE','MODIFY','BE_ONE') and ticket is not null and position_id is not null and lot_cap is null) or
 (action in ('BUY','SELL') and ticket is null and position_id is null and lot_cap>0 and lot_cap<=1000000));
create table if not exists public.galaxy_trade_batches(
 id uuid primary key,requested_by uuid not null references public.profiles(id),payload jsonb not null,created_at timestamptz not null default clock_timestamp(),
 expires_at timestamptz not null default clock_timestamp()+interval '30 seconds'
);
alter table public.galaxy_trade_batches enable row level security;
revoke all on public.galaxy_trade_batches from public,anon,authenticated;
grant all on public.galaxy_trade_batches to service_role;
create table if not exists public.galaxy_trade_batch_skips(batch_id uuid not null references public.galaxy_trade_batches(id) on delete cascade,connection_id uuid not null,status text not null,primary key(batch_id,connection_id));
alter table public.galaxy_trade_batch_skips enable row level security;
revoke all on public.galaxy_trade_batch_skips from public,anon,authenticated;
grant all on public.galaxy_trade_batch_skips to service_role;
create index if not exists galaxy_trade_batch_commands on public.galaxy_trade_close_requests(batch_id);

create or replace function public.get_galaxy_trade_batch(p_id uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare actor uuid:=require_registered_member();batch galaxy_trade_batches;rows jsonb;
begin
 select * into batch from galaxy_trade_batches where id=p_id;
 if not found or (batch.requested_by<>actor and not is_galaxy_labs_admin()) then raise exception 'ACCESS_DENIED';end if;
 select coalesce(jsonb_agg(jsonb_build_object('connectionId',q.scope,'requestId',q.id,'action',q.action,'ticket',q.ticket,'positionId',q.position_id,
  'status',coalesce(q.result,case when q.expires_at<clock_timestamp() then 'EXPIRED' else 'PENDING' end),'volume',q.executed_volume,'brokerTicket',q.broker_ticket) order by q.created_at,q.id),'[]'::jsonb)
 into rows from galaxy_trade_close_requests q where q.batch_id=p_id;
 rows:=rows||coalesce((select jsonb_agg(jsonb_build_object('connectionId',connection_id,'requestId','skip-'||connection_id::text,'action',batch.payload->>'action','status',status)) from galaxy_trade_batch_skips where batch_id=p_id),'[]'::jsonb);
 return jsonb_build_object('id',batch.id,'action',batch.payload->>'action','createdAt',batch.created_at,'expiresAt',batch.expires_at,'results',rows,
  'pending',(select count(*) from galaxy_trade_close_requests where batch_id=p_id and result is null and expires_at>clock_timestamp()));
end;$$;

create or replace function public.request_galaxy_trade_batch(p_id uuid,p_action text,p_targets jsonb,p_settings jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare actor uuid:=require_registered_member();administrator boolean:=is_galaxy_labs_admin();saved galaxy_trade_batches;target jsonb;position jsonb;
 connection galaxy_labs_connections;snapshot jsonb;payload jsonb;positions jsonb;cap numeric;sl numeric;tp numeric;trail_value numeric;side text:=coalesce(p_settings->>'sideFilter','ALL');count_targets integer;skips jsonb:='[]'::jsonb;reason text;
begin
 if p_id is null or p_action not in ('BUY','SELL','MODIFY','CLOSE','BE_ONE','CONFIGURE_LOTS') or p_action is null
  or jsonb_typeof(p_targets) is distinct from 'array' or jsonb_array_length(p_targets) not between 1 and 12 or jsonb_typeof(p_settings) is distinct from 'object'
  or side not in ('ALL','BUY','SELL') then raise exception 'INVALID_REQUEST';end if;
 count_targets:=jsonb_array_length(p_targets);
 if not administrator and count_targets>3 then raise exception 'ACCESS_DENIED';end if;
 if (select count(distinct x->>'connectionId') from jsonb_array_elements(p_targets) x)<>count_targets then raise exception 'INVALID_REQUEST';end if;
 foreach side in array array['slDistance','tpDistance','trailingDistance'] loop
  if p_settings ? side and p_settings->side<>'null'::jsonb and (jsonb_typeof(p_settings->side)<>'number' or (p_settings->>side)::numeric<0 or (p_settings->>side)::numeric>10000
   or (side='slDistance' and (p_settings->>side)::numeric=0)) then raise exception 'INVALID_REQUEST';end if;
 end loop;
 side:=coalesce(p_settings->>'sideFilter','ALL');sl:=(p_settings->>'slDistance')::numeric;tp:=(p_settings->>'tpDistance')::numeric;trail_value:=(p_settings->>'trailingDistance')::numeric;
 payload:=jsonb_build_object('action',p_action,'targets',p_targets,'settings',p_settings);
 perform pg_advisory_xact_lock(20261206,5);
 select * into saved from galaxy_trade_batches where id=p_id;
 if found then
  if saved.requested_by<>actor or saved.payload<>payload then raise exception 'INVALID_REQUEST';end if;
  return get_galaxy_trade_batch(p_id);
 end if;
 -- Validate every selected identity before publishing any command.
 for target in select value from jsonb_array_elements(p_targets) loop
  select * into connection from galaxy_labs_connections where id::text=target->>'connectionId' for update;
  if not found or (not administrator and connection.user_id<>actor) then raise exception 'ACCESS_DENIED';end if;
  snapshot:=get_galaxy_trade_control(connection.id::text);
  reason:=null;
  if snapshot->'fresh' is distinct from 'true'::jsonb or snapshot->'workerOnline' is distinct from 'true'::jsonb
   or snapshot->'control'->'ready' is distinct from 'true'::jsonb or (snapshot->>'asOf')::timestamptz<clock_timestamp()-interval '5 seconds' then reason:='WORKER_OFFLINE';
  elsif snapshot->'control'->'version' is distinct from '3'::jsonb then reason:='UNSUPPORTED';
  elsif target->>'identityKey' is distinct from snapshot->>'identityKey' then reason:='POSITION_CHANGED';end if;
  if reason is not null then
   if p_action in ('BUY','SELL','CONFIGURE_LOTS') then raise exception using message=reason;
   else skips:=skips||jsonb_build_array(jsonb_build_object('connectionId',connection.id,'status',reason));continue;end if;
  end if;
  if p_action in ('BUY','SELL','CONFIGURE_LOTS') then
   if connection.desired_state='disconnected' then raise exception 'TRADING_UNAVAILABLE';end if;
   if connection.expires_at<=clock_timestamp() then raise exception 'ACCOUNT_EXPIRED';end if;
   cap:=(target->>'lotSize')::numeric;
   if jsonb_typeof(target->'lotSize') is distinct from 'number' or cap is null or cap<=0 or cap>1000000 then raise exception 'RISK_REJECTED';end if;
   if connection.heartbeat->'lotControlVersion' is distinct from '1'::jsonb or jsonb_typeof(connection.heartbeat->'volumeMin') is distinct from 'number'
    or jsonb_typeof(connection.heartbeat->'volumeMax') is distinct from 'number' or coalesce((connection.heartbeat->>'volumeStep')::numeric,0)<=0
    or cap<(connection.heartbeat->>'volumeMin')::numeric or cap>(connection.heartbeat->>'volumeMax')::numeric
    or abs(cap/(connection.heartbeat->>'volumeStep')::numeric-round(cap/(connection.heartbeat->>'volumeStep')::numeric))>0.000001 then raise exception 'INVALID_LOT_SIZE';end if;
  end if;
  if p_action in ('BUY','SELL') and (snapshot->'control'->'accountEnabled' is distinct from 'true'::jsonb or snapshot->'control'->'exposure' is distinct from 'false'::jsonb
   or snapshot->'control'->'uncertain' is distinct from 'false'::jsonb or snapshot->'control'->(case when p_action='BUY' then 'canBuy' else 'canSell' end) is distinct from 'true'::jsonb) then raise exception 'EXPOSURE_EXISTS';end if;
  if exists(select 1 from galaxy_trade_close_requests where scope=connection.id::text and result is null and expires_at>clock_timestamp()) then
   if p_action in ('BUY','SELL','CONFIGURE_LOTS') then raise exception 'CLOSE_PENDING';
   else skips:=skips||jsonb_build_array(jsonb_build_object('connectionId',connection.id,'status','CLOSE_PENDING'));continue;end if;
  end if;
  if p_action not in ('BUY','SELL','CONFIGURE_LOTS') and not exists(select 1 from jsonb_array_elements(coalesce(snapshot->'control'->'positions','[]'::jsonb)) p where side='ALL' or p->>'side'=side) then
   skips:=skips||jsonb_build_array(jsonb_build_object('connectionId',connection.id,'status','NO_POSITION'));continue;
  end if;
 end loop;
 insert into galaxy_trade_batches(id,requested_by,payload) values(p_id,actor,payload);
 insert into galaxy_trade_batch_skips(batch_id,connection_id,status) select p_id,(value->>'connectionId')::uuid,value->>'status' from jsonb_array_elements(skips);
 for target in select value from jsonb_array_elements(p_targets) loop
  if exists(select 1 from galaxy_trade_batch_skips where batch_id=p_id and connection_id::text=target->>'connectionId') then continue;end if;
  select * into connection from galaxy_labs_connections where id::text=target->>'connectionId';snapshot:=get_galaxy_trade_control(connection.id::text);
  if p_action='CONFIGURE_LOTS' then
   update galaxy_labs_connections set lot_size=(target->>'lotSize')::numeric,version=version+1,lease_token=null,lease_until=null,status='provisioning',message_code='PROVISIONING',updated_at=clock_timestamp()
   where id=connection.id and lot_size is distinct from (target->>'lotSize')::numeric;
  elsif p_action in ('BUY','SELL') then
   insert into galaxy_trade_close_requests(id,scope,requested_by,identity_key,action,lot_cap,batch_id,sl_distance,tp_distance,trailing_distance,expires_at)
   values(gen_random_uuid(),connection.id::text,actor,target->>'identityKey',p_action,(target->>'lotSize')::numeric,p_id,sl,tp,trail_value,least(clock_timestamp()+interval '10 seconds',coalesce(connection.expires_at,'infinity'::timestamptz)));
  else
   for position in select value from jsonb_array_elements(snapshot->'control'->'positions') p where side='ALL' or p.value->>'side'=side loop
    insert into galaxy_trade_close_requests(id,scope,requested_by,identity_key,action,ticket,position_id,batch_id,sl_distance,tp_distance,trailing_distance,expires_at)
    values(gen_random_uuid(),connection.id::text,actor,target->>'identityKey',p_action,position->>'ticket',position->>'positionId',p_id,sl,tp,trail_value,clock_timestamp()+interval '30 seconds');
   end loop;
  end if;
 end loop;
 update galaxy_trade_control_runtime set hot_until=greatest(coalesce(hot_until,clock_timestamp()),clock_timestamp()+interval '60 seconds') where id;
 return get_galaxy_trade_batch(p_id)||jsonb_build_object('configured',p_action='CONFIGURE_LOTS');
exception when invalid_text_representation or numeric_value_out_of_range then raise exception 'INVALID_REQUEST';
end;$$;

-- Keep legacy snapshots/controls, adding member operation rights only for their own accounts.
do $$begin if to_regprocedure('public.get_galaxy_trade_control_before_fleet(text)') is null then alter function public.get_galaxy_trade_control(text) rename to get_galaxy_trade_control_before_fleet;end if;end;$$;
create or replace function public.get_galaxy_trade_control(p_scope text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snapshot jsonb;permitted boolean;
begin
 snapshot:=get_galaxy_trade_control_before_fleet(p_scope);
 permitted:=is_galaxy_labs_admin() or exists(select 1 from galaxy_labs_connections where id::text=p_scope and user_id=auth.uid());
 return snapshot||jsonb_build_object('canOperate',permitted,'canClose',permitted);
end;$$;

create or replace function public.get_galaxy_trade_control_jobs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare jobs jsonb;
begin
 update galaxy_trade_close_requests q set result=r.payload->'tradeControl'->>'lastResult',acknowledged_at=clock_timestamp(),
  executed_volume=case when r.payload->'tradeControl'->>'lastResult'='OPENED' then (r.payload->'tradeControl'->>'lastVolume')::numeric else null end,
  broker_ticket=nullif(r.payload->'tradeControl'->>'lastTicket','0')
 from macro_news_runtime r where (q.result is null or q.result in ('UNCONFIRMED','BE_ARMED')) and q.scope=coalesce(r.connection_id::text,r.target)
  and q.id::text=r.payload->'tradeControl'->>'lastRequest' and q.identity_key=r.payload->>'identityKey' and r.as_of>clock_timestamp()-interval '10 seconds'
  and r.payload->'tradeControl'->>'lastResult' in ('CLOSED','OPENED','MODIFIED','BE_ARMED','BE_APPLIED','UNCONFIRMED','EXPIRED','POSITION_CHANGED','QUOTE_UNAVAILABLE','NOT_IN_PROFIT','TRADING_UNAVAILABLE','EXPOSURE_EXISTS','RISK_REJECTED','NEWS_BLOCKED','LOT_CHANGED','ORDER_REJECTED','INVALID_STOPS');
 select coalesce(jsonb_agg(jsonb_build_object('scope',s.scope,'target',r.target,'connectionId',r.connection_id,'identityKey',r.payload->'identityKey',
  'holdBreakEven',coalesce(p.hold_break_even,false),'revision',coalesce(p.revision,0),'autoPaused',coalesce(p.auto_paused,false) or (c.id is not null and (select paused from galaxy_labs_global_control where id)),
  'command',case when command.id is null then null else jsonb_build_object('id',command.id,'action',command.action,'ticket',command.ticket,'positionId',command.position_id,
   'identityKey',command.identity_key,'lotCap',command.lot_cap,'slDistance',command.sl_distance,'tpDistance',command.tp_distance,'trailingDistance',command.trailing_distance,'expiresAt',floor(extract(epoch from command.expires_at))::bigint) end)),'[]'::jsonb)
 into jobs from macro_news_runtime r left join galaxy_labs_connections c on c.id=r.connection_id and r.target='slot-'||c.slot::text
 cross join lateral(select case when r.target in ('owner-demo','owner-real') then r.target else c.id::text end scope) s
 left join galaxy_trade_preferences p on p.scope=s.scope
 left join lateral(select * from galaxy_trade_close_requests q where q.scope=s.scope and q.result is null and q.expires_at>clock_timestamp() and q.identity_key=r.payload->>'identityKey' order by q.created_at,q.id limit 1) command on true
 where s.scope is not null and r.as_of>clock_timestamp()-interval '10 seconds' and r.payload->'tradeControl'->'version' in ('1'::jsonb,'2'::jsonb,'3'::jsonb);
 return jobs;
end;$$;

do $$declare name text;definition text;begin
 foreach name in array array['public.ingest_macro_news(jsonb,jsonb,timestamptz)','public.ingest_galaxy_trade_reports(jsonb,timestamptz)','public.get_galaxy_trade_controls(text[])','public.galaxy_labs_global_pause_state()','public.set_galaxy_automation_pause(text,boolean)','public.request_galaxy_manual_entry(text,text,text,uuid)','public.request_galaxy_profit_close(text,text,text,text)'] loop
  select pg_get_functiondef(name::regprocedure) into definition;
  definition:=replace(definition,'jsonb_array_length(p_reports)>9','jsonb_array_length(p_reports)>14');
  definition:=replace(definition,'not between 1 and 9','not between 1 and 14');
  definition:=replace(definition,concat('r.payload->',chr(39),'tradeControl',chr(39),'->',chr(39),'version',chr(39),'=',chr(39),'2',chr(39),'::jsonb'),concat('r.payload->',chr(39),'tradeControl',chr(39),'->',chr(39),'version',chr(39),' in (',chr(39),'2',chr(39),'::jsonb,',chr(39),'3',chr(39),'::jsonb)'));
  definition:=replace(definition,concat('snapshot->',chr(39),'control',chr(39),'->',chr(39),'version',chr(39),' is distinct from ',chr(39),'2',chr(39),'::jsonb'),concat('coalesce(snapshot->',chr(39),'control',chr(39),'->',chr(39),'version',chr(39),' not in (',chr(39),'2',chr(39),'::jsonb,',chr(39),'3',chr(39),'::jsonb),true)'));
  definition:=replace(definition,'not in (''1''::jsonb,''2''::jsonb)','not in (''1''::jsonb,''2''::jsonb,''3''::jsonb)');
  execute definition;
 end loop;
end;$$;
revoke all on function public.get_galaxy_trade_batch(uuid),public.request_galaxy_trade_batch(uuid,text,jsonb,jsonb),public.get_galaxy_trade_control_before_fleet(text),public.get_galaxy_trade_control(text),public.get_galaxy_trade_control_jobs() from public,anon,authenticated;
grant execute on function public.get_galaxy_trade_batch(uuid),public.request_galaxy_trade_batch(uuid,text,jsonb,jsonb),public.get_galaxy_trade_control(text) to authenticated;
grant execute on function public.get_galaxy_trade_control_jobs() to service_role;
notify pgrst,'reload schema';
