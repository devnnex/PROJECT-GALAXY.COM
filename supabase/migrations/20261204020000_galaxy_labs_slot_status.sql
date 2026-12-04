-- Galaxy Labs: anonymous slot state and owner-only identity drill-down.
create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'slot',p_row.slot,'login',p_row.login,'server',p_row.server,'accountType',p_row.account_type,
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
declare v_user uuid:=public.require_registered_member();v_capacity integer;v_count integer;v_worker boolean;v_connection jsonb;v_slots jsonb;v_now timestamptz:=clock_timestamp();
begin
 perform public.expire_galaxy_labs();
 with current_connections as materialized(select * from public.galaxy_labs_connections)
 select r.capacity,(select count(*) from current_connections),coalesce(r.worker_seen_at>=v_now-interval '45 seconds',false),
  (select public.galaxy_lab_view(c) from current_connections c where c.user_id=v_user),
  (select coalesce(jsonb_agg(jsonb_build_object('slot',s.number,'status',case
    when c.id is null then 'available'
    when c.desired_state='disconnected' then 'disconnecting'
    when c.status in ('active','paused') and (r.worker_seen_at is null or r.worker_seen_at<v_now-interval '45 seconds' or c.last_heartbeat_at is null or c.last_heartbeat_at<v_now-interval '30 seconds') then 'reconnecting'
    when c.status in ('active','paused') and c.status<>c.desired_state then 'provisioning'
    else c.status end) order by s.number),'[]'::jsonb)
   from generate_series(1,r.capacity) s(number) left join current_connections c on c.slot=s.number)
 into v_capacity,v_count,v_worker,v_connection,v_slots from public.galaxy_labs_runtime r where r.id;
 if v_capacity is null then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 return jsonb_build_object('capacity',v_capacity,'occupied',v_count,'available',v_capacity-v_count,'slots',v_slots,
  'workerOnline',v_worker,'canAdmin',public.is_galaxy_labs_admin(),'serverNow',v_now,'connection',v_connection);
end;$$;

revoke all on function public.galaxy_lab_view(public.galaxy_labs_connections),public.get_galaxy_labs() from public,anon,authenticated;
grant execute on function public.get_galaxy_labs() to authenticated;
notify pgrst,'reload schema';
