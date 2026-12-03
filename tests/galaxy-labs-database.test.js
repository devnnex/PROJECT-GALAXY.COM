import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { beforeAll, beforeEach, afterAll, expect, it } from 'vitest';

const users=['00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000003'];
const cipher='A'.repeat(512);
let db;
const q=(sql,args=[])=>db.query(sql,args);
const value=async(sql,args=[])=>(await q(sql,args)).rows[0].result;
const who=async(id)=>q("select set_config('test.user',$1,false)",[id]);
const reserve=(user=users[0],login='100001')=>value('select reserve_galaxy_lab($1,$2,$3) result',[user,login,cipher]);
const poll=()=>value('select claim_galaxy_lab_jobs() result');
const state=()=>value('select get_galaxy_labs() result');
const control=(id,action)=>value('select request_galaxy_lab_action($1,$2) result',[id,action]);
const heartbeat=(job,updates={})=>({login:job.login,server:'Deriv-Demo',mode:0,symbol:'XAUUSD',period:5,
 connected:true,initialized:true,terminalTradeAllowed:true,mqlTradeAllowed:true,accountTradeAllowed:true,
 accountExpertAllowed:true,entryEnabled:true,commandVersion:job.version,positions:0,orders:0,...updates});
const report=(job,status='active',updates={},removed=false)=>value('select report_galaxy_lab($1,$2,$3,$4,$5,$6,$7) result',
 [job.id,job.version,job.leaseToken,status,status==='error'?'AUTH_FAILED':status==='disconnected'?'REMOVAL_PENDING':status.toUpperCase(),JSON.stringify(heartbeat(job,updates)),removed]);

beforeAll(async()=>{
 db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
 create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.user',true),'')::uuid$$;
 create table profiles(id uuid primary key,status text,is_guest boolean default false);
 insert into profiles(id,status) values ${users.map(id=>`('${id}','ACTIVE')`).join(',')};
 create function require_registered_member() returns uuid language plpgsql security definer as $$begin
 if not exists(select 1 from profiles where id=auth.uid() and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED';end if;return auth.uid();end;$$;`);
 const migration=readFileSync(new URL('../supabase/migrations/20261203010000_galaxy_labs.sql',import.meta.url),'utf8');
 await db.exec(migration);await db.exec(migration);
 await db.exec("insert into galaxy_labs_protected_accounts(login) values('700001'),('700002')");
},30000);
beforeEach(async()=>{await db.exec("reset role;truncate galaxy_labs_connections,galaxy_labs_attempts;update galaxy_labs_runtime set worker_seen_at=null;update profiles set status='ACTIVE',is_guest=false");await who(users[0]);await poll();});
afterAll(async()=>db?.close());

it('atomically limits the laboratory to two slots and preserves errors/paused capacity',async()=>{
 const [a,b]=await Promise.all([reserve(),reserve(users[1],'100002')]);
 expect(a.slot).not.toBe(b.slot);
 await expect(reserve(users[2],'100003')).rejects.toThrow('CAPACITY_FULL');
 const jobs=(await poll()).jobs;
 await report(jobs[0],'error');
 await who(users[1]);await control(b.id,'pause');
 expect(await state()).toMatchObject({capacity:2,occupied:2,available:0});
 await expect(reserve(users[2],'100003')).rejects.toThrow('CAPACITY_FULL');
});

it('rejects duplicate users, duplicate logins, owner accounts, and offline allocation',async()=>{
 await reserve();
 await expect(reserve(users[0],'100002')).rejects.toThrow('CONNECTION_EXISTS');
 await expect(reserve(users[1],'100001')).rejects.toThrow('ACCOUNT_ALREADY_CONNECTED');
 for(const login of ['700001','700002','0','100\n123'])await expect(reserve(users[1],login)).rejects.toThrow('INVALID_LOGIN');
 await db.exec("update galaxy_labs_runtime set worker_seen_at=clock_timestamp()-interval '46 seconds'");
 await expect(reserve(users[1],'100002')).rejects.toThrow('WORKER_OFFLINE');
});

it('only reports fresh verified demo M5 runtime as active, and masks stale success',async()=>{
 await reserve();const job=(await poll()).jobs[0];
 for(const invalid of [{mode:2},{login:'100002'},{server:'DerivSVG-Server'},{symbol:'EURUSD'},{period:1},
  {initialized:false},{connected:false},{terminalTradeAllowed:false},{mqlTradeAllowed:false},
  {accountTradeAllowed:false},{accountExpertAllowed:false},{entryEnabled:false},{commandVersion:0}])
  expect(await report(job,'active',invalid)).toEqual({accepted:false});
 expect(await report(job)).toEqual({accepted:true});
 expect((await state()).connection.status).toBe('active');
 await db.exec("update galaxy_labs_connections set last_heartbeat_at=clock_timestamp()-interval '31 seconds'");
 expect((await state()).connection.status).toBe('reconnecting');
 await db.exec("update galaxy_labs_runtime set worker_seen_at=clock_timestamp()-interval '46 seconds'");
 expect((await state()).workerOnline).toBe(false);
});

it('fences stale jobs when commands change and requires protection-only heartbeat to pause',async()=>{
 const connection=await reserve();const old=(await poll()).jobs[0];
 await control(connection.id,'pause');
 expect(await report(old)).toEqual({accepted:false});
 const job=(await poll()).jobs[0];expect(job.desiredState).toBe('paused');
 expect(await report(job,'paused')).toEqual({accepted:false});
 expect(await report(job,'paused',{entryEnabled:false})).toEqual({accepted:true});
 expect((await state()).connection.status).toBe('paused');
 await control(job.id,'resume');expect((await poll()).jobs[0].version).toBeGreaterThan(job.version);
});

it('does not free a slot until the worker confirms deletion and no open exposure',async()=>{
 const connection=await reserve();await control(connection.id,'disconnect');
 expect((await state()).occupied).toBe(1);
 const job=(await poll()).jobs[0];
 expect(await report(job,'disconnected',{},false)).toEqual({accepted:false});
 expect(await report(job,'disconnected',{positions:1},true)).toEqual({accepted:false});
 expect(await report(job,'disconnected',{orders:1},true)).toEqual({accepted:false});
 expect(await report(job,'disconnected',{},true)).toEqual({accepted:true});
 expect(await state()).toMatchObject({occupied:0,available:2,connection:null});
});

it('isolates member state and denies anonymous, cross-user, suspended, and direct secret access',async()=>{
 const connection=await reserve();await who(users[1]);await db.exec('set role authenticated');
 expect((await state()).connection).toBe(null);
 await expect(control(connection.id,'disconnect')).rejects.toThrow('CONNECTION_NOT_FOUND');
 await expect(q('select encrypted_password from galaxy_labs_connections')).rejects.toThrow(/permission denied/);
 await expect(reserve(users[1],'100002')).rejects.toThrow(/permission denied/);
 await expect(poll()).rejects.toThrow(/permission denied/);
 await db.exec('reset role;set role anon');await expect(state()).rejects.toThrow(/permission denied/);
 await db.exec('reset role');await who(users[0]);
 await db.exec(`update profiles set status='SUSPENDED' where id='${users[0]}'`);
 await expect(state()).rejects.toThrow('ACCESS_DENIED');
 const job=(await poll()).jobs[0];expect(job.desiredState).toBe('disconnected');
});

it('renews live leases and refuses expired or malformed reports without leaking ciphertext',async()=>{
 await reserve();const job=(await poll()).jobs[0];
 expect((await poll()).jobs[0].leaseToken).toBe(job.leaseToken);
 const response=JSON.stringify(await state());expect(response).not.toContain(cipher);expect(response).not.toContain('encryptedPassword');
 await db.exec("update galaxy_labs_connections set lease_until=clock_timestamp()-interval '1 second'");
 expect(await report(job)).toEqual({accepted:false});
 expect((await poll()).jobs[0].leaseToken).not.toBe(job.leaseToken);
});

it('enforces per-member reconnect budgets and rejects guest reservations',async()=>{
 for(let attempt=0;attempt<6;attempt++){
  const connection=await reserve();await control(connection.id,'disconnect');
  const job=(await poll()).jobs[0];expect(await report(job,'disconnected',{},true)).toEqual({accepted:true});
 }
 await expect(reserve()).rejects.toThrow('RATE_LIMITED');
 await db.exec("update galaxy_labs_attempts set window_started_at=clock_timestamp()-interval '11 minutes'");
 expect(await reserve()).toHaveProperty('id');
 await db.exec(`update profiles set is_guest=true where id='${users[1]}'`);
 await expect(reserve(users[1],'100002')).rejects.toThrow('ACCESS_DENIED');
});

it('cannot revive disconnected work, change another account, or leak metadata through public helpers',async()=>{
 const connection=await reserve();const old=(await poll()).jobs[0];
 await control(connection.id,'disconnect');
 await expect(control(connection.id,'resume')).rejects.toThrow('INVALID_STATE');
 expect(await report(old)).toEqual({accepted:false});
 const job=(await poll()).jobs[0];
 expect(await report(job,'active')).toEqual({accepted:false});
 expect(await report(job,'paused',{entryEnabled:false})).toEqual({accepted:false});
 await db.exec('set role authenticated');
 await expect(q('select galaxy_lab_view(null::galaxy_labs_connections)')).rejects.toThrow(/permission denied/);
});
