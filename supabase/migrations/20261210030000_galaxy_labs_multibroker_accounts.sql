-- Three isolated MT5 accounts per member; broker/server identity remains native and exact.
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_user_id_key;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_login_key;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_server_check;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_symbol_check;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_slot_check;
-- Older deployments used an additional account/server coupling check.
do $$declare row record;begin
 for row in select conname from pg_constraint where conrelid='public.galaxy_labs_connections'::regclass and contype='c' and pg_get_constraintdef(oid) like '%server%' loop
  execute format('alter table public.galaxy_labs_connections drop constraint %I',row.conname);
 end loop;
end;$$;
alter table public.galaxy_labs_connections add column if not exists account_index smallint not null default 1;
alter table public.galaxy_labs_connections add column if not exists broker text not null default 'deriv';
alter table public.galaxy_labs_connections add column if not exists account_purpose text not null default 'demo';
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_member_account_index;
alter table public.galaxy_labs_connections add constraint galaxy_labs_member_account_index unique(user_id,account_index);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_native_account_identity;
alter table public.galaxy_labs_connections add constraint galaxy_labs_native_account_identity unique(server,login);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_account_index_bounds;
alter table public.galaxy_labs_connections add constraint galaxy_labs_account_index_bounds check(account_index between 1 and 3);
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_slot_check check(slot between 1 and 12);
alter table public.galaxy_labs_runtime drop constraint if exists galaxy_labs_runtime_capacity_check;
alter table public.galaxy_labs_runtime add constraint galaxy_labs_runtime_capacity_check check(capacity between 2 and 12);

create or replace function public.galaxy_lab_broker_valid(p_broker text,p_server text,p_type text,p_symbol text,p_purpose text) returns boolean
language sql immutable set search_path=public as $$select coalesce(
 p_broker in ('deriv','eightcap','ftmo','fundingpips','vantage','other') and p_type in ('demo','real')
 and p_purpose in ('demo','live','funded') and p_server ~ '^[A-Za-z][A-Za-z0-9 ._-]{2,79}$'
 and p_symbol ~* '^(XAUUSD|GOLD)[A-Za-z0-9._-]{0,12}$'
 and (p_broker<>'deriv' or p_server=case when p_type='real' then 'DerivSVG-Server' else 'Deriv-Demo' end),false)$$;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_broker_identity;
alter table public.galaxy_labs_connections add constraint galaxy_labs_broker_identity check(galaxy_lab_broker_valid(broker,server,account_type,symbol,account_purpose));

drop function if exists public.reserve_galaxy_lab(uuid,text,text,text);
create or replace function public.reserve_galaxy_lab(p_user uuid,p_login text,p_encrypted_password text,p_account_type text default 'demo',p_broker text default 'deriv',p_server text default null,p_symbol text default 'XAUUSD',p_account_purpose text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_slot smallint;v_index smallint;v_capacity integer;v_server text:=coalesce(p_server,case when p_account_type='real' then 'DerivSVG-Server' else 'Deriv-Demo' end);
 v_purpose text:=coalesce(p_account_purpose,case when p_account_type='real' then 'live' else 'demo' end);v_row galaxy_labs_connections;v_attempt galaxy_labs_attempts;
begin
 if not galaxy_lab_broker_valid(p_broker,v_server,p_account_type,p_symbol,v_purpose) then raise exception 'INVALID_SERVER';end if;
 if not exists(select 1 from profiles where id=p_user and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED';end if;
 if not exists(select 1 from galaxy_labs_protected_accounts) then raise exception 'SERVICE_UNAVAILABLE';end if;
 if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' or exists(select 1 from galaxy_labs_protected_accounts where login=p_login) then raise exception 'INVALID_LOGIN';end if;
 if p_encrypted_password is null or length(p_encrypted_password) not between 64 and 2048 or p_encrypted_password !~ '^[A-Za-z0-9+/]+={0,2}$' then raise exception 'INVALID_PASSWORD';end if;
 perform pg_advisory_xact_lock(20261203,2);
 if (select count(*) from galaxy_labs_connections where user_id=p_user)>=3 then raise exception 'ACCOUNT_LIMIT_REACHED';end if;
 if exists(select 1 from galaxy_labs_connections where server=v_server and login=p_login) then raise exception 'ACCOUNT_ALREADY_CONNECTED';end if;
 if not exists(select 1 from galaxy_labs_runtime where id and worker_seen_at>=clock_timestamp()-interval '45 seconds') then raise exception 'WORKER_OFFLINE';end if;
 select capacity into v_capacity from galaxy_labs_runtime where id;
 select candidate::smallint into v_slot from generate_series(1,v_capacity) candidate where not exists(select 1 from galaxy_labs_connections where slot=candidate) order by candidate limit 1;
 if v_slot is null then raise exception 'CAPACITY_FULL';end if;
 select candidate::smallint into v_index from generate_series(1,3) candidate where not exists(select 1 from galaxy_labs_connections where user_id=p_user and account_index=candidate) order by candidate limit 1;
 insert into galaxy_labs_attempts(user_id) values(p_user) on conflict do nothing;
 select * into v_attempt from galaxy_labs_attempts where user_id=p_user for update;
 if v_attempt.window_started_at<clock_timestamp()-interval '10 minutes' then update galaxy_labs_attempts set attempts=0,window_started_at=clock_timestamp() where user_id=p_user;
 elsif v_attempt.attempts>=6 then raise exception 'RATE_LIMITED';end if;
 update galaxy_labs_attempts set attempts=attempts+1 where user_id=p_user;
 insert into galaxy_labs_connections(user_id,slot,account_index,login,encrypted_password,account_type,server,symbol,broker,account_purpose)
 values(p_user,v_slot,v_index,p_login,p_encrypted_password,p_account_type,v_server,p_symbol,p_broker,v_purpose) returning * into v_row;
 return jsonb_build_object('id',v_row.id,'slot',v_row.slot,'accountIndex',v_row.account_index);
end;$$;

do $$begin
 if to_regprocedure('public.galaxy_lab_view_before_multibroker(public.galaxy_labs_connections)') is null then alter function public.galaxy_lab_view(public.galaxy_labs_connections) rename to galaxy_lab_view_before_multibroker;end if;
 if to_regprocedure('public.claim_galaxy_lab_jobs_before_multibroker()') is null then alter function public.claim_galaxy_lab_jobs() rename to claim_galaxy_lab_jobs_before_multibroker;end if;
end;$$;
create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$select galaxy_lab_view_before_multibroker(p_row)||jsonb_build_object('accountIndex',p_row.account_index,'broker',p_row.broker,'accountPurpose',p_row.account_purpose)$$;

-- The public wrapper keeps the persistent global pause field and authorization.
create or replace function public.get_galaxy_labs_before_global_pause() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=require_registered_member();v_count integer;v_capacity integer;v_rows jsonb;v_result jsonb;
begin
 perform expire_galaxy_labs();
 select capacity,(select count(*) from galaxy_labs_connections) into v_capacity,v_count from galaxy_labs_runtime where id;
 select coalesce(jsonb_agg(galaxy_lab_view(c) order by account_index),'[]'::jsonb) into v_rows from galaxy_labs_connections c where user_id=v_user;
 v_result:=jsonb_build_object('capacity',v_capacity,'occupied',v_count,'available',greatest(0,v_capacity-v_count),'accountLimit',3,
  'remainingAccounts',greatest(0,3-jsonb_array_length(v_rows)),'connections',v_rows,'connection',v_rows->0,
  'workerOnline',coalesce((select worker_seen_at>=clock_timestamp()-interval '45 seconds' from galaxy_labs_runtime where id),false),
  'canAdmin',is_galaxy_labs_admin(),'serverNow',clock_timestamp());
 return v_result||jsonb_build_object('slots',(select coalesce(jsonb_agg(jsonb_build_object('slot',n,'status',case when c.id is null then 'available' else galaxy_lab_view(c)->>'status' end) order by n),'[]'::jsonb) from generate_series(1,v_capacity) n left join galaxy_labs_connections c on c.slot=n));
end;$$;
create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare result jsonb;rows jsonb;
begin
 result:=claim_galaxy_lab_jobs_before_multibroker();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('broker',c.broker,'symbol',c.symbol,'accountIndex',c.account_index,'accountPurpose',c.account_purpose) order by c.slot),'[]'::jsonb)
 into rows from jsonb_array_elements(result->'jobs') j join galaxy_labs_connections c on c.id::text=j.value->>'id';
 return result||jsonb_build_object('jobs',rows);
end;$$;

-- Preserve all existing proof/risk checks; only replace the fixed instrument assertion.
do $$declare name text;definition text;begin
 foreach name in array array['public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean)','public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb)'] loop
  select pg_get_functiondef(name::regprocedure) into definition;
  definition:=replace(definition,concat('p_heartbeat->>',chr(39),'symbol',chr(39),'=',chr(39),'XAUUSD',chr(39)),concat('p_heartbeat->>',chr(39),'symbol',chr(39),'=v_row.symbol'));
  execute definition;
 end loop;
 select pg_get_functiondef('public.set_galaxy_labs_capacity(integer)'::regprocedure) into definition;
 execute replace(definition,'between 2 and 7','between 2 and 12');
end;$$;
revoke all on function public.galaxy_lab_broker_valid(text,text,text,text,text),public.galaxy_lab_view_before_multibroker(public.galaxy_labs_connections),public.claim_galaxy_lab_jobs_before_multibroker(),public.galaxy_lab_view(public.galaxy_labs_connections),public.get_galaxy_labs_before_global_pause(),public.reserve_galaxy_lab(uuid,text,text,text,text,text,text,text),public.claim_galaxy_lab_jobs() from public,anon,authenticated;
grant execute on function public.reserve_galaxy_lab(uuid,text,text,text,text,text,text,text),public.claim_galaxy_lab_jobs() to service_role;
notify pgrst,'reload schema';

update public.galaxy_labs_connections set account_purpose='live' where account_type='real' and account_purpose='demo';
