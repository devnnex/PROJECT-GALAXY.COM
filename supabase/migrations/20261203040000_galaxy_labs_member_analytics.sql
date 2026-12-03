-- Galaxy Labs member analytics: own data only; administration remains owner-only.
create or replace function public.get_my_galaxy_labs_analytics(p_period_days integer default 30) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_rows jsonb;v_now timestamptz:=clock_timestamp();v_start timestamptz;v_user uuid;
begin
 v_user:=public.require_registered_member();
 if p_period_days is null or p_period_days not in (0,7,30,90) then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 v_start:=case when p_period_days=0 then '-infinity'::timestamptz else v_now-make_interval(days=>p_period_days) end;
 with intervals as (
  select a.connection_id,a.state,greatest(a.started_at,v_start) as from_at,
   least(coalesce(a.ended_at,a.last_seen_at+interval '30 seconds'),v_now) as to_at
  from public.galaxy_labs_analytics_activity a
  where exists(select 1 from public.galaxy_labs_analytics_accounts own where own.connection_id=a.connection_id and own.user_id=v_user) and a.started_at<=v_now and coalesce(a.ended_at,a.last_seen_at+interval '30 seconds')>=v_start
 ), times as (
  select connection_id,coalesce(sum(greatest(0,extract(epoch from to_at-from_at))) filter(where state='active'),0) as active_seconds,
   coalesce(sum(greatest(0,extract(epoch from to_at-from_at))) filter(where state='paused'),0) as paused_seconds
  from intervals group by connection_id
 ) select coalesce(jsonb_agg(jsonb_build_object(
  'connectionId',a.connection_id,'userId',a.user_id,'name',p.name,'username',p.username,'email',u.email,
  'login',a.login,'accountType',a.account_type,'server',a.server,'createdAt',a.created_at,'disconnectedAt',a.disconnected_at,
  'status',case when a.disconnected_at is not null then 'disconnected' when c.id is not null then public.galaxy_lab_view(c)->>'status' else a.status end,
  'lastSeenAt',a.last_seen_at,'metrics',a.metrics,
  'daily',coalesce((select jsonb_agg(d.metrics order by d.day) from public.galaxy_labs_analytics_daily d where d.connection_id=a.connection_id and (p_period_days=0 or d.day>=(((v_now at time zone 'UTC')+coalesce((a.metrics->>'serverUtcOffsetSeconds')::integer,0)*interval '1 second')::date-(p_period_days-1)))),'[]'::jsonb),
  'activeSeconds',coalesce(t.active_seconds,0),'pausedSeconds',coalesce(t.paused_seconds,0),
  'unobservedSeconds',greatest(0,extract(epoch from least(coalesce(a.disconnected_at,v_now),v_now)-greatest(a.created_at,v_start))-coalesce(t.active_seconds,0)-coalesce(t.paused_seconds,0)),
  'activity',coalesce((select jsonb_agg(jsonb_build_object('state',i.state,'from',i.from_at,'to',i.to_at) order by i.from_at) from (select * from intervals where connection_id=a.connection_id and to_at>=from_at order by from_at desc limit 500) i),'[]'::jsonb),
  'activityTruncated',(select count(*)>500 from intervals where connection_id=a.connection_id),
  'events',coalesce((select jsonb_agg(jsonb_build_object('at',e.at,'kind',e.kind,'state',e.state) order by e.at) from (select * from public.galaxy_labs_analytics_events where connection_id=a.connection_id and at>=v_start order by at desc,id desc limit 200) e),'[]'::jsonb),
  'eventsTruncated',(select count(*)>200 from public.galaxy_labs_analytics_events where connection_id=a.connection_id and at>=v_start)
 ) order by a.created_at desc),'[]'::jsonb) into v_rows
 from public.galaxy_labs_analytics_accounts a join public.profiles p on p.id=a.user_id join auth.users u on u.id=a.user_id
 left join public.galaxy_labs_connections c on c.id=a.connection_id left join times t on t.connection_id=a.connection_id where a.user_id=v_user;
 return jsonb_build_object('canAdmin',false,'canViewOwn',true,'userId',v_user,'serverNow',v_now,'periodDays',p_period_days,'accounts',v_rows);
end;$$;

revoke all on function public.get_my_galaxy_labs_analytics(integer) from public,anon,authenticated;
grant execute on function public.get_my_galaxy_labs_analytics(integer) to authenticated;
notify pgrst,'reload schema';
