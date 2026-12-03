-- Galaxy Labs: two community demo slots, member-private metadata and leased VPS work.
-- Passwords are RSA-OAEP ciphertext; the private decryption key exists only on the VPS.
create table if not exists public.galaxy_labs_runtime (
 id boolean primary key default true check(id),
 worker_seen_at timestamptz
);
insert into public.galaxy_labs_runtime(id) values(true) on conflict(id) do nothing;

-- Operator account identifiers remain in private deployment configuration, never source.
create table if not exists public.galaxy_labs_protected_accounts (
 login text primary key check(login ~ '^[1-9][0-9]{0,17}$')
);
alter table public.galaxy_labs_protected_accounts enable row level security;
revoke all on public.galaxy_labs_protected_accounts from public,anon,authenticated;
grant all on public.galaxy_labs_protected_accounts to service_role;

create table if not exists public.galaxy_labs_connections (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null unique references public.profiles(id) on delete restrict,
 slot smallint not null unique check(slot between 1 and 2),
 login text not null unique check(login ~ '^[1-9][0-9]{0,17}$'),
 server text not null default 'Deriv-Demo' check(server='Deriv-Demo'),
 symbol text not null default 'XAUUSD' check(symbol='XAUUSD'),
 timeframe text not null default 'M5' check(timeframe='M5'),
 encrypted_password text not null check(char_length(encrypted_password) between 64 and 2048 and encrypted_password ~ '^[A-Za-z0-9+/]+={0,2}$'),
 desired_state text not null default 'active' check(desired_state in ('active','paused','disconnected')),
 status text not null default 'pending' check(status in ('pending','provisioning','active','paused','disconnecting','error','reconnecting')),
 version bigint not null default 1 check(version>0),
 lease_token uuid,
 lease_until timestamptz,
 heartbeat jsonb,
 last_heartbeat_at timestamptz,
 message_code text not null default 'QUEUED' check(message_code in ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING')),
 created_at timestamptz not null default clock_timestamp(),
 updated_at timestamptz not null default clock_timestamp()
);

create table if not exists public.galaxy_labs_attempts (
 user_id uuid primary key references public.profiles(id) on delete cascade,
 window_started_at timestamptz not null default clock_timestamp(),
 attempts integer not null default 0
);
alter table public.galaxy_labs_connections enable row level security;
alter table public.galaxy_labs_runtime enable row level security;
alter table public.galaxy_labs_attempts enable row level security;
drop policy if exists galaxy_labs_own_metadata on public.galaxy_labs_connections;
create policy galaxy_labs_own_metadata on public.galaxy_labs_connections for select to authenticated using(user_id=auth.uid());
-- No direct member grants: even the owner of a row cannot select its ciphertext.
revoke all on public.galaxy_labs_connections,public.galaxy_labs_runtime,public.galaxy_labs_attempts from public,anon,authenticated;
grant all on public.galaxy_labs_connections,public.galaxy_labs_runtime,public.galaxy_labs_attempts to service_role;

create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'login',p_row.login,'server',p_row.server,'symbol',p_row.symbol,
  'timeframe',p_row.timeframe,'status',case
   when p_row.desired_state='disconnected' then 'disconnecting'
   when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'reconnecting'
   else p_row.status end,
  'desiredState',p_row.desired_state,
  'messageCode',case when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'CONNECTION_LOST' else p_row.message_code end,
  'lastHeartbeatAt',p_row.last_heartbeat_at,'createdAt',p_row.created_at);
$$;

create or replace function public.get_galaxy_labs() returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_count integer; v_row public.galaxy_labs_connections;
begin
 select count(*) into v_count from public.galaxy_labs_connections;
 select * into v_row from public.galaxy_labs_connections where user_id=v_user;
 return jsonb_build_object('capacity',2,'occupied',v_count,'available',greatest(0,2-v_count),
  'workerOnline',coalesce((select worker_seen_at>=clock_timestamp()-interval '45 seconds' from public.galaxy_labs_runtime where id),false),
  'connection',case when v_row.id is null then null else public.galaxy_lab_view(v_row) end);
end;$$;

create or replace function public.reserve_galaxy_lab(p_user uuid,p_login text,p_encrypted_password text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_slot smallint; v_row public.galaxy_labs_connections; v_attempt public.galaxy_labs_attempts;
begin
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
 insert into public.galaxy_labs_connections(user_id,slot,login,encrypted_password) values(p_user,v_slot,p_login,p_encrypted_password) returning * into v_row;
 return jsonb_build_object('id',v_row.id,'slot',v_row.slot);
end;$$;

create or replace function public.request_galaxy_lab_action(p_connection_id uuid,p_action text) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_row public.galaxy_labs_connections; v_desired text;
begin
 if p_action is null or p_action not in ('pause','resume','disconnect') then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id and user_id=v_user for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state='disconnected' and p_action<>'disconnect' then raise exception 'INVALID_STATE' using errcode='P0001';end if;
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
  'desiredState',desired_state,'version',version,'leaseToken',lease_token) order by slot),'[]'::jsonb) into v_jobs from public.galaxy_labs_connections;
 return jsonb_build_object('jobs',v_jobs,'pollAfter',5);
end;$$;

create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections; v_runtime_ok boolean; v_has_counts boolean;
begin
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp() then return jsonb_build_object('accepted',false);end if;
 if p_status is null or p_status not in ('provisioning','active','paused','error','reconnecting','disconnected') or p_message_code is null or p_message_code not in
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING') then return jsonb_build_object('accepted',false);end if;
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
 v_runtime_ok:=coalesce(p_heartbeat->>'login'=v_row.login and p_heartbeat->>'server'='Deriv-Demo' and p_heartbeat->>'mode'='0'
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

revoke all on function public.galaxy_lab_view(public.galaxy_labs_connections),public.get_galaxy_labs(),public.reserve_galaxy_lab(uuid,text,text),public.request_galaxy_lab_action(uuid,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.get_galaxy_labs(),public.request_galaxy_lab_action(uuid,text) to authenticated;
grant execute on function public.reserve_galaxy_lab(uuid,text,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';
