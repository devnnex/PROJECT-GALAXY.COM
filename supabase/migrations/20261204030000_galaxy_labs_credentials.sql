-- Failed, never-verified connections may correct their secret without changing identity.
-- Runtime applies the revision only after its own never-enabled/never-observed check.
alter table public.galaxy_labs_connections add column if not exists credentials_revision integer not null default 1;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_credentials_revision_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_credentials_revision_check check(credentials_revision>0);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_message_code_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_message_code_check check(message_code in
 ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY','CREDENTIALS_LOCKED'));

create or replace function public.replace_galaxy_lab_credentials(p_user uuid,p_connection_id uuid,p_encrypted_password text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections;v_attempt public.galaxy_labs_attempts;
begin
 if not exists(select 1 from public.profiles where id=p_user and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if p_encrypted_password is null or char_length(p_encrypted_password) not between 64 and 2048 or p_encrypted_password!~'^[A-Za-z0-9+/]+={0,2}$' then raise exception 'INVALID_PASSWORD' using errcode='P0001';end if;
 perform pg_advisory_xact_lock(20261203,2);
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id and user_id=p_user for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state not in ('active','paused') or v_row.status<>'error' or v_row.message_code not in ('AUTH_FAILED','INITIALIZATION_FAILED')
  or v_row.last_heartbeat_at is not null or exists(select 1 from public.galaxy_labs_analytics_accounts where connection_id=v_row.id and first_verified_at is not null)
  or exists(select 1 from public.galaxy_labs_protected_accounts where login=v_row.login) then raise exception 'CREDENTIALS_LOCKED' using errcode='P0001';end if;
 insert into public.galaxy_labs_attempts(user_id) values(p_user) on conflict(user_id) do nothing;
 select * into v_attempt from public.galaxy_labs_attempts where user_id=p_user for update;
 if v_attempt.window_started_at<clock_timestamp()-interval '10 minutes' then
  update public.galaxy_labs_attempts set attempts=0,window_started_at=clock_timestamp() where user_id=p_user;
 elsif v_attempt.attempts>=6 then raise exception 'RATE_LIMITED' using errcode='P0001';end if;
 update public.galaxy_labs_attempts set attempts=attempts+1 where user_id=p_user;
 update public.galaxy_labs_connections set encrypted_password=p_encrypted_password,credentials_revision=credentials_revision+1,
  version=version+1,lease_token=null,lease_until=null,status='provisioning',message_code='QUEUED',updated_at=clock_timestamp()
  where id=v_row.id returning * into v_row;
 return jsonb_build_object('id',v_row.id,'version',v_row.version,'credentialsRevision',v_row.credentials_revision);
end;$$;

-- Keep the seven-slot lease allocator and its admission/expiry policy intact.
create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_result jsonb;v_jobs jsonb;
begin
 v_result:=public.claim_galaxy_lab_jobs_before_analytics();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('createdAt',c.created_at,'credentialsRevision',c.credentials_revision) order by c.slot),'[]'::jsonb) into v_jobs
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
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY','CREDENTIALS_LOCKED') then return jsonb_build_object('accepted',false);end if;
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


revoke all on function public.replace_galaxy_lab_credentials(uuid,uuid,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.replace_galaxy_lab_credentials(uuid,uuid,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';
