-- Additive read-only member context. No chat/client RPC can send broker orders.
create table if not exists public.macro_news_events(
 event_id text primary key, scheduled_at timestamptz not null,
 verified_at timestamptz not null, payload jsonb not null,
 updated_at timestamptz not null default clock_timestamp()
);
create table if not exists public.macro_news_runtime(
 target text primary key, connection_id uuid, as_of timestamptz not null,
 payload jsonb not null
);
alter table public.macro_news_events enable row level security;
alter table public.macro_news_runtime enable row level security;
revoke all on public.macro_news_events,public.macro_news_runtime from public,anon,authenticated;
grant all on public.macro_news_events,public.macro_news_runtime to service_role;

create or replace function public.ingest_macro_news(p_events jsonb,p_reports jsonb,p_as_of timestamptz)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare item jsonb; family text; cid uuid; target_name text;
begin
 if p_as_of is null or abs(extract(epoch from clock_timestamp()-p_as_of))>90
 or jsonb_typeof(p_events)<>'array' or jsonb_array_length(p_events)>100
 or jsonb_typeof(p_reports)<>'array' or jsonb_array_length(p_reports)>9 then raise exception 'INVALID_REQUEST';end if;
 for item in select value from jsonb_array_elements(p_events) loop
  family:=item->>'event_type';
  if family not in ('US_NFP','US_CPI','US_PPI','US_FOMC','US_FOMC_MINUTES')
  or item->>'country'<>'US' or item->>'currency'<>'USD'
  or length(item->>'event_id') not between 3 and 100
  or (family not in ('US_NFP','US_CPI','US_PPI') and coalesce((item->>'trading_allowed')::boolean,false))
  or (item->>'last_verified_at')::timestamptz>clock_timestamp()+interval '5 seconds'
  then raise exception 'INVALID_REQUEST';end if;
  insert into macro_news_events(event_id,scheduled_at,verified_at,payload)
  values(item->>'event_id',(item->>'scheduled_at_utc')::timestamptz,(item->>'last_verified_at')::timestamptz,item)
  on conflict(event_id) do update set scheduled_at=excluded.scheduled_at,verified_at=excluded.verified_at,
   payload=excluded.payload,updated_at=clock_timestamp()
  where macro_news_events.verified_at<=excluded.verified_at;
 end loop;
 for item in select value from jsonb_array_elements(p_reports) loop
  target_name:=item->>'target';cid:=nullif(item->>'connectionId','')::uuid;
  if target_name not in ('owner-demo','owner-real') then
   if not exists(select 1 from galaxy_labs_connections c where c.id=cid
    and target_name='slot-'||c.slot::text and c.status<>'disconnected') then continue;end if;
  elsif cid is not null then raise exception 'INVALID_REQUEST';end if;
  if abs(extract(epoch from clock_timestamp())-(item->>'asOf')::numeric)>30 then continue;end if;
  insert into macro_news_runtime(target,connection_id,as_of,payload)
  values(target_name,cid,to_timestamp((item->>'asOf')::double precision),item)
  on conflict(target) do update set connection_id=excluded.connection_id,as_of=excluded.as_of,payload=excluded.payload
   where macro_news_runtime.as_of<=excluded.as_of;
 end loop;
 return jsonb_build_object('ok',true);
end;$$;
revoke all on function public.ingest_macro_news(jsonb,jsonb,timestamptz) from public,anon,authenticated;
grant execute on function public.ingest_macro_news(jsonb,jsonb,timestamptz) to service_role;

create or replace function public.get_macro_news()
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare member_id uuid; administrator boolean;
begin
 member_id:=require_registered_member();administrator:=is_galaxy_labs_admin();
 return jsonb_build_object('serverNow',clock_timestamp(),'canAdmin',administrator,
  'strategy',jsonb_build_object('name','News Breakout Long Only','entryDistanceUSD',10,'secondsBefore',60,
   'guardMinutes',30,'forcedCloseMinutes',2,'resumeMinutes',60,'riskComplete',false,
   'riskConfiguration','MT5 / owner-controlled presets'),
  'events',coalesce((select jsonb_agg(e.payload order by e.scheduled_at) from macro_news_events e
   where e.scheduled_at>=clock_timestamp()-interval '7 days' and e.scheduled_at<clock_timestamp()+interval '400 days'),'[]'::jsonb),
  'reports',coalesce((select jsonb_agg(r.payload||jsonb_build_object('fresh',r.as_of>clock_timestamp()-interval '30 seconds'))
   from macro_news_runtime r where administrator or exists(select 1 from galaxy_labs_connections c
    where c.id=r.connection_id and c.user_id=member_id and c.status<>'disconnected')),'[]'::jsonb));
end;$$;
revoke all on function public.get_macro_news() from public,anon;
grant execute on function public.get_macro_news() to authenticated;
