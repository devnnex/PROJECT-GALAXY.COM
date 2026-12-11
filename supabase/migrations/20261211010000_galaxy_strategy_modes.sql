-- Account-selectable strategies and private versioned learning storage.
alter table public.galaxy_labs_connections add column if not exists strategy_id text not null default 'ranges';
alter table public.galaxy_labs_connections add column if not exists strategy_revision bigint not null default 0;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_strategy_selection;
alter table public.galaxy_labs_connections add constraint galaxy_strategy_selection check(strategy_id in ('ranges','liquidity_sweep','adaptive_runner') and strategy_revision between 0 and 9007199254740991);

create table if not exists public.galaxy_strategy_requests(
 request_id uuid primary key,user_id uuid not null,strategy_id text not null,targets jsonb not null,response jsonb not null,
 created_at timestamptz not null default clock_timestamp()
);
-- Keep individual outcomes, including actual execution costs; deduplicate windows in the training view.
create table if not exists public.galaxy_strategy_samples(
 connection_id uuid not null,sample_id text not null,strategy_id text not null,group_id text not null,
 at bigint not null,sample jsonb not null,created_at timestamptz not null default clock_timestamp(),
 primary key(connection_id,sample_id)
);
create index if not exists galaxy_strategy_samples_window on public.galaxy_strategy_samples(strategy_id,group_id,at);
create table if not exists public.galaxy_strategy_models(
 strategy_id text not null,version bigint not null,validation_through bigint not null,sha256 text not null,artifact jsonb not null,
 created_at timestamptz not null default clock_timestamp(),primary key(strategy_id,version),unique(strategy_id,sha256)
);
alter table public.galaxy_strategy_requests enable row level security;
alter table public.galaxy_strategy_samples enable row level security;
alter table public.galaxy_strategy_models enable row level security;
revoke all on public.galaxy_strategy_requests,public.galaxy_strategy_samples,public.galaxy_strategy_models from public,anon,authenticated;
grant all on public.galaxy_strategy_requests,public.galaxy_strategy_samples,public.galaxy_strategy_models to service_role;

create or replace function public.galaxy_strategy_number(p jsonb,lo numeric default -1000000,hi numeric default 1000000) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$begin
 return coalesce(jsonb_typeof(p)='number' and (p#>>'{}')::numeric between lo and hi,false);
exception when others then return false;end;$$;
create or replace function public.galaxy_strategy_integer(p jsonb,lo numeric default 0,hi numeric default 9007199254740991) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$begin
 return galaxy_strategy_number(p,lo,hi) and (p#>>'{}')::numeric=trunc((p#>>'{}')::numeric);
exception when others then return false;end;$$;
create or replace function public.galaxy_strategy_text(p jsonb,n integer) returns boolean
language sql immutable set search_path=public,pg_temp as $$select coalesce(jsonb_typeof(p)='string' and length(p#>>'{}') between 1 and n and (p#>>'{}')!~'[[:cntrl:]]',false)$$;
create or replace function public.galaxy_strategy_vector(p jsonb,lo numeric default -1000000,hi numeric default 1000000) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$declare v jsonb;begin
 if jsonb_typeof(p) is distinct from 'array' or jsonb_array_length(p)<>8 then return false;end if;
 for v in select value from jsonb_array_elements(p) loop if not galaxy_strategy_number(v,lo,hi) then return false;end if;end loop;return true;
end;$$;
create or replace function public.galaxy_strategy_sample_valid(p jsonb) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$begin
 return coalesce(jsonb_typeof(p)='object' and galaxy_strategy_text(p->'id',160) and galaxy_strategy_text(p->'groupId',200)
  and galaxy_strategy_integer(p->'at') and p->>'strategyId' in ('liquidity_sweep','adaptive_runner') and p->'policyVersion'='1'::jsonb
  and galaxy_strategy_vector(p->'features') and p->'label' in ('0'::jsonb,'1'::jsonb,'null'::jsonb)
  and (p->'resolvedAt'='null'::jsonb or galaxy_strategy_integer(p->'resolvedAt',(p->>'at')::numeric))
  and (p->'label'='null'::jsonb or p->'resolvedAt'<>'null'::jsonb)
  and (p->'netReturnR'='null'::jsonb or galaxy_strategy_number(p->'netReturnR'))
  and (p->'reason'='""'::jsonb or galaxy_strategy_text(p->'reason',256)),false);
exception when others then return false;end;$$;
create or replace function public.galaxy_strategy_model_valid(p jsonb) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$declare m jsonb:=p->'metrics';k text;begin
 if jsonb_typeof(p) is distinct from 'object' or octet_length(p::text)>131072 then return false;end if;
 if not coalesce(galaxy_strategy_integer(p->'version',1) and p->'policyVersion'='1'::jsonb and p->'featureVersion'='1'::jsonb
  and galaxy_strategy_vector(p->'weights',-20,20) and galaxy_strategy_vector(p->'mean') and galaxy_strategy_vector(p->'scale',0.000001)
  and galaxy_strategy_number(p->'bias',-20,20) and galaxy_strategy_integer(p->'trainSamples',200,10000000)
  and galaxy_strategy_integer(p->'validationSamples',100,10000000) and galaxy_strategy_integer(p->'trainingThrough')
  and galaxy_strategy_integer(p->'validationThrough',(p->>'trainingThrough')::numeric+1)
  and galaxy_strategy_integer(p->'trainedAt',(p->>'validationThrough')::numeric)
  and jsonb_typeof(p->'sha256')='string' and p->>'sha256' ~ '^[a-f0-9]{64}$' and jsonb_typeof(m)='object',false) then return false;end if;
 if (p-array['version','policyVersion','featureVersion','weights','mean','scale','bias','trainSamples','validationSamples','trainingThrough','validationThrough','trainedAt','metrics','sha256'])<>'{}'::jsonb
  or (m-array['logLoss','baselineLogLoss','activeLogLoss','meanNetR','baselineMeanNetR','maxDrawdownR','baselineMaxDrawdownR','validationCostSamples','selectedCostSamples'])<>'{}'::jsonb then return false;end if;
 foreach k in array array['logLoss','baselineLogLoss','maxDrawdownR','baselineMaxDrawdownR'] loop
  if not galaxy_strategy_number(m->k,0,1000000) then return false;end if;
 end loop;
 return coalesce((m->'activeLogLoss'='null'::jsonb or galaxy_strategy_number(m->'activeLogLoss',0,1000000))
  and galaxy_strategy_number(m->'meanNetR') and galaxy_strategy_number(m->'baselineMeanNetR')
  and galaxy_strategy_integer(m->'validationCostSamples',100,(p->>'validationSamples')::numeric)
  and galaxy_strategy_integer(m->'selectedCostSamples',30,(p->>'validationSamples')::numeric)
  and (m->>'logLoss')::numeric<(m->>'baselineLogLoss')::numeric
  and (m->'activeLogLoss'='null'::jsonb or (m->>'logLoss')::numeric<(m->>'activeLogLoss')::numeric)
  and (m->>'meanNetR')::numeric>=(m->>'baselineMeanNetR')::numeric
  and (m->>'maxDrawdownR')::numeric<=(m->>'baselineMaxDrawdownR')::numeric,false);
exception when others then return false;end;$$;

create or replace function public.set_galaxy_lab_strategies(p_request_id uuid,p_strategy text,p_targets jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare uid uuid:=require_registered_member();admin boolean:=is_galaxy_labs_admin();t jsonb;c galaxy_labs_connections;canonical jsonb;previous galaxy_strategy_requests;result jsonb;rows jsonb:='[]'::jsonb;n integer;
begin
 if p_request_id is null or p_strategy is null or p_strategy not in ('ranges','liquidity_sweep','adaptive_runner') or jsonb_typeof(p_targets) is distinct from 'array' then raise exception 'INVALID_REQUEST';end if;
 n:=jsonb_array_length(p_targets);if n<1 or n>12 or (not admin and n>3) then raise exception 'INVALID_REQUEST';end if;
 for t in select value from jsonb_array_elements(p_targets) loop
  if jsonb_typeof(t) is distinct from 'object' or jsonb_typeof(t->'connectionId') is distinct from 'string'
   or t->>'connectionId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
   or not galaxy_strategy_integer(t->'revision') then raise exception 'INVALID_REQUEST';end if;
 end loop;
 if (select count(distinct (value->>'connectionId')::uuid) from jsonb_array_elements(p_targets))<>n then raise exception 'INVALID_REQUEST';end if;
 select jsonb_agg(jsonb_build_object('connectionId',(value->>'connectionId')::uuid,'revision',(value->>'revision')::bigint) order by (value->>'connectionId')::uuid) into canonical from jsonb_array_elements(p_targets);
 -- One lock orders group requests and idempotence checks. All ownership is checked before CAS or any write.
 perform pg_advisory_xact_lock(20261211,1);
 for t in select value from jsonb_array_elements(canonical) loop
  select * into c from galaxy_labs_connections where id=(t->>'connectionId')::uuid for update;
  if not found then raise exception 'CONNECTION_NOT_FOUND';end if;
  if not admin and c.user_id<>uid then raise exception 'ACCESS_DENIED';end if;
 end loop;
 select * into previous from galaxy_strategy_requests where request_id=p_request_id;
 if found then
  if previous.user_id<>uid then raise exception 'ACCESS_DENIED';end if;
  if previous.strategy_id<>p_strategy or previous.targets<>canonical then raise exception 'INVALID_REQUEST';end if;
  return previous.response;
 end if;
 for t in select value from jsonb_array_elements(canonical) loop
  select * into c from galaxy_labs_connections where id=(t->>'connectionId')::uuid;
  if c.strategy_revision<>(t->>'revision')::bigint then raise exception 'STATE_CHANGED';end if;
  if c.desired_state='disconnected' then raise exception 'INVALID_STATE';end if;
  if c.expires_at is not null and c.expires_at<=clock_timestamp() then raise exception 'ACCOUNT_EXPIRED';end if;
  if p_strategy<>'ranges' and not coalesce(c.last_heartbeat_at>clock_timestamp()-interval '30 seconds'
   and c.heartbeat->'strategyControlVersion'='1'::jsonb and galaxy_strategy_heartbeat_valid(c.heartbeat)
   and c.heartbeat->>'login'=c.login and c.heartbeat->>'server'=c.server and c.heartbeat->>'symbol'=c.symbol
   and c.heartbeat->>'mode'=case when c.account_type='real' then '2' else '0' end and c.heartbeat->>'period'='5'
   and c.heartbeat->>'commandVersion'=c.version::text and c.heartbeat->'initialized'='true'::jsonb
   and c.heartbeat->'connected'='true'::jsonb,false) then raise exception 'STRATEGY_UNSUPPORTED';end if;
 end loop;
 for t in select value from jsonb_array_elements(p_targets) loop
  update galaxy_labs_connections set strategy_id=p_strategy,strategy_revision=strategy_revision+1,updated_at=clock_timestamp() where id=(t->>'connectionId')::uuid returning * into c;
  rows:=rows||jsonb_build_array(jsonb_build_object('connectionId',c.id,'strategyId',c.strategy_id,'strategyRevision',c.strategy_revision));
 end loop;
 result:=jsonb_build_object('requestId',p_request_id,'strategyId',p_strategy,'results',rows,'serverNow',clock_timestamp());
 insert into galaxy_strategy_requests(request_id,user_id,strategy_id,targets,response) values(p_request_id,uid,p_strategy,canonical,result);
 return result;
end;$$;

create or replace function public.ingest_galaxy_strategy_samples(p_id uuid,p_version bigint,p_lease_token uuid,p_samples jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare c galaxy_labs_connections;s jsonb;old jsonb;clean jsonb;counted integer:=0;strategy text;
begin
 perform pg_advisory_xact_lock(20261211,3);
 select * into c from galaxy_labs_connections where id=p_id for update;
 if not found or p_version is distinct from c.version or p_lease_token is null or p_lease_token is distinct from c.lease_token or c.lease_until is null or c.lease_until<clock_timestamp()
  or c.desired_state='disconnected' or not exists(select 1 from profiles where id=c.user_id and status='ACTIVE' and not is_guest) then return jsonb_build_object('accepted',false);end if;
 if jsonb_typeof(p_samples) is distinct from 'array' or jsonb_array_length(p_samples)>128 or octet_length(p_samples::text)>131072 then raise exception 'INVALID_REQUEST';end if;
 for s in select value from jsonb_array_elements(p_samples) loop
  if not galaxy_strategy_sample_valid(s) or (s->>'at')::bigint>extract(epoch from clock_timestamp())::bigint+60 or coalesce((s->>'resolvedAt')::bigint,0)>extract(epoch from clock_timestamp())::bigint+60 then raise exception 'INVALID_REQUEST';end if;
  clean:=jsonb_build_object('id',s->'id','groupId',s->'groupId','at',s->'at','resolvedAt',s->'resolvedAt','strategyId',s->'strategyId','policyVersion',s->'policyVersion','features',s->'features','label',s->'label','netReturnR',s->'netReturnR','reason',s->'reason');
  select sample into old from galaxy_strategy_samples where connection_id=p_id and sample_id=s->>'id';
  if found then
   if (old-array['label','resolvedAt','netReturnR','reason'])<>(clean-array['label','resolvedAt','netReturnR','reason'])
    or (old->'label'<>'null'::jsonb and (old->'label' is distinct from clean->'label' or old->'resolvedAt' is distinct from clean->'resolvedAt'))
    or (old->'netReturnR'<>'null'::jsonb and old->'netReturnR' is distinct from clean->'netReturnR') then raise exception 'INVALID_REQUEST';end if;
   update galaxy_strategy_samples set sample=clean where connection_id=p_id and sample_id=s->>'id';
  else
   insert into galaxy_strategy_samples(connection_id,sample_id,strategy_id,group_id,at,sample) values(p_id,s->>'id',s->>'strategyId',s->>'groupId',(s->>'at')::bigint,clean);counted:=counted+1;
  end if;
 end loop;
 if counted>0 then
  for strategy in select distinct value->>'strategyId' from jsonb_array_elements(p_samples) loop
   delete from galaxy_strategy_samples where (connection_id,sample_id) in (
    select connection_id,sample_id from galaxy_strategy_samples where strategy_id=strategy order by at desc,created_at desc,connection_id,sample_id offset 50000
   );
  end loop;
 end if;
 return jsonb_build_object('accepted',true,'inserted',counted);
end;$$;

create or replace function public.get_galaxy_strategy_training(p_strategy text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$declare rows jsonb;model jsonb;begin
 if p_strategy is null or p_strategy not in ('liquidity_sweep','adaptive_runner') then raise exception 'INVALID_REQUEST';end if;
 select artifact into model from galaxy_strategy_models where strategy_id=p_strategy order by version desc limit 1;
 select coalesce(jsonb_agg(sample order by at,group_id),'[]'::jsonb) into rows from (
  select * from (
   select distinct on(group_id) sample,at,group_id from galaxy_strategy_samples where strategy_id=p_strategy
   order by group_id,(sample->'label'<>'null'::jsonb) desc,(sample->'netReturnR'<>'null'::jsonb) desc,created_at,connection_id,sample_id
  ) grouped order by at desc,group_id limit 5000
 ) bounded;
 return jsonb_build_object('samples',rows,'activeModel',model);
end;$$;

create or replace function public.publish_galaxy_strategy_model(p_strategy text,p_model jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare previous galaxy_strategy_models;same galaxy_strategy_models;next_version bigint;
 train_count integer;train_zero integer;train_one integer;validation_count integer;validation_zero integer;validation_one integer;
begin
 if p_strategy is null or p_strategy not in ('liquidity_sweep','adaptive_runner') or not galaxy_strategy_model_valid(p_model) then raise exception 'INVALID_REQUEST';end if;
 if (p_model->>'trainedAt')::bigint>extract(epoch from clock_timestamp())+2 then raise exception 'INVALID_REQUEST';end if;
 perform pg_advisory_xact_lock(20261211,2);
 select * into same from galaxy_strategy_models where strategy_id=p_strategy and sha256=p_model->>'sha256';
 if found then if same.artifact<>p_model then raise exception 'INVALID_REQUEST';end if;return same.artifact;end if;
 select * into previous from galaxy_strategy_models where strategy_id=p_strategy order by version desc limit 1;
 next_version:=coalesce(previous.version,0)+1;
 if (p_model->>'version')::bigint<>next_version or (previous.version is not null and ((p_model->>'validationThrough')::bigint<=previous.validation_through or (p_model->>'trainingThrough')::bigint<previous.validation_through)) then raise exception 'STATE_CHANGED';end if;
 if previous.version is not null and p_model->'metrics'->'activeLogLoss'='null'::jsonb then raise exception 'INVALID_REQUEST';end if;
 -- Check private data provenance independently of the learner's reported metrics.
 -- Select exactly the same group representative as the bounded training fetch.
 with grouped as (
  select distinct on(group_id) sample,at from galaxy_strategy_samples where strategy_id=p_strategy
  order by group_id,(sample->'label'<>'null'::jsonb) desc,(sample->'netReturnR'<>'null'::jsonb) desc,created_at,connection_id,sample_id
 ), eligible as (
  select *,coalesce(at<=(p_model->>'trainingThrough')::bigint and (sample->>'resolvedAt')::bigint between at and (p_model->>'trainingThrough')::bigint,false) as training,
   coalesce(at>(p_model->>'trainingThrough')::bigint and (sample->>'resolvedAt')::bigint between at and (p_model->>'validationThrough')::bigint and sample->'netReturnR'<>'null'::jsonb,false) as validation
  from grouped where sample->'label' in ('0'::jsonb,'1'::jsonb)
 )
 select count(*) filter(where training),count(*) filter(where training and sample->'label'='0'::jsonb),count(*) filter(where training and sample->'label'='1'::jsonb),
  count(*) filter(where validation),count(*) filter(where validation and sample->'label'='0'::jsonb),count(*) filter(where validation and sample->'label'='1'::jsonb)
 into train_count,train_zero,train_one,validation_count,validation_zero,validation_one from eligible;
 if train_count<(p_model->>'trainSamples')::integer or train_zero<30 or train_one<30
  or validation_count<(p_model->>'validationSamples')::integer or validation_zero<10 or validation_one<10
  or (p_model->'metrics'->>'validationCostSamples')::integer>validation_count
  or (p_model->'metrics'->>'selectedCostSamples')::integer>validation_count then raise exception 'INVALID_REQUEST';end if;
 insert into galaxy_strategy_models(strategy_id,version,validation_through,sha256,artifact) values(p_strategy,next_version,(p_model->>'validationThrough')::bigint,p_model->>'sha256',p_model||jsonb_build_object('version',next_version));
 return p_model||jsonb_build_object('version',next_version);
end;$$;

-- Wrap once, so reapplying this migration never creates recursive wrappers.
do $$begin
 if to_regprocedure('public.galaxy_lab_view_before_strategy(public.galaxy_labs_connections)') is null then alter function public.galaxy_lab_view(public.galaxy_labs_connections) rename to galaxy_lab_view_before_strategy;end if;
 if to_regprocedure('public.claim_galaxy_lab_jobs_before_strategy()') is null then alter function public.claim_galaxy_lab_jobs() rename to claim_galaxy_lab_jobs_before_strategy;end if;
 if to_regprocedure('public.report_galaxy_lab_before_strategy(uuid,bigint,uuid,text,text,jsonb,boolean)') is null then alter function public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) rename to report_galaxy_lab_before_strategy;end if;
end;$$;

create or replace function public.galaxy_strategy_heartbeat_valid(p jsonb) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$declare s jsonb:=p->'strategySignal';l jsonb:=p->'strategyLearning';k text;v jsonb;begin
 if not (p ?| array['strategyControlVersion','activeStrategyId','activeStrategyRevision','strategyStatus','strategySignal','strategyLearning']) then return true;end if;
 if not coalesce(p->'strategyControlVersion'='1'::jsonb and p->>'activeStrategyId' in ('ranges','liquidity_sweep','adaptive_runner') and galaxy_strategy_integer(p->'activeStrategyRevision')
  and p->>'strategyStatus' in ('active','pending','waiting_exposure','stale','model_invalid') and jsonb_typeof(l)='object'
  and l->>'state' in ('collecting','validated','paused') and (l->'version'='null'::jsonb or galaxy_strategy_integer(l->'version',1))
  and galaxy_strategy_integer(l->'samples',0,10000000) and galaxy_strategy_integer(l->'validationSamples',0,10000000)
  and (l->>'state'<>'validated' or (galaxy_strategy_integer(l->'version',1) and galaxy_strategy_integer(l->'samples',200,10000000) and galaxy_strategy_integer(l->'validationSamples',100,10000000))),false) then return false;end if;
 if (l-array['state','version','samples','validationSamples'])<>'{}'::jsonb then return false;end if;
 if s='null'::jsonb then return true;end if;
 if not coalesce(jsonb_typeof(s)='object' and galaxy_strategy_text(s->'id',160) and galaxy_strategy_integer(s->'at') and s->>'side' in ('BUY','SELL')
  and galaxy_strategy_text(s->'setup',80) and s->>'state' in ('candidate','executed','blocked') and galaxy_strategy_number(s->'quality',0,100)
  and jsonb_typeof(s->'components')='object' and (s->'reason'='""'::jsonb or galaxy_strategy_text(s->'reason',256))
  and (s->'modelVersion'='null'::jsonb or galaxy_strategy_integer(s->'modelVersion',1))
  and (s->'currency'='null'::jsonb or (jsonb_typeof(s->'currency')='string' and s->>'currency' ~ '^[A-Z][A-Z0-9]{2,7}$')),false) then return false;end if;
 if (s-array['id','at','side','setup','state','quality','components','entry','sl','tp','slDistance','tpDistance','estimatedLoss','currency','reason','modelVersion'])<>'{}'::jsonb then return false;end if;
 if (select count(*) from jsonb_object_keys(s->'components'))>16 then return false;end if;
 for k,v in select * from jsonb_each(s->'components') loop if k !~ '^[A-Za-z][A-Za-z0-9_]{0,39}$' or not galaxy_strategy_number(v,0,100) then return false;end if;end loop;
 foreach k in array array['entry','sl','tp','slDistance','tpDistance','estimatedLoss'] loop if not coalesce(s->k='null'::jsonb or galaxy_strategy_number(s->k,0,1000000000000),false) then return false;end if;end loop;
 return true;
exception when others then return false;end;$$;

create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$declare c galaxy_labs_connections;begin
 if p_heartbeat is not null and not galaxy_strategy_heartbeat_valid(p_heartbeat) then return jsonb_build_object('accepted',false);end if;
 if p_heartbeat ? 'strategyControlVersion' then
  select * into c from galaxy_labs_connections where id=p_id;
  if found and (p_heartbeat->>'activeStrategyRevision')::bigint>c.strategy_revision then return jsonb_build_object('accepted',false);end if;
  if p_heartbeat->'strategyLearning'->>'state'='validated' and not exists(select 1 from galaxy_strategy_models where strategy_id=p_heartbeat->>'activeStrategyId' and version=(p_heartbeat->'strategyLearning'->>'version')::bigint) then return jsonb_build_object('accepted',false);end if;
 end if;
 return report_galaxy_lab_before_strategy(p_id,p_version,p_lease_token,p_status,p_message_code,p_heartbeat,p_credentials_removed);
end;$$;

create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare h jsonb:=p_row.heartbeat;supported boolean;fresh boolean;matched boolean;status text;learning jsonb;
begin
 supported:=coalesce(h->'strategyControlVersion'='1'::jsonb and galaxy_strategy_heartbeat_valid(h),false);
 fresh:=coalesce(p_row.status in ('active','paused') and p_row.last_heartbeat_at>clock_timestamp()-interval '15 seconds'
  and h->>'login'=p_row.login and h->>'server'=p_row.server and h->>'symbol'=p_row.symbol and h->>'commandVersion'=p_row.version::text
  and h->>'mode'=case when p_row.account_type='real' then '2' else '0' end and h->>'period'='5'
  and h->'initialized'='true'::jsonb and h->'connected'='true'::jsonb,false);
 matched:=coalesce(h->>'activeStrategyId'=p_row.strategy_id and h->>'activeStrategyRevision'=p_row.strategy_revision::text,false);
 status:=case when not supported then 'unsupported' when not fresh then 'stale' when h->>'strategyStatus' in ('waiting_exposure','stale','model_invalid') then h->>'strategyStatus' when not matched then 'pending' else h->>'strategyStatus' end;
 learning:=case when supported and fresh and matched then h->'strategyLearning' else jsonb_build_object('state','collecting','version',null,'samples',0,'validationSamples',0) end;
 return galaxy_lab_view_before_strategy(p_row)||jsonb_build_object('strategyId',p_row.strategy_id,'strategyRevision',p_row.strategy_revision,
  'activeStrategyId',case when supported then h->'activeStrategyId' else 'null'::jsonb end,'activeStrategyRevision',case when supported then h->'activeStrategyRevision' else 'null'::jsonb end,
  'strategySupported',supported,'strategyStatus',status,'strategySignal',case when supported and fresh and matched then h->'strategySignal' else 'null'::jsonb end,'strategyLearning',learning);
end;$$;

create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$declare result jsonb;rows jsonb;begin
 result:=claim_galaxy_lab_jobs_before_strategy();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('strategyId',c.strategy_id,'strategyRevision',c.strategy_revision,'strategyModel',(select artifact from galaxy_strategy_models where strategy_id=c.strategy_id order by version desc limit 1)) order by c.slot),'[]'::jsonb)
 into rows from jsonb_array_elements(result->'jobs') j join galaxy_labs_connections c on c.id::text=j.value->>'id';
 return result||jsonb_build_object('jobs',rows);
end;$$;

-- Helpers, wrapper originals, samples and models are never exposed through member/anonymous RPCs.
revoke all on function public.galaxy_strategy_number(jsonb,numeric,numeric),public.galaxy_strategy_integer(jsonb,numeric,numeric),public.galaxy_strategy_text(jsonb,integer),public.galaxy_strategy_vector(jsonb,numeric,numeric),public.galaxy_strategy_sample_valid(jsonb),public.galaxy_strategy_model_valid(jsonb),public.galaxy_strategy_heartbeat_valid(jsonb),public.galaxy_lab_view_before_strategy(public.galaxy_labs_connections),public.claim_galaxy_lab_jobs_before_strategy(),public.report_galaxy_lab_before_strategy(uuid,bigint,uuid,text,text,jsonb,boolean),public.galaxy_lab_view(public.galaxy_labs_connections),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean),public.set_galaxy_lab_strategies(uuid,text,jsonb),public.ingest_galaxy_strategy_samples(uuid,bigint,uuid,jsonb),public.get_galaxy_strategy_training(text),public.publish_galaxy_strategy_model(text,jsonb) from public,anon,authenticated;
grant execute on function public.set_galaxy_lab_strategies(uuid,text,jsonb) to authenticated;
grant execute on function public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean),public.ingest_galaxy_strategy_samples(uuid,bigint,uuid,jsonb),public.get_galaxy_strategy_training(text),public.publish_galaxy_strategy_model(text,jsonb) to service_role;
notify pgrst,'reload schema';
