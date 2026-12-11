import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { beforeAll,beforeEach,afterAll,expect,it } from 'vitest';
const member='00000000-0000-4000-8000-000000000001',other='00000000-0000-4000-8000-000000000002',admin='00000000-0000-4000-8000-000000000003',requestId='10000000-0000-4000-8000-000000000001';
let db;
const q=(sql,args=[])=>db.query(sql,args);
const value=async(sql,args=[])=>(await q(sql,args)).rows[0].result;
const who=id=>q("select set_config('test.user',$1,false)",[id]);
const poll=()=>value('select claim_galaxy_lab_jobs() result');
const enroll=async(login,user=member)=>{const row=await value("select reserve_galaxy_lab($1,$2,$3,'demo','ftmo','FTMO-Server3','XAUUSD','funded') result",[user,login,'A'.repeat(512)]);const job=(await poll()).jobs.find(j=>j.id===row.id);await report(job,{...proof(job),strategyControlVersion:1,activeStrategyId:'ranges',activeStrategyRevision:0,strategyStatus:'active',strategySignal:null,strategyLearning:{state:'collecting',version:null,samples:0,validationSamples:0}});return row;};
const set=(rows,strategy='liquidity_sweep',request=requestId)=>value('select set_galaxy_lab_strategies($1,$2,$3) result',[request,strategy,rows.map(row=>({connectionId:row.id,revision:row.revision??0}))]);
const proof=job=>({login:job.login,server:job.server,mode:0,symbol:'XAUUSD',period:5,commandVersion:job.version,positions:0,orders:0,initialized:true,connected:true,terminalTradeAllowed:true,mqlTradeAllowed:true,accountTradeAllowed:true,accountExpertAllowed:true,entryEnabled:true});
const report=(job,h=proof(job))=>value("select report_galaxy_lab($1,$2,$3,'active','ACTIVE',$4,false) result",[job.id,job.version,job.leaseToken,h]);
const sample=(id='candidate-1',at=1780000200)=>({id,groupId:'liquidity_sweep:wick:BUY:'+at,at,resolvedAt:null,strategyId:'liquidity_sweep',policyVersion:1,features:[.8,.2,.3,.4,.01,2,0,1],label:null,netReturnR:null,reason:'unresolved'});
const ingest=(job,samples=[sample()])=>value('select ingest_galaxy_strategy_samples($1,$2,$3,$4) result',[job.id,job.version,job.leaseToken,samples]);
const training=()=>value("select get_galaxy_strategy_training('liquidity_sweep') result");
const model=(version=1,boundary=1780001000)=>({version,policyVersion:1,featureVersion:1,weights:Array(8).fill(.1),mean:Array(8).fill(0),scale:Array(8).fill(1),bias:0,trainSamples:200,validationSamples:100,trainingThrough:boundary-300,validationThrough:boundary,trainedAt:boundary+10,metrics:{logLoss:.5,baselineLogLoss:.7,activeLogLoss:version===1?null:.6,meanNetR:.2,baselineMeanNetR:.1,maxDrawdownR:2,baselineMaxDrawdownR:3,validationCostSamples:100,selectedCostSamples:30},sha256:String(version).repeat(64)});
const publishRaw=data=>value("select publish_galaxy_strategy_model('liquidity_sweep',$1) result",[data]);
const seedModelData=async data=>q(`insert into galaxy_strategy_samples(connection_id,sample_id,strategy_id,group_id,at,sample)
 select $1,'model-'||$2::text||'-'||n,'liquidity_sweep','model-window-'||$2::text||'-'||n,
  case when n<=200 then $2::bigint-1200+n else $2::bigint-500+n end,
  $3::jsonb||jsonb_build_object('id','model-'||$2::text||'-'||n,'groupId','model-window-'||$2::text||'-'||n,
   'at',case when n<=200 then $2::bigint-1200+n else $2::bigint-500+n end,
   'resolvedAt',case when n<=200 then $2::bigint-900+n else $2::bigint-300+n end,'label',n%2,'netReturnR',case when n%2=1 then .7 else -.2 end)
 from generate_series(1,300) n on conflict do nothing`,[member,data.validationThrough,sample()]);
const publish=async data=>{await seedModelData(data);return publishRaw(data);};
const view=async()=> (await value('select get_galaxy_labs() result')).connections;
const migration=()=>readFileSync(new URL('../supabase/migrations/20261211010000_galaxy_strategy_modes.sql',import.meta.url),'utf8');
beforeAll(async()=>{
 db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
 create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.user',true),'')::uuid$$;
 create table auth.users(id uuid primary key,email text);
 create table profiles(id uuid primary key,status text,is_guest boolean default false,name text default 'Fixture Member',username text default 'member');
 insert into profiles(id,status) values('${member}','ACTIVE'),('${other}','ACTIVE'),('${admin}','ACTIVE');
 insert into auth.users(id,email) values('${member}','member@example.test'),('${other}','other@example.test'),('${admin}','Elkin56TY@GMAIL.COM');
 create function require_registered_member() returns uuid language plpgsql security definer as $$begin if not exists(select 1 from profiles where id=auth.uid() and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED';end if;return auth.uid();end;$$;
 create table notifications(id uuid primary key default gen_random_uuid(),user_id uuid not null references profiles(id),actor_id uuid,type text,title text,body text,resource_type text,resource_id uuid);
 create table push_subscriptions(id uuid primary key default gen_random_uuid(),user_id uuid references profiles(id));
 create table push_delivery_jobs(id uuid primary key default gen_random_uuid(),notification_id uuid references notifications(id) on delete cascade,subscription_id uuid references push_subscriptions(id),unique(notification_id,subscription_id));
 create function dispatch_pending_push() returns void language sql as $$select$$;
 create function queue_notification_push() returns trigger language plpgsql as $$begin return new;end;$$;
 create trigger notification_web_push after insert on notifications for each row execute function queue_notification_push();`);
 for(const name of ['20261203010000_galaxy_labs.sql','20261203020000_galaxy_labs_admin_real.sql','20261203030000_galaxy_labs_analytics.sql','20261203040000_galaxy_labs_member_analytics.sql','20261204010000_galaxy_labs_capacity.sql','20261204020000_galaxy_labs_slot_status.sql','20261204030000_galaxy_labs_credentials.sql','20261204040000_galaxy_labs_lot_size.sql','20261204050000_galaxy_labs_real_risk.sql','20261206020000_macro_news.sql','20261206050000_trade_management.sql','20261207010000_manual_trade_controls.sql','20261210010000_galaxy_labs_account_analytics.sql','20261210020000_galaxy_labs_global_pause.sql','20261210030000_galaxy_labs_multibroker_accounts.sql','20261210040000_galaxy_trade_fleet.sql'])await db.exec(readFileSync(new URL('../supabase/migrations/'+name,import.meta.url),'utf8'));
 await db.exec("insert into galaxy_labs_protected_accounts(login) values('700001');update galaxy_labs_runtime set capacity=12;");
 await who(member);await poll();const existing=await enroll('101000');await q('update galaxy_labs_connections set desired_state=$2,lot_size=.02 where id=$1',[existing.id,'paused']);
 await db.exec(migration());await db.exec(migration());
 const protectedError=readFileSync(new URL('../supabase/migrations/20261211020000_galaxy_labs_protected_account_error.sql',import.meta.url),'utf8');await db.exec(protectedError);await db.exec(protectedError);
 expect((await q('select strategy_id,strategy_revision,desired_state,lot_size from galaxy_labs_connections')).rows[0]).toEqual({strategy_id:'ranges',strategy_revision:0,desired_state:'paused',lot_size:'0.02000000'});
},30000);
beforeEach(async()=>{
 await db.exec(`reset role;truncate galaxy_strategy_requests,galaxy_strategy_samples,galaxy_strategy_models;truncate galaxy_trade_close_requests,galaxy_trade_batches cascade;delete from macro_news_runtime;update galaxy_labs_global_control set paused=false,revision=0;truncate galaxy_labs_connections,galaxy_labs_attempts;truncate galaxy_labs_analytics_accounts cascade;update profiles set status='ACTIVE',is_guest=false;`);
 await who(member);await poll();
});
afterAll(async()=>db?.close());

it('CAS preflights every target, retries identical groups and preserves pause/lot/version',async()=>{
 const a=await enroll('101001'),b=await enroll('101002');await q("update galaxy_labs_connections set desired_state='paused',lot_size=.03 where id=$1",[a.id]);
 await expect(set([a,{...b,revision:1}])).rejects.toThrow('STATE_CHANGED');expect((await view()).map(row=>row.strategyId)).toEqual(['ranges','ranges']);
 const first=await set([a,b]);expect(first.results).toEqual([{connectionId:a.id,strategyId:'liquidity_sweep',strategyRevision:1},{connectionId:b.id,strategyId:'liquidity_sweep',strategyRevision:1}]);
 expect(await set([b,a])).toEqual(first);await expect(set([a,b],'adaptive_runner')).rejects.toThrow('INVALID_REQUEST');
 expect((await q('select desired_state,lot_size,version,strategy_revision from galaxy_labs_connections where id=$1',[a.id])).rows[0]).toEqual({desired_state:'paused',lot_size:'0.03000000',version:1,strategy_revision:1});
});
it('denies mixed ownership before writes and allows Elkin to select across accounts',async()=>{
 const a=await enroll('101001'),b=await enroll('101002',other);await expect(set([a,b])).rejects.toThrow('ACCESS_DENIED');expect((await view())[0].strategyRevision).toBe(0);
 await who(other);await expect(set([a])).rejects.toThrow('ACCESS_DENIED');await who(admin);expect((await set([a,b])).results).toHaveLength(2);
 await who(member);await expect(set([a,b])).rejects.toThrow('ACCESS_DENIED');
 await db.exec('set role authenticated');await expect(q('select * from galaxy_strategy_requests')).rejects.toThrow('permission denied');
});
it('supports all three member accounts and a larger explicit Elkin group',async()=>{
 const own=[await enroll('101001'),await enroll('101002'),await enroll('101003')],foreign=[await enroll('102001',other),await enroll('102002',other)];
 expect((await set(own)).results).toHaveLength(3);
 await expect(set([...own,...foreign],'adaptive_runner',other)).rejects.toThrow('INVALID_REQUEST');
 await who(admin);const result=await set([...own.map(row=>({...row,revision:1})),...foreign],'adaptive_runner',other);
 expect(result.results).toHaveLength(5);expect(result.results.map(row=>row.strategyRevision)).toEqual([2,2,2,1,1]);
});
it('distinguishes protected VPS accounts from malformed numbers without creating a duplicate connection',async()=>{
 await expect(enroll('700001')).rejects.toThrow('OWNER_ACCOUNT_PROTECTED');
 await expect(enroll('0')).rejects.toThrow('INVALID_LOGIN');
 expect(await value('select count(*)::int result from galaxy_labs_connections')).toBe(0);
 expect((await enroll('101001')).id).toBeTruthy();
});
it('does not confirm an old EA or stale/mismatched desired revision and attaches only private requested models to jobs',async()=>{
 const a=await enroll('101001');let job=(await poll()).jobs[0];expect(job).toMatchObject({strategyId:'ranges',strategyRevision:0,strategyModel:null});
 await set([a]);expect(await report(job)).toEqual({accepted:true});let row=(await view())[0];expect(row).toMatchObject({strategyId:'liquidity_sweep',activeStrategyId:null,strategySupported:false,strategyStatus:'unsupported',strategyLearning:{state:'collecting',version:null}});
 job=(await poll()).jobs[0];const native={...proof(job),strategyControlVersion:1,activeStrategyId:'ranges',activeStrategyRevision:0,strategyStatus:'active',strategySignal:null,strategyLearning:{state:'collecting',version:null,samples:0,validationSamples:0}};
 expect(await report(job,native)).toEqual({accepted:true});expect((await view())[0]).toMatchObject({activeStrategyId:'ranges',strategyStatus:'pending'});
 job=(await poll()).jobs[0];native.activeStrategyId='liquidity_sweep';native.activeStrategyRevision=1;expect(await report(job,native)).toEqual({accepted:true});expect((await view())[0].strategyStatus).toBe('active');
 await q("update galaxy_labs_connections set last_heartbeat_at=clock_timestamp()-interval '1 minute'");expect((await view())[0]).toMatchObject({strategyStatus:'stale',strategySignal:null});
 await publish(model());job=(await poll()).jobs[0];expect(job.strategyModel.version).toBe(1);expect(JSON.stringify(await view())).not.toContain('weights');
});
it('binds sample writes to a current lease, keeps immutable features and deduplicates training groups across accounts',async()=>{
 const a=await enroll('101001'),b=await enroll('101002');const jobs=(await poll()).jobs;const first=jobs.find(j=>j.id===a.id),second=jobs.find(j=>j.id===b.id);
 expect(await ingest({...first,leaseToken:second.leaseToken})).toMatchObject({accepted:false});expect((await training()).samples).toEqual([]);
 expect(await ingest(first)).toMatchObject({accepted:true});await ingest(first);await ingest(second,[{...sample('other-candidate'),label:1,netReturnR:.7,resolvedAt:1780000500}]);
 const rows=(await training()).samples;expect(rows).toHaveLength(1);expect(rows[0]).toMatchObject({label:1,netReturnR:.7,resolvedAt:1780000500});expect(JSON.stringify(rows)).not.toContain(a.id);
 await expect(ingest(first,[{...sample(),features:Array(8).fill(0)}])).rejects.toThrow('INVALID_REQUEST');
 await ingest(first,[{...sample(),label:0,resolvedAt:1780000500}]);expect(await value('select count(*)::int result from galaxy_strategy_samples')).toBe(2);
 await q("update galaxy_labs_connections set lease_until=clock_timestamp()-interval '1 second' where id=$1",[first.id]);expect(await ingest(first)).toMatchObject({accepted:false});
});
it('rejects malformed samples atomically and never fills unknown costs with zero',async()=>{
 await enroll('101001');const job=(await poll()).jobs[0];
 for(const bad of [{...sample(),features:[1,2]},{...sample(),features:Array(8).fill('NaN')},{...sample(),netReturnR:1e20},{...sample(),label:1},{...sample(),label:1,resolvedAt:1780000000}]){
  await expect(ingest(job,[sample('good'),bad])).rejects.toThrow('INVALID_REQUEST');expect((await training()).samples).toHaveLength(0);
 }
 await expect(ingest(job,Array(129).fill(sample()))).rejects.toThrow('INVALID_REQUEST');
 await ingest(job);expect((await training()).samples[0]).toMatchObject({label:null,netReturnR:null});
});
it('publishes numeric models idempotently and refuses consumed validation, malformed coefficients and member access',async()=>{
 const first=await publish(model());expect(first).toMatchObject({version:1});expect(await publish(model())).toEqual(first);
 await expect(publish({...model(),bias:1})).rejects.toThrow('INVALID_REQUEST');
 await expect(publish(model(2))).rejects.toThrow('STATE_CHANGED');await expect(publish(model(3,1780002000))).rejects.toThrow('STATE_CHANGED');
 await expect(publish({...model(2,1780002000),trainingThrough:1780000900})).rejects.toThrow('STATE_CHANGED');
 for(const bad of [{scale:Array(8).fill(0)},{scale:Array(8).fill(1e-8)},{bias:21},{weights:Array(8).fill(21)},{weights:Array(8).fill('Infinity')},{trainSamples:199},{metrics:{...model().metrics,validationCostSamples:99}},{metrics:{...model().metrics,meanNetR:-1}}])await expect(publish({...model(2,1780002000),...bad})).rejects.toThrow('INVALID_REQUEST');
 expect((await publish(model(2,1780002000))).version).toBe(2);expect((await training()).activeModel.version).toBe(2);
 await db.exec('set role authenticated');for(const sql of ["select get_galaxy_strategy_training('liquidity_sweep')",'select * from galaxy_strategy_models',"select publish_galaxy_strategy_model('liquidity_sweep','{}')", "select ingest_galaxy_strategy_samples(null,1,null,'[]')"])await expect(q(sql)).rejects.toThrow('permission denied');
 await db.exec('reset role;set role anon');await expect(q('select set_galaxy_lab_strategies(null,null,null)')).rejects.toThrow('permission denied');
});
it('rejects fabricated learning and private signal fields before exposing a report',async()=>{
 await enroll('101001');const job=(await poll()).jobs[0];const native={...proof(job),strategyControlVersion:1,activeStrategyId:'ranges',activeStrategyRevision:0,strategyStatus:'active',strategySignal:null,strategyLearning:{state:'collecting',version:null,samples:0,validationSamples:0}};
 expect(await report(job,{...native,strategyLearning:{state:'validated',version:1,samples:200,validationSamples:100}})).toEqual({accepted:false});
 const signal={id:'signal',at:Math.floor(Date.now()/1000),side:'BUY',setup:'sweep',state:'candidate',quality:80,components:{wick:30},entry:2500,sl:2490,tp:2510,slDistance:10,tpDistance:10,estimatedLoss:null,currency:null,reason:'technical',modelVersion:null,password:'do-not-expose'};
 expect(await report(job,{...native,strategySignal:signal})).toEqual({accepted:false});
 expect((await view())[0].strategySignal).toBeNull();
});
it('uses RLS to hide all learning rows even if an authenticated table grant is accidentally added',async()=>{
 await publish(model());await db.exec('grant select,insert on galaxy_strategy_models to authenticated;set role authenticated');
 expect((await q('select * from galaxy_strategy_models')).rows).toEqual([]);
 await expect(q("insert into galaxy_strategy_models values('liquidity_sweep',2,1780002000,'b','{}',clock_timestamp())")).rejects.toThrow('row-level security');
 await db.exec('reset role;revoke select,insert on galaxy_strategy_models from authenticated');
});
it('rejects unsupported, stale or mismatched terminals before any group write, while ranges remains available',async()=>{
 const a=await enroll('101001'),b=await enroll('101002');const original=(await q('select heartbeat from galaxy_labs_connections where id=$1',[b.id])).rows[0].heartbeat;
 for(const heartbeat of [{}, {...original,strategyControlVersion:2},{...original,login:'999999'}]){
  await q('update galaxy_labs_connections set heartbeat=$2 where id=$1',[b.id,heartbeat]);await expect(set([a,b])).rejects.toThrow('STRATEGY_UNSUPPORTED');expect((await view()).every(row=>row.strategyRevision===0)).toBe(true);
 }
 await q("update galaxy_labs_connections set heartbeat=$2,last_heartbeat_at=clock_timestamp()-interval '31 seconds' where id=$1",[b.id,original]);await expect(set([a,b])).rejects.toThrow('STRATEGY_UNSUPPORTED');
 expect((await set([a,b],'ranges')).results.every(row=>row.strategyRevision===1)).toBe(true);
});
it('keeps verified costs when the independently observed classification label remains unknown',async()=>{
 const a=await enroll('101001'),job=(await poll()).jobs.find(j=>j.id===a.id);await ingest(job,[{...sample(),reason:'',netReturnR:-.2}]);
 expect((await training()).samples[0]).toMatchObject({label:null,netReturnR:-.2,reason:''});
});
it('bounds retained private observations and the chronological deduplicated training response',async()=>{
 const a=await enroll('101001'),job=(await poll()).jobs.find(j=>j.id===a.id);
 await q(`insert into galaxy_strategy_samples(connection_id,sample_id,strategy_id,group_id,at,sample)
  select $1,'old-'||n,'liquidity_sweep','window-'||n,1780000200-50001+n,
   $2::jsonb||jsonb_build_object('id','old-'||n,'groupId','window-'||n,'at',1780000200-50001+n)
  from generate_series(1,50000) n`,[a.id,sample()]);
 await ingest(job,[sample('newest')]);expect(await value("select count(*)::int result from galaxy_strategy_samples where strategy_id='liquidity_sweep'")).toBe(50000);
 expect(await value("select count(*)::int result from galaxy_strategy_samples where sample_id='old-1'")).toBe(0);
 const rows=(await training()).samples;expect(rows).toHaveLength(5000);expect(rows.at(-1).id).toBe('newest');expect(rows[0].at).toBeLessThan(rows.at(-1).at);
},20000);
it('requires independently stored resolved groups, class coverage and cost provenance before accepting a model',async()=>{
 const candidate=model();await expect(publishRaw(candidate)).rejects.toThrow('INVALID_REQUEST');
 await seedModelData(candidate);
 await q("update galaxy_strategy_samples set sample=jsonb_set(sample,'{netReturnR}','null') where sample->>'label'='0' and at>1780000700");
 await expect(publishRaw(candidate)).rejects.toThrow('INVALID_REQUEST');
 await q("update galaxy_strategy_samples set sample=jsonb_set(sample,'{netReturnR}','-0.2') where sample->>'label'='0'");
 await q("update galaxy_strategy_samples set sample=jsonb_set(sample,'{resolvedAt}','1780000701') where at<=1780000700");
 await expect(publishRaw(candidate)).rejects.toThrow('INVALID_REQUEST');
 await q("update galaxy_strategy_samples set sample=jsonb_set(sample,'{resolvedAt}','1780000700') where at<=1780000700");
 await q("update galaxy_strategy_samples set sample=jsonb_set(sample,'{label}','1') where at<=1780000700");
 await expect(publishRaw(candidate)).rejects.toThrow('INVALID_REQUEST');
 await q("update galaxy_strategy_samples set sample=jsonb_set(sample,'{label}',to_jsonb((substring(sample_id from '[0-9]+$')::int)%2))");
 await expect(publishRaw({...candidate,trainedAt:Math.floor(Date.now()/1000)+10})).rejects.toThrow('INVALID_REQUEST');
 expect((await publishRaw(candidate)).version).toBe(1);
});
