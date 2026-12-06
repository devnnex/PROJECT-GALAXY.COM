-- The owner explicitly approved execution, broker margin limits, disabled daily
-- and custom spread caps, and a 44/49-of-initial-equity per-operation close.
-- Actual account readiness still comes from fresh, scoped EA evidence.
create or replace function public.get_macro_news()
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare member_id uuid; administrator boolean;
begin
 member_id:=require_registered_member();administrator:=is_galaxy_labs_admin();
 return jsonb_build_object('serverNow',clock_timestamp(),'canAdmin',administrator,
  'strategy',jsonb_build_object('name','News Breakout Long Only','entryDistanceUSD',10,'secondsBefore',60,
   'guardMinutes',30,'forcedCloseMinutes',2,'resumeMinutes',60,'brokerMarginOnly',true,
   'maxSpreadUSD',0,'maxDailyLoss',0,'capitalLossPercent',44.0/49.0*100.0,
   'takeProfitNFPUSD',30,'takeProfitCPIUSD',15,'takeProfitPPIUSD',15,'stopLossUSD',0,
   'pendingExpirySeconds',120,'riskConfiguration','account_reports'),
  'events',coalesce((select jsonb_agg(e.payload order by e.scheduled_at) from macro_news_events e
   where e.scheduled_at>=clock_timestamp()-interval '7 days' and e.scheduled_at<clock_timestamp()+interval '400 days'),'[]'::jsonb),
  'reports',coalesce((select jsonb_agg(r.payload||jsonb_build_object('fresh',r.as_of>clock_timestamp()-interval '30 seconds'))
   from macro_news_runtime r where administrator or exists(select 1 from galaxy_labs_connections c
    where c.id=r.connection_id and c.user_id=member_id and c.status<>'disconnected')),'[]'::jsonb));
end;$$;
revoke all on function public.get_macro_news() from public,anon;
grant execute on function public.get_macro_news() to authenticated;
