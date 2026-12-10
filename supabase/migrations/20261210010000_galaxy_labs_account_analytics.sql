-- v1 is the legacy bot-only projection; v2 includes all account BUY/SELL deals.
create or replace function public.ingest_galaxy_lab_analytics(p_id uuid,p_version bigint,p_lease_token uuid,p_heartbeat jsonb,p_analytics jsonb) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections;v_archive public.galaxy_labs_analytics_accounts;v_day jsonb;v_key text;
 v_as_of bigint;v_since bigint;v_now bigint:=floor(extract(epoch from clock_timestamp()));v_date date;v_last date;v_clean jsonb;v_daily jsonb:='[]'::jsonb;
 v_stats text[]:=array['netProfit','grossProfit','grossLoss','commission','swap','fees','closedTrades','winningTrades','losingTrades','breakevenTrades'];
begin
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp()
  then return jsonb_build_object('accepted',false);end if;
 -- Independent telemetry uses the same identity/permission proof as operational success.
 if not coalesce(jsonb_typeof(p_heartbeat->'login')='string' and p_heartbeat->>'login'=v_row.login
  and p_heartbeat->>'server'=v_row.server and p_heartbeat->>'mode'=case when v_row.account_type='real' then '2' else '0' end
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb
  and jsonb_typeof(p_heartbeat->'entryEnabled')='boolean'
  and (v_row.desired_state='active' or p_heartbeat->'entryEnabled'='false'::jsonb),false) then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['mode','period','commandVersion','positions','orders'] loop
  if jsonb_typeof(p_heartbeat->v_key) is distinct from 'number' or trunc((p_heartbeat->>v_key)::numeric)<>(p_heartbeat->>v_key)::numeric
   or (p_heartbeat->>v_key)::numeric<0 or (v_key in ('positions','orders') and (p_heartbeat->>v_key)::numeric>10000) then return jsonb_build_object('accepted',false);end if;
 end loop;
 if jsonb_typeof(p_analytics) is distinct from 'object' or coalesce(p_analytics->'schemaVersion','null'::jsonb) not in ('1'::jsonb,'2'::jsonb) or p_analytics->>'dayBasis' is distinct from 'broker'
  or coalesce(p_analytics->>'currency','')!~'^[A-Z][A-Z0-9]{2,7}$' or not public.valid_galaxy_lab_statistics(p_analytics)
  or jsonb_typeof(p_analytics->'daily') is distinct from 'array' then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['asOf','since','currencyDigits','serverUtcOffsetSeconds','excludedMixedPositions'] loop
  if jsonb_typeof(p_analytics->v_key) is distinct from 'number' or trunc((p_analytics->>v_key)::numeric)<>(p_analytics->>v_key)::numeric then return jsonb_build_object('accepted',false);end if;
 end loop;
 if (p_analytics->>'currencyDigits')::numeric not between 0 and 8 or (p_analytics->>'serverUtcOffsetSeconds')::numeric not between -50400 and 50400
  or (p_analytics->>'excludedMixedPositions')::numeric not between 0 and 10000000 then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['balance','equity','floatingBot'] loop
  if jsonb_typeof(p_analytics->v_key) is distinct from 'number' or abs((p_analytics->>v_key)::numeric)>1e12 then return jsonb_build_object('accepted',false);end if;
 end loop;
 v_as_of:=(p_analytics->>'asOf')::bigint;v_since:=(p_analytics->>'since')::bigint;
 if v_as_of<v_now-90 or v_as_of>v_now+10 or v_since<>floor(extract(epoch from v_row.created_at)) or v_since>v_as_of or jsonb_array_length(p_analytics->'daily')>92 then return jsonb_build_object('accepted',false);end if;
 v_last:=((to_timestamp(v_as_of) at time zone 'UTC')+(p_analytics->>'serverUtcOffsetSeconds')::integer*interval '1 second')::date;
 if (select count(distinct d->>'date') from jsonb_array_elements(p_analytics->'daily') d)<>jsonb_array_length(p_analytics->'daily') then return jsonb_build_object('accepted',false);end if;
 for v_day in select value from jsonb_array_elements(p_analytics->'daily') loop
  if not public.valid_galaxy_lab_statistics(v_day) or coalesce(v_day->>'date','')!~'^\d{4}-\d{2}-\d{2}$' then return jsonb_build_object('accepted',false);end if;
  v_date:=(v_day->>'date')::date;
  if v_date>v_last or v_date<v_last-91 or to_char(v_date,'YYYY-MM-DD')<>v_day->>'date'
   or (v_day->>'closedTrades')::numeric>(p_analytics->>'closedTrades')::numeric then return jsonb_build_object('accepted',false);end if;
  select jsonb_object_agg(key,value) into v_clean from jsonb_each(v_day) where key=any(v_stats||array['date']);
  v_daily:=v_daily||jsonb_build_array(v_clean);
 end loop;
 select jsonb_object_agg(key,value) into v_clean from jsonb_each(p_analytics) where key=any(v_stats||array['schemaVersion','asOf','since','currency','currencyDigits','dayBasis','serverUtcOffsetSeconds','balance','equity','floatingBot','excludedMixedPositions']);
 select * into v_archive from public.galaxy_labs_analytics_accounts where connection_id=p_id for update;
 if v_archive.metrics is not null and v_archive.metrics->>'currency' is distinct from v_clean->>'currency' then return jsonb_build_object('accepted',false);end if;
 if v_archive.metrics->'schemaVersion'='2'::jsonb and p_analytics->'schemaVersion'='1'::jsonb then return jsonb_build_object('accepted',false);end if;
 if v_archive.metrics_as_of is not null and v_archive.metrics_as_of>=v_as_of then
  return jsonb_build_object('accepted',v_archive.metrics_as_of=v_as_of and v_archive.metrics=v_clean and not exists(
   select 1 from jsonb_array_elements(v_daily) d left join public.galaxy_labs_analytics_daily saved on saved.connection_id=p_id and saved.day=(d->>'date')::date where saved.metrics is distinct from d));
 end if;
 update public.galaxy_labs_analytics_accounts set metrics=v_clean,metrics_as_of=v_as_of where connection_id=p_id;
 for v_day in select value from jsonb_array_elements(v_daily) loop
  insert into public.galaxy_labs_analytics_daily(connection_id,day,metrics,as_of) values(p_id,(v_day->>'date')::date,v_day,v_as_of)
   on conflict(connection_id,day) do update set metrics=excluded.metrics,as_of=excluded.as_of where public.galaxy_labs_analytics_daily.as_of<excluded.as_of;
 end loop;
 return jsonb_build_object('accepted',true);
exception when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow then return jsonb_build_object('accepted',false);
end;$$;

revoke all on function public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb) to service_role;
