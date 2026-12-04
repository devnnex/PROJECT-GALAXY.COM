import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { beforeAll, beforeEach, afterAll, expect, it } from 'vitest';

const member='00000000-0000-4000-8000-000000000001',other='00000000-0000-4000-8000-000000000002',admin='00000000-0000-4000-8000-000000000099';
const originalCipher='A'.repeat(512),replacementCipher='B'.repeat(512);
const file='20261204030000_galaxy_labs_credentials.sql';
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
 for(const name of ['20261203010000_galaxy_labs.sql','20261203020000_galaxy_labs_admin_real.sql','20261203030000_galaxy_labs_analytics.sql','20261203040000_galaxy_labs_member_analytics.sql','20261204010000_galaxy_labs_capacity.sql','20261204020000_galaxy_labs_slot_status.sql',file])
  await db.exec(readFileSync(new URL('../supabase/migrations/'+name,import.meta.url),'utf8'));
 await db.exec(readFileSync(new URL('../supabase/migrations/'+file,import.meta.url),'utf8'));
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

it('binds the replacement to the active member and rejects malformed encrypted payloads',async()=>{
 const saved=await reserve();await fail(saved.id);
 await expect(replace(saved.id,other)).rejects.toThrow('CONNECTION_NOT_FOUND');
 await expect(replace('00000000-0000-4000-8000-000000000777')).rejects.toThrow('CONNECTION_NOT_FOUND');
 for(const cipher of [null,'plaintext-password','A'.repeat(63),'A'.repeat(2049),'A'.repeat(511)+'\n'])await expect(replace(saved.id,member,cipher)).rejects.toThrow('INVALID_PASSWORD');
 expect((await row(saved.id)).encrypted_password).toBe(originalCipher);
 await q("update profiles set status='SUSPENDED' where id=$1",[member]);await expect(replace(saved.id)).rejects.toThrow('ACCESS_DENIED');
 await q("update profiles set status='ACTIVE',is_guest=true where id=$1",[member]);await expect(replace(saved.id)).rejects.toThrow('ACCESS_DENIED');
});

it('never replaces credentials for observed or previously verified accounts even if a later report is an error',async()=>{
 const saved=await reserve();const job=(await poll()).jobs[0];
 expect(await report(job)).toEqual({accepted:true});await fail(saved.id);
 await expect(replace(saved.id)).rejects.toThrow('CREDENTIALS_LOCKED');
 await q('update galaxy_labs_connections set last_heartbeat_at=null where id=$1',[saved.id]);
 await expect(replace(saved.id)).rejects.toThrow('CREDENTIALS_LOCKED');
 expect((await row(saved.id)).credentials_revision).toBe(1);
});

it.each([
 ['pending','QUEUED','active'],['provisioning','PROVISIONING','active'],['error','WORKER_ERROR','active'],
 ['error','SYMBOL_UNAVAILABLE','active'],['error','AUTH_FAILED','disconnected'],['active','ACTIVE','active'],['paused','PAUSED','paused'],
])('locks credentials in %s / %s / %s instead of restarting blindly',async(status,code,desired)=>{
 const saved=await reserve();await q('update galaxy_labs_connections set status=$2,message_code=$3,desired_state=$4 where id=$1',[saved.id,status,code,desired]);
 await expect(replace(saved.id)).rejects.toThrow('CREDENTIALS_LOCKED');
 expect((await row(saved.id)).encrypted_password).toBe(originalCipher);
});

it('rate-limits repeated accepted corrections and resets the attempt window after ten minutes',async()=>{
 const saved=await reserve();
 for(let attempt=0;attempt<5;attempt++){await fail(saved.id);await replace(saved.id);}
 await fail(saved.id);await expect(replace(saved.id)).rejects.toThrow('RATE_LIMITED');
 const before=await row(saved.id);expect(before.credentials_revision).toBe(6);
 await q("update galaxy_labs_attempts set window_started_at=clock_timestamp()-interval '11 minutes' where user_id=$1",[member]);
 expect((await replace(saved.id)).credentialsRevision).toBe(7);
 expect((await q('select attempts from galaxy_labs_attempts where user_id=$1',[member])).rows[0].attempts).toBe(1);
});

it('preserves revised connections when reapplied, and accepts a runtime refusal without releasing its slot',async()=>{
 const saved=await reserve();await fail(saved.id);await replace(saved.id);const before=await row(saved.id);
 await db.exec(readFileSync(new URL('../supabase/migrations/'+file,import.meta.url),'utf8'));
 expect(await row(saved.id)).toEqual(before);
 const job=(await poll()).jobs[0];
 expect(await value('select report_galaxy_lab($1,$2,$3,$4,$5,null,false) result',[job.id,job.version,job.leaseToken,'error','CREDENTIALS_LOCKED'])).toEqual({accepted:true});
 expect((await value('select get_galaxy_labs() result')).occupied).toBe(1);
});

it('keeps the replacement RPC and ciphertext inaccessible to browser and anonymous roles',async()=>{
 const saved=await reserve();await fail(saved.id);
 await db.exec('set role authenticated');await expect(replace(saved.id)).rejects.toThrow(/permission denied/);
 await expect(q('select encrypted_password from galaxy_labs_connections')).rejects.toThrow(/permission denied/);
 await db.exec('reset role;set role anon');await expect(replace(saved.id)).rejects.toThrow(/permission denied/);
});

it('publishes sparse slot states without other members identities and maps admin detail to its physical slot',async()=>{
 await value('select set_galaxy_labs_capacity(7) result');
 const first=await reserve();
 const second=await value('select reserve_galaxy_lab($1,$2,$3,$4) result',[other,'100002',originalCipher,'real']);
 await q('delete from galaxy_labs_connections where id=$1',[first.id]);
 const job=(await poll()).jobs.find(item=>item.id===second.id);
 await report(job);
 await who(member);
 let snapshot=await value('select get_galaxy_labs() result');
 expect(snapshot).toMatchObject({capacity:7,occupied:1,available:6,connection:null});
 expect(snapshot.slots).toHaveLength(7);
 expect(snapshot.slots.slice(0,2)).toEqual([{slot:1,status:'available'},{slot:2,status:'active'}]);
 expect(snapshot.slots.every(item=>Object.keys(item).sort().join(',')==='slot,status')).toBe(true);
 expect(JSON.stringify(snapshot)).not.toMatch(/100002|other@example|encryptedPassword|credentialsRevision/);
 await who(admin);
 const owner=await value('select get_galaxy_labs_admin() result');
 expect(owner.adminConnections).toHaveLength(1);
 expect(owner.adminConnections[0]).toMatchObject({id:second.id,slot:2,email:'other@example.invalid',accountType:'real'});
 await q("update galaxy_labs_connections set last_heartbeat_at=clock_timestamp()-interval '31 seconds'");
 snapshot=await value('select get_galaxy_labs() result');
 expect(snapshot.slots[1]).toEqual({slot:2,status:'reconnecting'});
 await db.exec(readFileSync(new URL('../supabase/migrations/20261204020000_galaxy_labs_slot_status.sql',import.meta.url),'utf8'));
 expect((await value('select get_galaxy_labs() result')).slots).toEqual(snapshot.slots);
});
