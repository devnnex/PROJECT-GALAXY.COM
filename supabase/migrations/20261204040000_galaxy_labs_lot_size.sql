-- Per-connection requested volume; null keeps the original strategy calculation.
alter table public.galaxy_labs_connections add column if not exists lot_size numeric(18,8);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_lot_size_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_lot_size_check check(lot_size is null or lot_size>0 and lot_size<=1000000);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_message_code_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_message_code_check check(message_code in
 ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY','CREDENTIALS_LOCKED','LOT_SIZE_INVALID','LOT_SIZE_UNSUPPORTED','UPDATING_BOT'));

create or replace function public.set_galaxy_lab_lot(p_connection_id uuid,p_lot_size numeric) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_user uuid:=public.require_registered_member();v_row public.galaxy_labs_connections;v_min numeric;v_max numeric;v_step numeric;
begin
 if p_lot_size is not null and (p_lot_size::text in ('NaN','Infinity','-Infinity') or p_lot_size<=0 or p_lot_size>1000000 or round(p_lot_size,8)<>p_lot_size) then raise exception 'INVALID_LOT_SIZE' using errcode='P0001';end if;
 perform pg_advisory_xact_lock(20261203,2);perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id and user_id=v_user for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state not in ('active','paused') or not (v_row.status in ('active','paused') or v_row.status='error' and v_row.message_code='LOT_SIZE_INVALID') then raise exception 'INVALID_STATE' using errcode='P0001';end if;
 if v_row.last_heartbeat_at is null or v_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds' or not exists(select 1 from public.galaxy_labs_runtime where id and worker_seen_at>=clock_timestamp()-interval '45 seconds') then raise exception 'WORKER_OFFLINE' using errcode='P0001';end if;
 if v_row.heartbeat->'lotControlVersion' is distinct from '1'::jsonb then raise exception 'LOT_SIZE_UNSUPPORTED' using errcode='P0001';end if;
 if p_lot_size is not null then
  if jsonb_typeof(v_row.heartbeat->'volumeMin') is distinct from 'number' or jsonb_typeof(v_row.heartbeat->'volumeMax') is distinct from 'number' or jsonb_typeof(v_row.heartbeat->'volumeStep') is distinct from 'number' then raise exception 'LOT_SIZE_UNSUPPORTED' using errcode='P0001';end if;
  v_min:=(v_row.heartbeat->>'volumeMin')::numeric;v_max:=(v_row.heartbeat->>'volumeMax')::numeric;v_step:=(v_row.heartbeat->>'volumeStep')::numeric;
  if v_min<=0 or v_max<v_min or v_step<=0 then raise exception 'LOT_SIZE_UNSUPPORTED' using errcode='P0001';end if;
  if p_lot_size<v_min or p_lot_size>v_max or abs(p_lot_size/v_step-round(p_lot_size/v_step))>0.000001 then raise exception 'INVALID_LOT_SIZE' using errcode='P0001';end if;
 end if;
 if v_row.lot_size is distinct from p_lot_size then
  update public.galaxy_labs_connections set lot_size=p_lot_size,version=version+1,lease_token=null,lease_until=null,status='provisioning',message_code='PROVISIONING',updated_at=clock_timestamp() where id=v_row.id;
 end if;
 return public.get_galaxy_labs();
end;$$;

create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'slot',p_row.slot,'login',p_row.login,'server',p_row.server,'accountType',p_row.account_type,
  'lotSize',p_row.lot_size,
  'lotSizeSupported',p_row.heartbeat->'lotControlVersion'='1'::jsonb,
  'volumeMin',p_row.heartbeat->'volumeMin','volumeMax',p_row.heartbeat->'volumeMax','volumeStep',p_row.heartbeat->'volumeStep',
  'lotSizeApplied',coalesce(p_row.heartbeat->'lotControlVersion'='1'::jsonb and p_row.heartbeat->'lotSizeValid'='true'::jsonb
    and p_row.heartbeat->>'commandVersion'=p_row.version::text and p_row.last_heartbeat_at>=clock_timestamp()-interval '30 seconds'
    and coalesce(p_row.heartbeat->'lotSize','null'::jsonb)=coalesce(to_jsonb(p_row.lot_size),'null'::jsonb),false),
  'symbol',p_row.symbol,'timeframe',p_row.timeframe,'expiresAt',p_row.expires_at,'version',p_row.version,
  'accountExpired',p_row.expires_at is not null and p_row.expires_at<=clock_timestamp(),
  'status',case when p_row.desired_state='disconnected' then 'disconnecting'
   when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'reconnecting'
   else p_row.status end,'desiredState',p_row.desired_state,
  'messageCode',case when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'CONNECTION_LOST' else p_row.message_code end,
  'lastHeartbeatAt',p_row.last_heartbeat_at,'createdAt',p_row.created_at,
  'proof',case when p_row.heartbeat is null then null else (select jsonb_object_agg(key,value) from jsonb_each(p_row.heartbeat)
   where key in ('login','server','mode','symbol','period','commandVersion','positions','orders','initialized','connected','terminalTradeAllowed','mqlTradeAllowed','accountTradeAllowed','accountExpertAllowed','entryEnabled','lotControlVersion','lotSize','lotSizeValid','volumeMin','volumeMax','volumeStep')) end);
$$;



create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_result jsonb;v_jobs jsonb;
begin
 v_result:=public.claim_galaxy_lab_jobs_before_analytics();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('createdAt',c.created_at,'credentialsRevision',c.credentials_revision,'lotSize',c.lot_size) order by c.slot),'[]'::jsonb) into v_jobs
  from jsonb_array_elements(v_result->'jobs') j join public.galaxy_labs_connections c on c.id=(j.value->>'id')::uuid;
 return v_result||jsonb_build_object('jobs',v_jobs);
end;$$;

create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections; v_runtime_ok boolean; v_has_counts boolean;
begin
 perform pg_advisory_xact_lock(20261203,2);
 perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if found and v_row.desired_state='active' and v_row.expires_at is not null and v_row.expires_at<=clock_timestamp() then
  perform public.expire_galaxy_labs();return jsonb_build_object('accepted',false);end if;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp() then return jsonb_build_object('accepted',false);end if;
 if p_status is null or p_status not in ('provisioning','active','paused','error','reconnecting','disconnected') or p_message_code is null or p_message_code not in
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY','CREDENTIALS_LOCKED','LOT_SIZE_INVALID','LOT_SIZE_UNSUPPORTED','UPDATING_BOT') then return jsonb_build_object('accepted',false);end if;
 v_has_counts:=coalesce(jsonb_typeof(p_heartbeat->'positions')='number' and jsonb_typeof(p_heartbeat->'orders')='number'
  and (p_heartbeat->>'positions')::numeric between 0 and 10000 and (p_heartbeat->>'orders')::numeric between 0 and 10000,false);
 if p_status='disconnected' then
  if v_row.desired_state<>'disconnected' or p_credentials_removed is distinct from true or not v_has_counts or
   (p_heartbeat->>'positions')::numeric<>0 or (p_heartbeat->>'orders')::numeric<>0 then return jsonb_build_object('accepted',false);end if;
  -- Only the worker can release the physical slot after stopping and removing its credentials.
  perform pg_advisory_xact_lock(20261203,2);
  delete from public.galaxy_labs_connections where id=v_row.id;
  return jsonb_build_object('accepted',true);
 end if;
 if v_row.desired_state='disconnected' and p_status in ('active','paused') then return jsonb_build_object('accepted',false);end if;
 v_runtime_ok:=coalesce(jsonb_typeof(p_heartbeat->'login')='string' and jsonb_typeof(p_heartbeat->'server')='string'
  and jsonb_typeof(p_heartbeat->'symbol')='string' and jsonb_typeof(p_heartbeat->'mode')='number'
  and jsonb_typeof(p_heartbeat->'period')='number' and jsonb_typeof(p_heartbeat->'commandVersion')='number'
  and p_heartbeat->>'login'=v_row.login and p_heartbeat->>'server'=v_row.server and p_heartbeat->>'mode'=case when v_row.account_type='real' then '2' else '0' end
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb and v_has_counts,false);
 if p_status in ('active','paused') and (v_row.lot_size is not null or p_heartbeat ? 'lotControlVersion') and (
  p_heartbeat->'lotControlVersion' is distinct from '1'::jsonb or p_heartbeat->'lotSizeValid' is distinct from 'true'::jsonb
  or coalesce(p_heartbeat->'lotSize','null'::jsonb) is distinct from coalesce(to_jsonb(v_row.lot_size),'null'::jsonb)) then return jsonb_build_object('accepted',false);end if;
 if p_status in ('active','paused') and (not v_runtime_ok or v_row.desired_state<>p_status or
  p_heartbeat->'entryEnabled' is distinct from to_jsonb(p_status='active')) then return jsonb_build_object('accepted',false);end if;
 update public.galaxy_labs_connections set status=p_status,message_code=p_message_code,heartbeat=p_heartbeat,
  last_heartbeat_at=case when v_runtime_ok then clock_timestamp() else last_heartbeat_at end,updated_at=clock_timestamp()
  where id=v_row.id;
 return jsonb_build_object('accepted',true);
end;$$;



revoke all on function public.set_galaxy_lab_lot(uuid,numeric) from public,anon,authenticated;
grant execute on function public.set_galaxy_lab_lot(uuid,numeric) to authenticated;
revoke all on function public.galaxy_lab_view(public.galaxy_labs_connections),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';
