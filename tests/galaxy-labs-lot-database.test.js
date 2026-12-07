import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { beforeAll, beforeEach, afterAll, expect, it } from 'vitest';

const member='00000000-0000-4000-8000-000000000001',other='00000000-0000-4000-8000-000000000002',admin='00000000-0000-4000-8000-000000000099';
const originalCipher='A'.repeat(512),replacementCipher='B'.repeat(512);
const file='20261204040000_galaxy_labs_lot_size.sql';
let db;
const q=(sql,args=[])=>db.query(sql,args);
const value=async(sql,args=[])=>(await q(sql,args)).rows[0].result;
const who=id=>q("select set_config('test.user',$1,false)",[id]);
const poll=()=>value('select claim_galaxy_lab_jobs() result');
const reserve=(type='demo')=>value('select reserve_galaxy_lab($1,$2,$3,$4) result',[member,'100001',originalCipher,type]);
const replace=(id,user=member,cipher=replacementCipher)=>value('select replace_galaxy_lab_credentials($1,$2,$3) result',[user,id,cipher]);
const row=async id=>(await q('select * from galaxy_labs_connections where id=$1',[id])).rows[0];
const fail=async(id,code='AUTH_FAILED')=>q("update galaxy_labs_connections set status='error',message_code=$2 where id=$1",[id,code]);
const proof=job=>({login:job.login,server:job.server,mode:job.accountType==='real'?2:0,symbol:'XAUUSD',period:5,commandVersion:job.version,positions:0,orders:0,
 initialized:true,connected:true,terminalTradeAllowed:true,mqlTradeAllowed:true,accountTradeAllowed:true,accountExpertAllowed:true,entryEnabled:true});
const report=(job,status='active',heartbeat=proof(job))=>value('select report_galaxy_lab($1,$2,$3,$4,$5,$6,false) result',[job.id,job.version,job.leaseToken,status,status==='active'?'ACTIVE':'AUTH_FAILED',heartbeat]);

beforeAll(async()=>{
 db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
  create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.user',true),'')::uuid$$;
  create table auth.users(id uuid primary key,email text);
  create table profiles(id uuid primary key,status text,is_guest boolean default false,name text default 'Fixture Member',username text default 'member');
  insert into profiles(id,status) values('${member}','ACTIVE'),('${other}','ACTIVE'),('${admin}','ACTIVE');
  insert into auth.users(id,email) values('${member}','member@example.invalid'),('${other}','other@example.invalid'),('${admin}','elkin56ty@gmail.com');
  create function require_registered_member() returns uuid language plpgsql security definer as $$begin
   if not exists(select 1 from profiles where id=auth.uid() and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED';end if;return auth.uid();end;$$;
  create table notifications(id uuid primary key default gen_random_uuid(),user_id uuid not null references profiles(id),actor_id uuid,type text,title text,body text,resource_type text,resource_id uuid);
  create table push_subscriptions(id uuid primary key default gen_random_uuid(),user_id uuid references profiles(id));
  create table push_delivery_jobs(id uuid primary key default gen_random_uuid(),notification_id uuid references notifications(id) on delete cascade,subscription_id uuid references push_subscriptions(id),unique(notification_id,subscription_id));
  create function dispatch_pending_push() returns void language sql as $$select$$;
  create function queue_notification_push() returns trigger language plpgsql as $$begin return new;end;$$;
  create trigger notification_web_push after insert on notifications for each row execute function queue_notification_push();`);
 for(const name of ['20261203010000_galaxy_labs.sql','20261203020000_galaxy_labs_admin_real.sql','20261203030000_galaxy_labs_analytics.sql','20261203040000_galaxy_labs_member_analytics.sql','20261204010000_galaxy_labs_capacity.sql','20261204020000_galaxy_labs_slot_status.sql','20261204030000_galaxy_labs_credentials.sql',file])
  await db.exec(readFileSync(new URL('../supabase/migrations/'+name,import.meta.url),'utf8'));
 await db.exec(readFileSync(new URL('../supabase/migrations/'+file,import.meta.url),'utf8'));
 await db.exec(readFileSync(new URL('../supabase/migrations/20261204050000_galaxy_labs_real_risk.sql',import.meta.url),'utf8'));
 await db.exec(readFileSync(new URL('../supabase/migrations/20261206040000_adaptive_real_capital.sql',import.meta.url),'utf8'));
 await db.exec("insert into galaxy_labs_protected_accounts(login) values('700001'),('700002')");
},30000);
beforeEach(async()=>{
 await db.exec(`reset role;truncate galaxy_labs_connections,galaxy_labs_attempts;truncate galaxy_labs_analytics_accounts cascade;truncate notifications cascade;
  update profiles set status='ACTIVE',is_guest=false;update galaxy_labs_runtime set capacity=7;`);
 await who(member);await poll();
});
afterAll(async()=>db?.close());

it.each(['AUTH_FAILED','INITIALIZATION_FAILED'])('corrects %s without changing account identity, slot, limits or connection lifetime',async code=>{
 const saved=await reserve('real');await fail(saved.id,code);
 await q("update galaxy_labs_connections set desired_state='paused',expires_at=clock_timestamp()+interval '1 hour' where id=$1",[saved.id]);
 const oldJob=(await poll()).jobs[0],before=await row(saved.id);
 expect(oldJob.credentialsRevision).toBe(1);
 const result=await replace(saved.id);
 expect(result).toEqual({id:saved.id,version:before.version+1,credentialsRevision:2});
 const after=await row(saved.id);
 for(const key of ['id','user_id','slot','login','account_type','server','symbol','timeframe','desired_state','created_at','expires_at'])expect(after[key]).toEqual(before[key]);
 expect(after).toMatchObject({encrypted_password:replacementCipher,status:'provisioning',message_code:'QUEUED',lease_token:null,lease_until:null});
 const job=(await poll()).jobs[0];expect(job).toMatchObject({slot:1,credentialsRevision:2,desiredState:'paused',accountType:'real',server:'DerivSVG-Server',createdAt:oldJob.createdAt});
 expect(await report(oldJob)).toEqual({accepted:false});
 const publicState=await value('select get_galaxy_labs() result');
 expect(publicState).toMatchObject({capacity:7,occupied:1,available:6,connection:{id:saved.id,status:'provisioning'}});
 expect(JSON.stringify(publicState)).not.toContain(replacementCipher);expect(JSON.stringify(result)).not.toContain(replacementCipher);
});

const lotProof=(job,lotSize=null)=>({...proof(job),lotControlVersion:1,lotSize,lotSizeValid:true,volumeMin:.01,volumeMax:50,volumeStep:.01});
const setLot=(id,lot)=>value('select set_galaxy_lab_lot($1,$2) result',[id,lot]);
const ready=async(type='demo')=>{const saved=await reserve(type);const job=(await poll()).jobs[0];await report(job,'active',lotProof(job));return{saved,job};};

it('keeps strategy sizing by default, binds changes to one member, and fences old leases until MT5 acknowledges',async()=>{
 const {saved,job}=await ready('real');
 expect((await row(saved.id)).lot_size).toBeNull();
 const result=await setLot(saved.id,.25);
 expect(result.connection).toMatchObject({lotSize:.25,lotSizeSupported:true,lotSizeApplied:false,status:'provisioning'});
 expect(await report(job,'active',lotProof(job))).toEqual({accepted:false});
 const next=(await poll()).jobs[0];expect(next.lotSize).toBe(.25);expect(next.version).toBe(job.version+1);
 expect(await report(next,'active',lotProof(next))).toEqual({accepted:false});
 expect(await report(next,'active',lotProof(next,.25))).toEqual({accepted:true});
 expect((await value('select get_galaxy_labs() result')).connection).toMatchObject({lotSize:.25,lotSizeApplied:true});
 await who(other);await expect(setLot(saved.id,.10)).rejects.toThrow('CONNECTION_NOT_FOUND');
 expect((await row(saved.id)).lot_size).toBe('0.25000000');
});

it('restores the unmodified strategy when the field is cleared and does not bump a repeated value',async()=>{
 const {saved}=await ready();await setLot(saved.id,.10);let job=(await poll()).jobs[0];await report(job,'active',lotProof(job,.10));
 const before=(await row(saved.id)).version;await setLot(saved.id,.10);expect((await row(saved.id)).version).toBe(before);
 const response=await setLot(saved.id,null);expect(response.connection.lotSize).toBeNull();
 job=(await poll()).jobs[0];expect(job.lotSize).toBeNull();await report(job,'active',lotProof(job));
 expect((await value('select get_galaxy_labs() result')).connection.lotSizeApplied).toBe(true);
});

it('rejects nonpositive, nonfinite, unsupported broker steps, excessive precision and out-of-range volume',async()=>{
 const {saved}=await ready();
 for(const lot of ['0','-1','NaN','Infinity','.001','.015','50.01','0.100000001'])await expect(setLot(saved.id,lot)).rejects.toThrow('INVALID_LOT_SIZE');
 expect((await row(saved.id)).lot_size).toBeNull();
});

it('requires a fresh capable bot and preserves pending disconnect, paused state and expiry',async()=>{
 const {saved}=await ready();
 await q("update galaxy_labs_connections set heartbeat=heartbeat-'lotControlVersion'");
 await expect(setLot(saved.id,.10)).rejects.toThrow('LOT_SIZE_UNSUPPORTED');
 let job=(await poll()).jobs[0];await report(job,'active',lotProof(job));
 await q("update galaxy_labs_connections set last_heartbeat_at=clock_timestamp()-interval '31 seconds'");
 await expect(setLot(saved.id,.10)).rejects.toThrow('WORKER_OFFLINE');
 await report(job,'active',lotProof(job));
 await q("update galaxy_labs_connections set status='paused',desired_state='paused'");
 await setLot(saved.id,.10);expect((await row(saved.id)).desired_state).toBe('paused');
 job=(await poll()).jobs[0];await report(job,'paused',{...lotProof(job,.10),entryEnabled:false});
 await value("select request_galaxy_lab_action($1,'disconnect') result",[saved.id]);
 await expect(setLot(saved.id,null)).rejects.toThrow('INVALID_STATE');
});

it('exposes lot settings only for the current account or administrator, and keeps the RPC unavailable anonymously',async()=>{
 const {saved}=await ready();await setLot(saved.id,.20);
 await who(other);const snapshot=await value('select get_galaxy_labs() result');expect(snapshot.connection).toBeNull();
 expect(JSON.stringify(snapshot.slots)).not.toMatch(/lotSize|volumeMin|100001/);
 await db.exec('set role anon');await expect(setLot(saved.id,.30)).rejects.toThrow(/permission denied/);
});

it('lets the member restore strategy sizing if broker limits reject an already saved override',async()=>{
 const {saved}=await ready();await setLot(saved.id,.10);const job=(await poll()).jobs[0];
 await value('select report_galaxy_lab($1,$2,$3,$4,$5,$6,false) result',[job.id,job.version,job.leaseToken,'error','LOT_SIZE_INVALID',{...lotProof(job,.10),lotSizeValid:false,entryEnabled:false}]);
 expect((await setLot(saved.id,null)).connection).toMatchObject({lotSize:null,status:'provisioning'});
});

it('publishes only observed real policy fields to the member and administrator, preserving another member privacy',async()=>{
 const saved=await reserve('real'),job=(await poll()).jobs[0];
 const heartbeat={...lotProof(job),riskPolicyVersion:1,realUsdRiskPolicy:true,accountCurrency:'USD',realCapitalReady:false,password:'must-stay-private'};
 await report(job,'active',heartbeat);
 let snapshot=await value('select get_galaxy_labs() result');
 expect(snapshot.connection).toMatchObject({riskPolicyVersion:1,realUsdRiskPolicy:true,accountCurrency:'USD',realCapitalReady:false});
 expect(JSON.stringify(snapshot)).not.toContain('must-stay-private');
 await who(other);snapshot=await value('select get_galaxy_labs() result');expect(snapshot.connection).toBeNull();
 expect(JSON.stringify(snapshot.slots)).not.toMatch(/realUsdRiskPolicy|accountCurrency/);
 await who(admin);snapshot=await value('select get_galaxy_labs_admin() result');
 expect(snapshot.adminConnections[0]).toMatchObject({id:saved.id,realUsdRiskPolicy:true,realCapitalReady:false});
 await db.exec(readFileSync(new URL('../supabase/migrations/20261204050000_galaxy_labs_real_risk.sql',import.meta.url),'utf8'));
 expect((await value('select get_galaxy_labs_admin() result')).adminConnections[0].realUsdRiskPolicy).toBe(true);
 await db.exec(readFileSync(new URL('../supabase/migrations/20261206040000_adaptive_real_capital.sql',import.meta.url),'utf8'));
 await who(member);
 const newer=(await poll()).jobs[0];
 await report(newer,'active',{...lotProof(newer),riskPolicyVersion:2,realUsdRiskPolicy:true,accountCurrency:'USD',realCapitalReady:true,realMinimumCapital:11,realReferenceLot:.01,realReferenceMoveUSD:10});
 expect((await value('select get_galaxy_labs() result')).connection).toMatchObject({riskPolicyVersion:2,realMinimumCapital:11,realReferenceLot:.01});
});
