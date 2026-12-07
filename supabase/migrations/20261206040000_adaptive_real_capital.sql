-- Policy v2: publish observed dynamic real-USD capital references; no trade execution in SQL.
create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'slot',p_row.slot,'login',p_row.login,'server',p_row.server,'accountType',p_row.account_type,
  'riskPolicyVersion',p_row.heartbeat->'riskPolicyVersion','realUsdRiskPolicy',p_row.heartbeat->'realUsdRiskPolicy',
  'accountCurrency',p_row.heartbeat->'accountCurrency','realCapitalReady',p_row.heartbeat->'realCapitalReady',
  'realMinimumCapital',p_row.heartbeat->'realMinimumCapital','realReferenceLot',p_row.heartbeat->'realReferenceLot','realReferenceMoveUSD',p_row.heartbeat->'realReferenceMoveUSD',
  'lotSize',p_row.lot_size,
  'lotSizeSupported',p_row.heartbeat->'lotControlVersion'='1'::jsonb,
  'volumeMin',p_row.heartbeat->'volumeMin','volumeMax',p_row.heartbeat->'volumeMax','volumeStep',p_row.heartbeat->'volumeStep',
  'lotSizeApplied',coalesce(p_row.heartbeat->'lotControlVersion'='1'::jsonb and p_row.heartbeat->'lotSizeValid'='true'::jsonb
    and p_row.heartbeat->>'commandVersion'=p_row.version::text and p_row.last_heartbeat_at>=clock_timestamp()-interval '30 seconds'
    and coalesce(p_row.heartbeat->'lotSize','null'::jsonb)=coalesce(to_jsonb(p_row.lot_size),'null'::jsonb),false),
  'symbol',p_row.symbol,'timeframe',p_row.timeframe,'expiresAt',p_row.expires_at,'version',p_row.version,
  'accountExpired',p_row.expires_at is not null and p_row.expires_at<=clock_timestamp(),
  'status',case when p_row.desired_state='disconnected' then 'disconnecting'
   when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'reconnecting'
   else p_row.status end,'desiredState',p_row.desired_state,
  'messageCode',case when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'CONNECTION_LOST' else p_row.message_code end,
  'lastHeartbeatAt',p_row.last_heartbeat_at,'createdAt',p_row.created_at,
  'proof',case when p_row.heartbeat is null then null else (select jsonb_object_agg(key,value) from jsonb_each(p_row.heartbeat)
   where key in ('login','server','mode','symbol','period','commandVersion','positions','orders','initialized','connected','terminalTradeAllowed','mqlTradeAllowed','accountTradeAllowed','accountExpertAllowed','entryEnabled','lotControlVersion','lotSize','lotSizeValid','volumeMin','volumeMax','volumeStep','riskPolicyVersion','realUsdRiskPolicy','accountCurrency','realCapitalReady','realMinimumCapital','realReferenceLot','realReferenceMoveUSD')) end);
$$;




revoke all on function public.galaxy_lab_view(public.galaxy_labs_connections) from public,anon,authenticated;
notify pgrst,'reload schema';
