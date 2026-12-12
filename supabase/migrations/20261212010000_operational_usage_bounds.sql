-- Bound operational metadata, preserving business records and live scheduling.
begin;

create or replace function public.cleanup_galaxy_cron_history(p_limit integer default 20000) returns integer
language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
declare removed integer;
begin
  -- Never prune in-flight rows or another database/operator's history.
  with expired as (
    select runid from cron.job_run_details
    where username=current_user and database=current_database()
      and ((status='succeeded' and end_time<now()-interval '24 hours')
        or (status='failed' and end_time<now()-interval '14 days'))
    -- Reuse cron's primary key; adding an index to a near-full database would
    -- temporarily increase the very storage pressure this migration addresses.
    order by runid limit greatest(1,least(coalesce(p_limit,20000),20000))
    for update skip locked
  )
  delete from cron.job_run_details d using expired e where d.runid=e.runid;
  get diagnostics removed=row_count;
  return removed;
end; $$;
revoke all on function public.cleanup_galaxy_cron_history(integer) from public,anon,authenticated;
grant execute on function public.cleanup_galaxy_cron_history(integer) to service_role;

-- One fenced dispatcher covers the entire bounded Telegram drain. Job leases
-- remain the authority for individual sends; first delivery still runs inline.
alter table public.scanner_telegram_settings add column if not exists dispatch_id uuid;
create or replace function public.dispatch_scanner_telegram() returns void
language plpgsql security definer set search_path=public,vault,net,pg_temp as $$
declare v_url text; v_secret text; v_dispatch uuid:=gen_random_uuid();
begin
  if not exists(select 1 from public.scanner_telegram_settings where id and enabled
    and dispatch_until<=now() and next_send_at<=now()) then return; end if;
  if not exists(select 1 from public.scanner_telegram_jobs where state='pending' and attempts<8
    and expires_at>now() and next_attempt_at<=now() and leased_until<=now()) then return; end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name='galaxy_telegram_dispatch_url' limit 1;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name='galaxy_telegram_dispatch_secret' limit 1;
  if v_url is null or v_secret is null then return; end if;
  update public.scanner_telegram_settings set dispatch_until=now()+interval '35 seconds',dispatch_id=v_dispatch
    where id and enabled and dispatch_until<=now() and next_send_at<=now();
  if not found then return; end if;
  perform net.http_post(url:=v_url,headers:=jsonb_build_object('Content-Type','application/json','x-galaxy-telegram-secret',v_secret),
    body:=jsonb_build_object('dispatchId',v_dispatch),timeout_milliseconds:=30000);
exception when others then
  -- Failure of delivery infrastructure must not roll back a committed event.
  return;
end; $$;

create or replace function public.release_scanner_telegram_dispatch(p_dispatch_id uuid) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.scanner_telegram_settings set dispatch_until='-infinity',dispatch_id=null
    where id and dispatch_id=p_dispatch_id;
  return found;
end; $$;
revoke all on function public.release_scanner_telegram_dispatch(uuid) from public,anon,authenticated;
grant execute on function public.release_scanner_telegram_dispatch(uuid) to service_role;

-- Existing one-second retries and immediate event delivery stay in place.
select cron.schedule('galaxy-operational-retention','*/10 * * * *','select public.cleanup_galaxy_cron_history();');
notify pgrst,'reload schema';
commit;
