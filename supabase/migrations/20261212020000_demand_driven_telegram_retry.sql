-- Keep the one-second retry cadence only while the outbox needs it. Inserts
-- wake the existing job transactionally; no extra polling service is needed.
begin;
create or replace function public.sync_scanner_telegram_retry() returns void
language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
declare retry_needed boolean; retry_job bigint;
begin
  -- Use the same first lock as claim_scanner_telegram_job. Never introduce
  -- an advisory-lock -> settings-lock inversion with the existing claimant.
  perform 1 from public.scanner_telegram_settings where id for update;
  if not found then return; end if;
  select jobid into retry_job from cron.job where jobname='galaxy-scanner-telegram';
  if retry_job is null then return; end if;
  retry_needed:=exists(select 1 from public.scanner_telegram_settings where id and enabled)
    and exists(select 1 from public.scanner_telegram_jobs
      where state='pending' and attempts<8 and expires_at>now());
  if exists(select 1 from cron.job where jobid=retry_job and active is distinct from retry_needed) then
    perform cron.alter_job(retry_job,active:=retry_needed);
  end if;
end; $$;

create or replace function public.wake_scanner_telegram_retry() returns trigger
language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
begin
  perform public.sync_scanner_telegram_retry();
  return null;
end; $$;
revoke all on function public.sync_scanner_telegram_retry(),public.wake_scanner_telegram_retry() from public,anon,authenticated;
grant execute on function public.sync_scanner_telegram_retry() to service_role;

drop trigger if exists scanner_telegram_retry_demand on public.scanner_telegram_jobs;
-- Do not run on job UPDATE: the claimant already locks settings first, while
-- acknowledgements lock their job first. The next retry tick puts an empty
-- queue to sleep, without creating a job-lock -> settings-lock inversion.
create trigger scanner_telegram_retry_demand after insert on public.scanner_telegram_jobs
  for each statement execute function public.wake_scanner_telegram_retry();
drop trigger if exists scanner_telegram_retry_enabled on public.scanner_telegram_settings;
create trigger scanner_telegram_retry_enabled after update of enabled on public.scanner_telegram_settings
  for each statement execute function public.wake_scanner_telegram_retry();

-- Even an abandoned/expired final job must put the scheduler back to sleep.
-- The wrapper retains the dispatch lease, rate limit, and transport behavior.
do $$begin
 if to_regprocedure('public.dispatch_scanner_telegram_before_demand()') is null then
  alter function public.dispatch_scanner_telegram() rename to dispatch_scanner_telegram_before_demand;
 end if;
end; $$;
create or replace function public.dispatch_scanner_telegram() returns void
language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
begin
  perform public.sync_scanner_telegram_retry();
  perform public.dispatch_scanner_telegram_before_demand();
end; $$;
revoke all on function public.dispatch_scanner_telegram(),public.dispatch_scanner_telegram_before_demand() from public,anon,authenticated;
grant execute on function public.dispatch_scanner_telegram() to service_role;
select public.sync_scanner_telegram_retry();
notify pgrst,'reload schema';
commit;
