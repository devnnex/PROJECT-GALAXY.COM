-- Galaxy Labs admin controls, explicit demo/real identity, and server-authoritative entry expiry.
-- Owner terminals and the private protected-account list are never administered here.
alter table public.galaxy_labs_connections add column if not exists account_type text not null default 'demo';
alter table public.galaxy_labs_connections add column if not exists expires_at timestamptz;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_server_check;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_account_type_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_account_type_check check(account_type in ('demo','real'));
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_account_server_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_account_server_check check(
 (account_type='demo' and server='Deriv-Demo') or (account_type='real' and server='DerivSVG-Server'));
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_message_code_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_message_code_check check(message_code in
 ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING'));

create or replace function public.is_galaxy_labs_admin() returns boolean
language sql stable security definer set search_path=public,auth as $$
 select exists(select 1 from auth.users u join public.profiles p on p.id=u.id
  where u.id=auth.uid() and lower(u.email)='elkin56ty@gmail.com' and p.status='ACTIVE' and not p.is_guest);
$$;

-- Idempotent transition: no positions are closed and no slot is freed by expiry.
create or replace function public.expire_galaxy_labs() returns void
language sql security definer set search_path=public as $$
 update public.galaxy_labs_connections set desired_state='paused',status='provisioning',message_code='PROVISIONING',
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
 where desired_state='active' and expires_at is not null and expires_at<=clock_timestamp();
$$;

create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'login',p_row.login,'server',p_row.server,'accountType',p_row.account_type,
  'symbol',p_row.symbol,'timeframe',p_row.timeframe,'expiresAt',p_row.expires_at,'version',p_row.version,
  'accountExpired',p_row.expires_at is not null and p_row.expires_at<=clock_timestamp(),
  'status',case when p_row.desired_state='disconnected' then 'disconnecting'
   when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'reconnecting'
   else p_row.status end,'desiredState',p_row.desired_state,
  'messageCode',case when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'CONNECTION_LOST' else p_row.message_code end,
  'lastHeartbeatAt',p_row.last_heartbeat_at,'createdAt',p_row.created_at,
  'proof',case when p_row.heartbeat is null then null else (select jsonb_object_agg(key,value) from jsonb_each(p_row.heartbeat)
   where key in ('login','server','mode','symbol','period','commandVersion','positions','orders','initialized','connected','terminalTradeAllowed','mqlTradeAllowed','accountTradeAllowed','accountExpertAllowed','entryEnabled')) end);
$$;

create or replace function public.get_galaxy_labs() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_count integer; v_row public.galaxy_labs_connections;
begin
 perform public.expire_galaxy_labs();
 select count(*) into v_count from public.galaxy_labs_connections;
 select * into v_row from public.galaxy_labs_connections where user_id=v_user;
 return jsonb_build_object('capacity',2,'occupied',v_count,'available',greatest(0,2-v_count),
  'workerOnline',coalesce((select worker_seen_at>=clock_timestamp()-interval '45 seconds' from public.galaxy_labs_runtime where id),false),
  'canAdmin',public.is_galaxy_labs_admin(),'serverNow',clock_timestamp(),
  'connection',case when v_row.id is null then null else public.galaxy_lab_view(v_row) end);
end;$$;

-- No p_user argument: authority is solely the authenticated JWT subject and current Auth email.
create or replace function public.get_galaxy_labs_admin() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_result jsonb; v_rows jsonb;
begin
 if not public.is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 v_result:=public.get_galaxy_labs();
 select coalesce(jsonb_agg(public.galaxy_lab_view(c)||jsonb_build_object('userId',c.user_id,'name',p.name,'username',p.username,'email',u.email) order by c.slot),'[]'::jsonb)
  into v_rows from public.galaxy_labs_connections c join public.profiles p on p.id=c.user_id join auth.users u on u.id=c.user_id;
 return v_result||jsonb_build_object('adminConnections',v_rows);
end;$$;

create or replace function public.admin_disconnect_galaxy_lab(p_connection_id uuid) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
begin
 if not public.is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 perform 1 from public.galaxy_labs_connections where id=p_connection_id for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 update public.galaxy_labs_connections set desired_state='disconnected',status='disconnecting',message_code='DISCONNECTING',
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
 where id=p_connection_id and desired_state<>'disconnected';
 return public.get_galaxy_labs_admin();
end;$$;

create or replace function public.admin_set_galaxy_lab_expiry(p_connection_id uuid,p_duration_seconds integer) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_row public.galaxy_labs_connections;
begin
 if not public.is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if p_duration_seconds is not null and (p_duration_seconds<1 or p_duration_seconds>2592000) then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state='disconnected' then raise exception 'INVALID_STATE' using errcode='P0001';end if;
 update public.galaxy_labs_connections set expires_at=case when p_duration_seconds is null then null else clock_timestamp()+make_interval(secs=>p_duration_seconds) end,
  version=version+1,lease_token=null,lease_until=null,status='provisioning',message_code='PROVISIONING',updated_at=clock_timestamp()
 where id=p_connection_id;
 return public.get_galaxy_labs_admin();
end;$$;

-- Remove the old signature to avoid ambiguous default-parameter overloads in PostgREST.
drop function if exists public.reserve_galaxy_lab(uuid,text,text);
create or replace function public.reserve_galaxy_lab(p_user uuid,p_login text,p_encrypted_password text,p_account_type text default 'demo') returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_slot smallint; v_row public.galaxy_labs_connections; v_attempt public.galaxy_labs_attempts;
begin
 if p_account_type is null or p_account_type not in ('demo','real') then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 if not exists(select 1 from public.profiles where id=p_user and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if not exists(select 1 from public.galaxy_labs_protected_accounts) then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' or exists(select 1 from public.galaxy_labs_protected_accounts where login=p_login) then raise exception 'INVALID_LOGIN' using errcode='P0001';end if;
 if p_encrypted_password is null or char_length(p_encrypted_password) not between 64 and 2048 or p_encrypted_password !~ '^[A-Za-z0-9+/]+={0,2}$' then raise exception 'INVALID_PASSWORD' using errcode='P0001';end if;
 -- Covers the global count, slot choice, member/account uniqueness and insertion in one transaction.
 perform pg_advisory_xact_lock(20261203,2);
 if exists(select 1 from public.galaxy_labs_connections where user_id=p_user) then raise exception 'CONNECTION_EXISTS' using errcode='P0001';end if;
 if exists(select 1 from public.galaxy_labs_connections where login=p_login) then raise exception 'ACCOUNT_ALREADY_CONNECTED' using errcode='P0001';end if;
 if not exists(select 1 from public.galaxy_labs_runtime where id and worker_seen_at>=clock_timestamp()-interval '45 seconds') then raise exception 'WORKER_OFFLINE' using errcode='P0001';end if;
 select candidate::smallint into v_slot from generate_series(1,2) candidate where not exists(select 1 from public.galaxy_labs_connections where slot=candidate) order by candidate limit 1;
 if v_slot is null then raise exception 'CAPACITY_FULL' using errcode='P0001';end if;
 insert into public.galaxy_labs_attempts(user_id) values(p_user) on conflict(user_id) do nothing;
 select * into v_attempt from public.galaxy_labs_attempts where user_id=p_user for update;
 if v_attempt.window_started_at<clock_timestamp()-interval '10 minutes' then
  update public.galaxy_labs_attempts set attempts=0,window_started_at=clock_timestamp() where user_id=p_user;
 elsif v_attempt.attempts>=6 then raise exception 'RATE_LIMITED' using errcode='P0001';end if;
 update public.galaxy_labs_attempts set attempts=attempts+1 where user_id=p_user;
 insert into public.galaxy_labs_connections(user_id,slot,login,encrypted_password,account_type,server) values(p_user,v_slot,p_login,p_encrypted_password,p_account_type,case when p_account_type='real' then 'DerivSVG-Server' else 'Deriv-Demo' end) returning * into v_row;
 return jsonb_build_object('id',v_row.id,'slot',v_row.slot);
end;$$;


create or replace function public.request_galaxy_lab_action(p_connection_id uuid,p_action text) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_row public.galaxy_labs_connections; v_desired text;
begin
 perform public.expire_galaxy_labs();
 if p_action is null or p_action not in ('pause','resume','disconnect') then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id and user_id=v_user for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state='disconnected' and p_action<>'disconnect' then raise exception 'INVALID_STATE' using errcode='P0001';end if;
 if p_action='resume' and v_row.expires_at is not null and v_row.expires_at<=clock_timestamp() then raise exception 'ACCOUNT_EXPIRED' using errcode='P0001';end if;
 v_desired:=case p_action when 'pause' then 'paused' when 'resume' then 'active' else 'disconnected' end;
 if v_row.desired_state<>v_desired then
  update public.galaxy_labs_connections set desired_state=v_desired,version=version+1,lease_token=null,lease_until=null,
   status=case when v_desired='disconnected' then 'disconnecting' else 'provisioning' end,
   message_code=case when v_desired='disconnected' then 'DISCONNECTING' else 'PROVISIONING' end,updated_at=clock_timestamp()
   where id=v_row.id;
 end if;
 return public.get_galaxy_labs();
end;$$;


create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_jobs jsonb;
begin
 perform public.expire_galaxy_labs();
 update public.galaxy_labs_runtime set worker_seen_at=clock_timestamp() where id;
 -- Revoked community access never leaves a new-entry authorization running.
 update public.galaxy_labs_connections c set desired_state='disconnected',status='disconnecting',message_code='DISCONNECTING',
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
  where c.desired_state<>'disconnected' and not exists(select 1 from public.profiles p where p.id=c.user_id and p.status='ACTIVE' and not p.is_guest);
 update public.galaxy_labs_connections set
  lease_token=case when lease_until is null or lease_until<clock_timestamp() then gen_random_uuid() else lease_token end,
  lease_until=clock_timestamp()+interval '30 seconds'
  where slot between 1 and 2;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'slot',slot,'login',login,'encryptedPassword',encrypted_password,
  'accountType',account_type,'server',server,'expiresAt',expires_at,'desiredState',desired_state,'version',version,'leaseToken',lease_token) order by slot),'[]'::jsonb) into v_jobs from public.galaxy_labs_connections;
 return jsonb_build_object('jobs',v_jobs,'pollAfter',5,'serverNow',clock_timestamp());
end;$$;


create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections; v_runtime_ok boolean; v_has_counts boolean;
begin
 perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if found and v_row.desired_state='active' and v_row.expires_at is not null and v_row.expires_at<=clock_timestamp() then
  perform public.expire_galaxy_labs();return jsonb_build_object('accepted',false);end if;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp() then return jsonb_build_object('accepted',false);end if;
 if p_status is null or p_status not in ('provisioning','active','paused','error','reconnecting','disconnected') or p_message_code is null or p_message_code not in
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING') then return jsonb_build_object('accepted',false);end if;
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
 if p_status in ('active','paused') and (not v_runtime_ok or v_row.desired_state<>p_status or
  p_heartbeat->'entryEnabled' is distinct from to_jsonb(p_status='active')) then return jsonb_build_object('accepted',false);end if;
 update public.galaxy_labs_connections set status=p_status,message_code=p_message_code,heartbeat=p_heartbeat,
  last_heartbeat_at=case when v_runtime_ok then clock_timestamp() else last_heartbeat_at end,updated_at=clock_timestamp()
  where id=v_row.id;
 return jsonb_build_object('accepted',true);
end;$$;


revoke all on function public.is_galaxy_labs_admin(),public.expire_galaxy_labs(),public.galaxy_lab_view(public.galaxy_labs_connections),public.get_galaxy_labs(),public.get_galaxy_labs_admin(),public.admin_disconnect_galaxy_lab(uuid),public.admin_set_galaxy_lab_expiry(uuid,integer),public.reserve_galaxy_lab(uuid,text,text,text),public.request_galaxy_lab_action(uuid,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.get_galaxy_labs(),public.get_galaxy_labs_admin(),public.admin_disconnect_galaxy_lab(uuid),public.admin_set_galaxy_lab_expiry(uuid,integer),public.request_galaxy_lab_action(uuid,text) to authenticated;
grant execute on function public.reserve_galaxy_lab(uuid,text,text,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';
