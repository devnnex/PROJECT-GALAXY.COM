-- Counters only: no prompts, answers, account balances or private conversations.
create table if not exists public.assistant_usage (
  key text primary key,
  day date not null,
  day_count integer not null default 0,
  minute_start timestamptz not null,
  minute_count integer not null default 0
);
alter table public.assistant_usage enable row level security;
revoke all on public.assistant_usage from public, anon, authenticated;

create or replace function public.consume_assistant_quota(p_user uuid, p_global_limit integer default 45)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare
  v_now timestamptz := clock_timestamp();
  v_day date := (v_now at time zone 'UTC')::date;
  v_minute timestamptz := date_trunc('minute',v_now);
  v_global public.assistant_usage;
  v_member public.assistant_usage;
begin
  if p_global_limit is null or p_global_limit < 1 or p_global_limit > 900 then raise exception 'Invalid limit'; end if;
  if not exists(select 1 from public.profiles where id=p_user and status='ACTIVE' and not is_guest) then
    raise exception 'Active account required';
  end if;
  -- A transaction lock serializes both shared and per-account budgets across Edge isolates.
  perform pg_advisory_xact_lock(29092026,1);
  insert into public.assistant_usage(key,day,minute_start) values('global',v_day,v_minute),(p_user::text,v_day,v_minute)
    on conflict(key) do nothing;
  update public.assistant_usage set day=v_day,day_count=0 where key in ('global',p_user::text) and day<>v_day;
  update public.assistant_usage set minute_start=v_minute,minute_count=0 where key in ('global',p_user::text) and minute_start<>v_minute;
  select * into v_global from public.assistant_usage where key='global';
  select * into v_member from public.assistant_usage where key=p_user::text;
  if v_global.day_count>=p_global_limit or v_member.day_count>=15 then
    return jsonb_build_object('allowed',false,'retryAfter',ceil(extract(epoch from (((v_day+1)::timestamp at time zone 'UTC')-v_now))));
  end if;
  if v_global.minute_count>=15 or v_member.minute_count>=4 then
    return jsonb_build_object('allowed',false,'retryAfter',greatest(1,ceil(extract(epoch from (v_minute+interval '1 minute'-v_now)))));
  end if;
  update public.assistant_usage set day_count=day_count+1,minute_count=minute_count+1 where key in ('global',p_user::text);
  return jsonb_build_object('allowed',true);
end;
$$;
revoke all on function public.consume_assistant_quota(uuid,integer) from public,anon,authenticated;
grant execute on function public.consume_assistant_quota(uuid,integer) to service_role;
notify pgrst,'reload schema';
