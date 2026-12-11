import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { beforeAll,beforeEach,afterAll,expect,it } from 'vitest';

const member='00000000-0000-4000-8000-000000000001',other='00000000-0000-4000-8000-000000000002',admin='00000000-0000-4000-8000-000000000003';
let db;
const q=(sql,args=[])=>db.query(sql,args);
const value=async(sql,args=[])=>(await q(sql,args)).rows[0].result;
const who=id=>q("select set_config('test.user',$1,false)",[id]);
const reserve=(user=member,login='100001')=>value("select reserve_galaxy_lab($1,$2,$3,'demo') result",[user,login,'A'.repeat(512)]);
const poll=()=>value('select claim_galaxy_lab_jobs() result');
const proof=job=>({login:job.login,server:job.server,mode:0,symbol:'XAUUSD',period:5,commandVersion:job.version,positions:0,orders:0,
 initialized:true,connected:true,terminalTradeAllowed:true,mqlTradeAllowed:true,accountTradeAllowed:true,accountExpertAllowed:true,entryEnabled:job.desiredState==='active'});
const report=(job,status='active')=>value('select report_galaxy_lab($1,$2,$3,$4,$5,$6,$7) result',[job.id,job.version,job.leaseToken,status,status==='disconnected'?'REMOVAL_PENDING':status.toUpperCase(),proof(job),status==='disconnected']);
const basic=()=>({netProfit:65,grossProfit:100,grossLoss:20,commission:-10,swap:-3,fees:-2,closedTrades:2,winningTrades:1,losingTrades:1,breakevenTrades:0});
const metrics=job=>{const epoch=Math.floor(Date.now()/1000);return {schemaVersion:1,asOf:epoch,since:Math.floor(Date.parse(job.createdAt)/1000),currency:'USD',currencyDigits:2,
 dayBasis:'broker',serverUtcOffsetSeconds:0,balance:1065,equity:1070,floatingBot:5,excludedMixedPositions:0,...basic(),daily:[{date:new Date(epoch*1000).toISOString().slice(0,10),...basic()}]};};
const ingest=(job,data=metrics(job),heartbeat=proof(job))=>value('select ingest_galaxy_lab_analytics($1,$2,$3,$4,$5) result',[job.id,job.version,job.leaseToken,heartbeat,data]);
const analytics=(days=30)=>value('select get_galaxy_labs_analytics($1) result',[days]);

beforeAll(async()=>{
 db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
 create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.user',true),'')::uuid$$;
 create table auth.users(id uuid primary key,email text);
 create table profiles(id uuid primary key,status text,is_guest boolean default false,name text default 'Fixture Member',username text default 'member');
 insert into profiles(id,status) values('${member}','ACTIVE'),('${other}','ACTIVE'),('${admin}','ACTIVE');
 insert into auth.users(id,email) values('${member}','member@example.test'),('${other}','other@example.test'),('${admin}','Elkin56TY@GMAIL.COM');
 create function require_registered_member() returns uuid language plpgsql security definer as $$begin
 if not exists(select 1 from profiles where id=auth.uid() and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED';end if;return auth.uid();end;$$;
 create table notifications(id uuid primary key default gen_random_uuid(),user_id uuid not null references profiles(id),actor_id uuid,type text,title text,body text,resource_type text,resource_id uuid);
 create table push_subscriptions(id uuid primary key default gen_random_uuid(),user_id uuid references profiles(id));
 create table push_delivery_jobs(id uuid primary key default gen_random_uuid(),notification_id uuid references notifications(id) on delete cascade,subscription_id uuid references push_subscriptions(id),unique(notification_id,subscription_id));
 insert into push_subscriptions(user_id) values('${admin}');
 create function dispatch_pending_push() returns void language sql as $$select$$;
 create function queue_notification_push() returns trigger language plpgsql as $$begin return new;end;$$;
 create trigger notification_web_push after insert on notifications for each row execute function queue_notification_push();`);
 for(const name of ['20261203010000_galaxy_labs.sql','20261203020000_galaxy_labs_admin_real.sql','20261203030000_galaxy_labs_analytics.sql','20261203040000_galaxy_labs_member_analytics.sql','20261204010000_galaxy_labs_capacity.sql','20261204020000_galaxy_labs_slot_status.sql','20261204030000_galaxy_labs_credentials.sql','20261204040000_galaxy_labs_lot_size.sql','20261204050000_galaxy_labs_real_risk.sql','20261206020000_macro_news.sql','20261206050000_trade_management.sql','20261207010000_manual_trade_controls.sql','20261210010000_galaxy_labs_account_analytics.sql','20261210020000_galaxy_labs_global_pause.sql','20261210030000_galaxy_labs_multibroker_accounts.sql','20261210040000_galaxy_trade_fleet.sql']){
  const migration=readFileSync(new URL('../supabase/migrations/'+name,import.meta.url),'utf8');await db.exec(migration);await db.exec(migration);
 }
 await db.exec("insert into galaxy_labs_protected_accounts(login) values('700001'),('700002')");
},30000);
beforeEach(async()=>{
 await db.exec(`reset role;truncate galaxy_trade_close_requests,galaxy_trade_batches cascade;delete from macro_news_runtime;update galaxy_labs_global_control set paused=false,revision=0;truncate galaxy_labs_connections,galaxy_labs_attempts;truncate galaxy_labs_analytics_accounts cascade;truncate notifications cascade;
 update profiles set status='ACTIVE',is_guest=false;update auth.users set email='Elkin56TY@GMAIL.COM' where id='${admin}';`);
 await who(member);await poll();
});
afterAll(async()=>db?.close());


const enroll=(login,server='FTMO-Server3',broker='ftmo',user=member,symbol='XAUUSD')=>value('select reserve_galaxy_lab($1,$2,$3,$4,$5,$6,$7,$8) result',[user,login,'A'.repeat(512),'demo',broker,server,symbol,'funded']);

const key='a'.repeat(64),batchId='10000000-0000-4000-8000-000000000001';
const position=(id='4001',side='BUY')=>({ticket:id,positionId:id,side,volume:.01,entry:2500,sl:2490,tp:2515,net:-5,breakEvenArmed:false});
async function native(row,positions=[]){
 await q('update galaxy_labs_connections set status=$2,heartbeat=$3 where id=$1',[row.id,'active',{lotControlVersion:1,volumeMin:.01,volumeMax:10,volumeStep:.01}]);
 const payload={identityKey:key,tradeControl:{version:3,ready:true,holdBreakEven:false,preferenceRevision:0,autoPaused:false,accountEnabled:true,manualExposure:false,uncertain:false,exposure:positions.length>0,automationState:'AUTO',canBuy:true,canSell:true,requestedLot:.01,stopDistanceUSD:10,lastVolume:0,lastTicket:'0',positions,position:null,lastRequest:'',lastResult:''}};
 await q("insert into macro_news_runtime values($1,$2,clock_timestamp(),$3) on conflict(target) do update set connection_id=excluded.connection_id,as_of=excluded.as_of,payload=excluded.payload",['slot-'+row.slot,row.id,payload]);
 await q('update galaxy_trade_control_runtime set worker_seen_at=clock_timestamp()');return payload;
}
const target=row=>({connectionId:row.id,identityKey:key,lotSize:.01});
const batch=(action,rows,id=batchId,settings={})=>value('select request_galaxy_trade_batch($1,$2,$3,$4) result',[id,action,rows.map(target),settings]);
it('authorizes own three accounts, keeps root retries idempotent, and blocks cross-user selections',async()=>{
 const a=await enroll('101001'),b=await enroll('101002');await native(a);await native(b);
 expect((await batch('BUY',[a,b])).pending).toBe(2);await batch('BUY',[a,b]);expect(await value('select count(*)::int result from galaxy_trade_close_requests')).toBe(2);
 await expect(batch('SELL',[a,b])).rejects.toThrow('INVALID_REQUEST');await who(other);await expect(batch('BUY',[a],other)).rejects.toThrow('ACCESS_DENIED');
});
it('preflights all entries before publishing and supports explicit per-account lots',async()=>{
 const a=await enroll('101001'),b=await enroll('101002');await native(a);await native(b,[position()]);
 await expect(batch('BUY',[a,b])).rejects.toThrow('EXPOSURE_EXISTS');expect(await value('select count(*)::int result from galaxy_trade_close_requests')).toBe(0);
 await native(b);await batch('SELL',[a,b],batchId,{slDistance:10,tpDistance:15,trailingDistance:0});const jobs=await value('select get_galaxy_trade_control_jobs() result');expect(jobs).toHaveLength(2);expect(jobs[0].command).toMatchObject({action:'SELL',slDistance:10,tpDistance:15,trailingDistance:0});
});
it('closes losing positions by selected side while flat/offline accounts receive separate receipts',async()=>{
 await value('select set_galaxy_labs_capacity(9) result');const a=await enroll('101001'),b=await enroll('101002'),c=await enroll('101003');await native(a,[position(),position('4002','SELL')]);await native(b);await native(c);await q("update macro_news_runtime set as_of=clock_timestamp()-interval '1 minute' where connection_id=$1",[c.id]);
 const result=await batch('CLOSE',[a,b,c],batchId,{sideFilter:'BUY'});expect(result.pending).toBe(1);expect(result.results.map(row=>row.status).sort()).toEqual(['NO_POSITION','PENDING','WORKER_OFFLINE']);expect(result.results.find(row=>row.status==='PENDING').ticket).toBe('4001');
});
it('allows Elkin to manage another member and preserves the global automatic pause',async()=>{
 const a=await enroll('101001');await native(a,[position()]);await who(admin);await q('update galaxy_labs_global_control set paused=true');expect((await batch('BE_ONE',[a])).pending).toBe(1);expect((await value('select get_galaxy_trade_control_jobs() result'))[0]).toMatchObject({autoPaused:true,command:{action:'BE_ONE'}});
});
it('limits entry expiry to the account deadline and refuses obsolete native controls',async()=>{
 const a=await enroll('101001');await native(a);await q("update galaxy_labs_connections set expires_at=clock_timestamp()+interval '3 seconds' where id=$1",[a.id]);await batch('BUY',[a]);expect(await value("select bool_and(expires_at<=clock_timestamp()+interval '3 seconds') result from galaxy_trade_close_requests")).toBe(true);
 await q('delete from galaxy_trade_close_requests');await q('delete from galaxy_trade_batches');await q("update macro_news_runtime set payload=jsonb_set(payload,'{tradeControl,version}','2')");await expect(batch('BUY',[a])).rejects.toThrow('UNSUPPORTED');
});
it('retains a matched native receipt without resending and persists independent lot configuration',async()=>{
 const a=await enroll('101001');const payload=await native(a,[position()]);const result=await batch('MODIFY',[a],batchId,{slDistance:8,tpDistance:20,trailingDistance:3});payload.tradeControl.lastRequest=result.results[0].requestId;payload.tradeControl.lastResult='MODIFIED';await q('update macro_news_runtime set payload=$1',[payload]);await value('select get_galaxy_trade_control_jobs() result');expect((await value('select get_galaxy_trade_batch($1) result',[batchId])).results[0].status).toBe('MODIFIED');
 await batch('CONFIGURE_LOTS',[a],other);expect((await q('select lot_size from galaxy_labs_connections where id=$1',[a.id])).rows[0].lot_size).toBe('0.01000000');
});
