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
 for(const name of ['20261203010000_galaxy_labs.sql','20261203020000_galaxy_labs_admin_real.sql','20261203030000_galaxy_labs_analytics.sql','20261203040000_galaxy_labs_member_analytics.sql','20261204010000_galaxy_labs_capacity.sql','20261204020000_galaxy_labs_slot_status.sql','20261204030000_galaxy_labs_credentials.sql','20261204040000_galaxy_labs_lot_size.sql','20261204050000_galaxy_labs_real_risk.sql','20261206020000_macro_news.sql','20261206050000_trade_management.sql','20261207010000_manual_trade_controls.sql','20261210010000_galaxy_labs_account_analytics.sql','20261210020000_galaxy_labs_global_pause.sql','20261210030000_galaxy_labs_multibroker_accounts.sql']){
  const migration=readFileSync(new URL('../supabase/migrations/'+name,import.meta.url),'utf8');await db.exec(migration);await db.exec(migration);
 }
 await db.exec("insert into galaxy_labs_protected_accounts(login) values('700001'),('700002')");
},30000);
beforeEach(async()=>{
 await db.exec(`reset role;update galaxy_labs_global_control set paused=false,revision=0;truncate galaxy_labs_connections,galaxy_labs_attempts;truncate galaxy_labs_analytics_accounts cascade;truncate notifications cascade;
 update profiles set status='ACTIVE',is_guest=false;update auth.users set email='Elkin56TY@GMAIL.COM' where id='${admin}';`);
 await who(member);await poll();
});
afterAll(async()=>db?.close());


const enroll=(login,server='FTMO-Server3',broker='ftmo',user=member,symbol='XAUUSD')=>value('select reserve_galaxy_lab($1,$2,$3,$4,$5,$6,$7,$8) result',[user,login,'A'.repeat(512),'demo',broker,server,symbol,'funded']);
it('allows three accounts per member and enforces the shared pool separately',async()=>{
 await value('select set_galaxy_labs_capacity(9) result');
 for(let i=0;i<3;i++)expect(await enroll(String(101000+i))).toMatchObject({accountIndex:i+1});
 await expect(enroll('101004')).rejects.toThrow('ACCOUNT_LIMIT_REACHED');
 const state=await value('select get_galaxy_labs() result');expect(state.connections).toHaveLength(3);expect(state.remainingAccounts).toBe(0);expect(state.available).toBe(6);
 expect(await enroll('201001','Eightcap-Demo','eightcap',other)).toMatchObject({accountIndex:1,slot:4});
});
it('binds account identity to the exact server and supports other named MT5 brokers without accepting config injection',async()=>{
 await value('select set_galaxy_labs_capacity(9) result');await enroll('101000');await enroll('101000','VantageInternational-Demo','vantage');
 await expect(enroll('101000')).rejects.toThrow('ACCOUNT_ALREADY_CONNECTED');
 for(const server of ['FTMO-Server3\nPassword=x','https://example.test','1.2.3.4:443','[Common]'])await expect(enroll('999999',server,'other',other)).rejects.toThrow('INVALID_SERVER');
 expect(await enroll('203001','FundingPips-Demo','fundingpips',other,'XAUUSD.r')).toMatchObject({accountIndex:1});
 const job=(await poll()).jobs.find(row=>row.login==='203001');expect(job).toMatchObject({broker:'fundingpips',server:'FundingPips-Demo',symbol:'XAUUSD.r'});
 const native={...proof(job),symbol:job.symbol,server:job.server};expect(await value('select report_galaxy_lab($1,$2,$3,$4,$5,$6) result',[job.id,job.version,job.leaseToken,'active','ACTIVE',native])).toEqual({accepted:true});
 expect(await value('select report_galaxy_lab($1,$2,$3,$4,$5,$6) result',[job.id,job.version,job.leaseToken,'active','ACTIVE',{...native,server:'FTMO-Server3'}])).toEqual({accepted:false});
});
it('enrolls new accounts paused while the global gate remains active',async()=>{
 await who(admin);await value('select admin_set_galaxy_labs_global_pause(true,0) result');await who(member);const row=await enroll('101001');
 expect((await value('select get_galaxy_labs() result')).connections[0]).toMatchObject({id:row.id,desiredState:'paused'});
 await expect(q("update galaxy_labs_connections set desired_state='active'")).rejects.toThrow('GLOBAL_PAUSED');
});
