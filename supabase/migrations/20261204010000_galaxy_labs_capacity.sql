-- Galaxy Labs: configurable admission, seven isolated community slots maximum.
-- Existing capacity stays unchanged (two on first application); activation is a separate operator step.
alter table public.galaxy_labs_runtime add column if not exists capacity integer not null default 2;
alter table public.galaxy_labs_runtime drop constraint if exists galaxy_labs_runtime_capacity_check;
alter table public.galaxy_labs_runtime add constraint galaxy_labs_runtime_capacity_check check(capacity between 2 and 7);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_slot_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_slot_check check(slot between 1 and 7);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_message_code_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_message_code_check check(message_code in
 ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY'));

create or replace function public.galaxy_labs_capacity() returns integer
language sql stable security definer set search_path=public as $$
 select coalesce((select capacity from public.galaxy_labs_runtime where id),2);
$$;

-- The allocation lock also fences capacity changes, including direct operator UPDATEs.
create or replace function public.guard_galaxy_labs_capacity() returns trigger
language plpgsql security definer set search_path=public as $$
begin
 perform pg_advisory_xact_lock(20261203,2);
 if new.capacity<coalesce((select max(slot) from public.galaxy_labs_connections),0)
  or new.capacity<(select count(*) from public.galaxy_labs_connections) then
  raise exception 'CAPACITY_IN_USE' using errcode='P0001';
 end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_capacity_guard on public.galaxy_labs_runtime;
create trigger galaxy_labs_capacity_guard before update of capacity on public.galaxy_labs_runtime for each row execute function public.guard_galaxy_labs_capacity();

create or replace function public.guard_galaxy_lab_slot_capacity() returns trigger
language plpgsql security definer set search_path=public as $$
declare v_capacity integer;
begin
 perform pg_advisory_xact_lock(20261203,2);
 select capacity into v_capacity from public.galaxy_labs_runtime where id for share;
 if v_capacity is null or new.slot>v_capacity then raise exception 'CAPACITY_FULL' using errcode='P0001';end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_slot_capacity_guard on public.galaxy_labs_connections;
create trigger galaxy_labs_slot_capacity_guard before insert or update of slot on public.galaxy_labs_connections for each row execute function public.guard_galaxy_lab_slot_capacity();

-- This is an operator RPC, never a browser setting. Shrinking never drains a live account.
create or replace function public.set_galaxy_labs_capacity(p_capacity integer) returns jsonb
language plpgsql security definer set search_path=public as $$
begin
 if p_capacity is null or p_capacity not between 2 and 7 then raise exception 'INVALID_CAPACITY' using errcode='P0001';end if;
 perform pg_advisory_xact_lock(20261203,2);
 update public.galaxy_labs_runtime set capacity=p_capacity where id;
 if not found then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 return jsonb_build_object('capacity',p_capacity,'occupied',(select count(*) from public.galaxy_labs_connections));
end;$$;

create or replace function public.get_galaxy_labs() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_count integer; v_capacity integer; v_row public.galaxy_labs_connections;
begin
 perform public.expire_galaxy_labs();
 select r.capacity,(select count(*) from public.galaxy_labs_connections) into v_capacity,v_count from public.galaxy_labs_runtime r where id;
 if not found then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 select * into v_row from public.galaxy_labs_connections where user_id=v_user;
 return jsonb_build_object('capacity',v_capacity,'occupied',v_count,'available',greatest(0,v_capacity-v_count),
  'workerOnline',coalesce((select worker_seen_at>=clock_timestamp()-interval '45 seconds' from public.galaxy_labs_runtime where id),false),
  'canAdmin',public.is_galaxy_labs_admin(),'serverNow',clock_timestamp(),
  'connection',case when v_row.id is null then null else public.galaxy_lab_view(v_row) end);
end;$$;

create or replace function public.reserve_galaxy_lab(p_user uuid,p_login text,p_encrypted_password text,p_account_type text default 'demo') returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_slot smallint; v_capacity integer; v_row public.galaxy_labs_connections; v_attempt public.galaxy_labs_attempts;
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
 select capacity into v_capacity from public.galaxy_labs_runtime where id for share;
 select candidate::smallint into v_slot from generate_series(1,v_capacity) candidate where not exists(select 1 from public.galaxy_labs_connections where slot=candidate) order by candidate limit 1;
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

create or replace function public.claim_galaxy_lab_jobs_before_analytics() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_jobs jsonb;
begin
 perform pg_advisory_xact_lock(20261203,2);
 perform public.expire_galaxy_labs();
 update public.galaxy_labs_runtime set worker_seen_at=clock_timestamp() where id;
 -- Revoked community access never leaves a new-entry authorization running.
 update public.galaxy_labs_connections c set desired_state='disconnected',status='disconnecting',message_code='DISCONNECTING',
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
  where c.desired_state<>'disconnected' and not exists(select 1 from public.profiles p where p.id=c.user_id and p.status='ACTIVE' and not p.is_guest);
 update public.galaxy_labs_connections set
  lease_token=case when lease_until is null or lease_until<clock_timestamp() then gen_random_uuid() else lease_token end,
  lease_until=clock_timestamp()+interval '30 seconds'
  where slot between 1 and 7;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'slot',slot,'login',login,'encryptedPassword',encrypted_password,
  'accountType',account_type,'server',server,'expiresAt',expires_at,'desiredState',desired_state,'version',version,'leaseToken',lease_token) order by slot),'[]'::jsonb) into v_jobs from public.galaxy_labs_connections;
 return jsonb_build_object('jobs',v_jobs,'pollAfter',5,'serverNow',clock_timestamp(),'capacity',public.galaxy_labs_capacity());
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
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY') then return jsonb_build_object('accepted',false);end if;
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

create or replace function public.track_galaxy_lab_analytics() returns trigger
language plpgsql security definer set search_path=public,auth as $$
declare v_first timestamptz;v_count integer;v_capacity integer;v_kind text;v_now timestamptz:=clock_timestamp();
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
    v_capacity:=public.galaxy_labs_capacity();
    insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id)
    select u.id,new.user_id,'GALAXY_LABS_CONNECTED','Galaxy Labs · cuenta conectada',
     coalesce(nullif(p.username,''),nullif(p.name,''),'Miembro Galaxy')||' conectó la cuenta '||new.login||' ('||upper(new.account_type)||'). Bot verificado en XAUUSD / M5. Cupos disponibles: '||greatest(0,v_capacity-v_count)::text||' de '||v_capacity::text||'.',
     'GalaxyLabs',new.id
    from auth.users u join public.profiles admin on admin.id=u.id join public.profiles p on p.id=new.user_id
    where lower(u.email)='elkin56ty@gmail.com' and admin.status='ACTIVE' and not admin.is_guest;
   end if;
  end if;
 end if;
 return new;
end;$$;

revoke all on function public.galaxy_labs_capacity(),public.guard_galaxy_labs_capacity(),public.guard_galaxy_lab_slot_capacity(),public.set_galaxy_labs_capacity(integer),public.get_galaxy_labs(),public.reserve_galaxy_lab(uuid,text,text,text),public.claim_galaxy_lab_jobs_before_analytics(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean),public.track_galaxy_lab_analytics() from public,anon,authenticated;
grant execute on function public.get_galaxy_labs() to authenticated;
grant execute on function public.galaxy_labs_capacity(),public.set_galaxy_labs_capacity(integer),public.reserve_galaxy_lab(uuid,text,text,text),public.claim_galaxy_lab_jobs_before_analytics(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';
