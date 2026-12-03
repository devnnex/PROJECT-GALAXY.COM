import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { beforeAll, beforeEach, afterAll, expect, it } from 'vitest';

const users=['00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000003'];
const admin='00000000-0000-4000-8000-000000000004';
const cipher='A'.repeat(512);
let db;
const q=(sql,args=[])=>db.query(sql,args);
const value=async(sql,args=[])=>(await q(sql,args)).rows[0].result;
const who=async(id)=>q("select set_config('test.user',$1,false)",[id]);
const reserve=(user=users[0],login='100001',accountType='demo')=>value('select reserve_galaxy_lab($1,$2,$3,$4) result',[user,login,cipher,accountType]);
const poll=()=>value('select claim_galaxy_lab_jobs() result');
const state=()=>value('select get_galaxy_labs() result');
const adminState=()=>value('select get_galaxy_labs_admin() result');
const expiry=(id,seconds)=>value('select admin_set_galaxy_lab_expiry($1,$2) result',[id,seconds]);
const adminDisconnect=(id)=>value('select admin_disconnect_galaxy_lab($1) result',[id]);
const control=(id,action)=>value('select request_galaxy_lab_action($1,$2) result',[id,action]);
const heartbeat=(job,updates={})=>({login:job.login,server:job.server,mode:job.accountType==='real'?2:0,symbol:'XAUUSD',period:5,
 connected:true,initialized:true,terminalTradeAllowed:true,mqlTradeAllowed:true,accountTradeAllowed:true,
 accountExpertAllowed:true,entryEnabled:true,commandVersion:job.version,positions:0,orders:0,...updates});
const report=(job,status='active',updates={},removed=false)=>value('select report_galaxy_lab($1,$2,$3,$4,$5,$6,$7) result',
 [job.id,job.version,job.leaseToken,status,status==='error'?'AUTH_FAILED':status==='disconnected'?'REMOVAL_PENDING':status.toUpperCase(),JSON.stringify(heartbeat(job,updates)),removed]);

beforeAll(async()=>{
 db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
 create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.user',true),'')::uuid$$;
 create table auth.users(id uuid primary key,email text);
 create table profiles(id uuid primary key,status text,is_guest boolean default false,name text default 'Fixture Member',username text default 'member');
 insert into profiles(id,status) values ${[...users,admin].map(id=>`('${id}','ACTIVE')`).join(',')};
 insert into auth.users(id,email) values ${users.map((id,i)=>`('${id}','member${i}@example.test')`).join(',')},('${admin}','elkin56ty@gmail.com');
 create function require_registered_member() returns uuid language plpgsql security definer as $$begin
 if not exists(select 1 from profiles where id=auth.uid() and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED';end if;return auth.uid();end;$$;`);
 const migration=readFileSync(new URL('../supabase/migrations/20261203010000_galaxy_labs.sql',import.meta.url),'utf8');
 await db.exec(migration);await db.exec(migration);
 const adminMigration=readFileSync(new URL('../supabase/migrations/20261203020000_galaxy_labs_admin_real.sql',import.meta.url),'utf8');
 await db.exec(adminMigration);await db.exec(adminMigration);
 await db.exec("insert into galaxy_labs_protected_accounts(login) values('700001'),('700002')");
},30000);
beforeEach(async()=>{await db.exec("reset role;truncate galaxy_labs_connections,galaxy_labs_attempts;update galaxy_labs_runtime set worker_seen_at=null;update profiles set status='ACTIVE',is_guest=false");await q('update auth.users set email=$1 where id=$2',['elkin56ty@gmail.com',admin]);await who(users[0]);await poll();});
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

it('lists private community identities only for the active registered exact Auth email administrator',async()=>{
 await reserve();await reserve(users[1],'100002','real');
 expect(await state()).toMatchObject({canAdmin:false,connection:{accountType:'demo',expiresAt:null,server:'Deriv-Demo'}});
 expect(await state()).not.toHaveProperty('adminConnections');
 await db.exec('set role authenticated');
 await expect(adminState()).rejects.toThrow('ACCESS_DENIED');
 await expect(q('select login from galaxy_labs_protected_accounts')).rejects.toThrow(/permission denied/);
 await who(admin);
 const result=await adminState();expect(result.canAdmin).toBe(true);expect(Date.parse(result.serverNow)).not.toBeNaN();
 expect(result.adminConnections).toHaveLength(2);
 expect(result.adminConnections[0]).toMatchObject({name:'Fixture Member',username:'member',email:'member0@example.test',login:'100001',accountType:'demo'});
 expect(result.adminConnections[1]).toMatchObject({email:'member1@example.test',accountType:'real',server:'DerivSVG-Server'});
 expect(JSON.stringify(result)).not.toContain(cipher);expect(JSON.stringify(result)).not.toContain('leaseToken');
 await db.exec('reset role');
 for(const email of ['other@example.test','elkin56ty@gmail.com.evil',' elkin56ty@gmail.com']){
  await q('update auth.users set email=$1 where id=$2',[email,admin]);await expect(adminState()).rejects.toThrow('ACCESS_DENIED');
 }
 await q('update auth.users set email=$1 where id=$2',['ELKIN56TY@GMAIL.COM',admin]);expect((await adminState()).canAdmin).toBe(true);
 await q("update profiles set status='SUSPENDED' where id=$1",[admin]);await expect(adminState()).rejects.toThrow('ACCESS_DENIED');
 await q("update profiles set status='ACTIVE',is_guest=true where id=$1",[admin]);await expect(adminState()).rejects.toThrow('ACCESS_DENIED');
});

it('checks admin authority independently on every write and never impersonates a service user',async()=>{
 const row=await reserve();await db.exec('set role authenticated');
 await expect(expiry(row.id,60)).rejects.toThrow('ACCESS_DENIED');
 await expect(adminDisconnect(row.id)).rejects.toThrow('ACCESS_DENIED');
 await expect(q('select expire_galaxy_labs()')).rejects.toThrow(/permission denied/);
 await expect(q('select is_galaxy_labs_admin()')).rejects.toThrow(/permission denied/);
 await db.exec('reset role;set role service_role');await expect(adminState()).rejects.toThrow(/permission denied/);
 await db.exec('reset role');await who(admin);
 const before=(await poll()).jobs[0];
 const result=await adminDisconnect(row.id);expect(result.adminConnections[0].desiredState).toBe('disconnected');
 expect(result.occupied).toBe(1);expect(await report(before)).toEqual({accepted:false});
 const disconnected=(await poll()).jobs[0];await adminDisconnect(row.id);
 expect((await poll()).jobs[0].version).toBe(disconnected.version);
 await expect(expiry(row.id,60)).rejects.toThrow('INVALID_STATE');
 await expect(adminDisconnect(users[2])).rejects.toThrow('CONNECTION_NOT_FOUND');
});

it('expires once into protection-only mode, fences the prior lease, blocks resume, and retains both slots',async()=>{
 const row=await reserve();await reserve(users[1],'100002','real');const original=(await poll()).jobs[0];await report(original);
 await who(admin);const timed=await expiry(row.id,30);const deadline=Date.parse(timed.adminConnections[0].expiresAt);
 expect(deadline-Date.parse(timed.serverNow)).toBeGreaterThan(29000);
 const before=(await poll()).jobs[0];expect(before.version).toBe(original.version+1);expect(before.leaseToken).not.toBe(original.leaseToken);
 await q("update galaxy_labs_connections set expires_at=clock_timestamp()-interval '1 second' where id=$1",[row.id]);
 expect(await report(before)).toEqual({accepted:false});
 const expired=(await poll()).jobs[0];expect(expired).toMatchObject({desiredState:'paused',accountType:'demo',server:'Deriv-Demo'});
 expect(expired.version).toBe(before.version+1);expect(expired.leaseToken).not.toBe(before.leaseToken);
 for(let i=0;i<3;i++)expect((await poll()).jobs[0].version).toBe(expired.version);
 await who(users[0]);expect(await state()).toMatchObject({occupied:2,available:0,connection:{accountExpired:true,desiredState:'paused'}});
 await expect(control(row.id,'resume')).rejects.toThrow('ACCOUNT_EXPIRED');
 expect(await report(expired,'paused',{entryEnabled:false,positions:2,orders:1})).toEqual({accepted:true});
 expect((await state()).connection).toMatchObject({status:'paused',proof:{entryEnabled:false,positions:2,orders:1}});
 await expect(reserve(users[2],'100003')).rejects.toThrow('CAPACITY_FULL');
});

it('applies expiry during member status and supports extending or clearing without automatically resuming',async()=>{
 const row=await reserve();await who(admin);await expiry(row.id,1);
 await q("update galaxy_labs_connections set expires_at=clock_timestamp()-interval '1 second' where id=$1",[row.id]);
 await who(users[0]);const expired=await state();expect(expired.connection.desiredState).toBe('paused');
 await who(admin);const extended=await expiry(row.id,2592000);
 expect(extended.adminConnections[0]).toMatchObject({accountExpired:false,desiredState:'paused'});
 await who(users[0]);await control(row.id,'resume');expect((await state()).connection.desiredState).toBe('active');
 await who(admin);const cleared=await expiry(row.id,null);expect(cleared.adminConnections[0].expiresAt).toBe(null);
 expect((await poll()).jobs[0].expiresAt).toBe(null);
 for(const seconds of [0,-1,2592001])await expect(expiry(row.id,seconds)).rejects.toThrow('INVALID_REQUEST');
 await expect(expiry(users[2],60)).rejects.toThrow('CONNECTION_NOT_FOUND');
});

it('strictly verifies demo and real account mode/server pairs and protects owner logins for both types',async()=>{
 for(const accountType of ['demo','real'])for(const login of ['700001','700002'])await expect(reserve(users[0],login,accountType)).rejects.toThrow('INVALID_LOGIN');
 await expect(reserve(users[0],'100001','REAL')).rejects.toThrow('INVALID_REQUEST');
 await expect(reserve(users[0],'100001',null)).rejects.toThrow('INVALID_REQUEST');
 await reserve(users[0],'100001','real');await reserve(users[1],'100002','demo');
 const jobs=(await poll()).jobs;expect(jobs[0]).toMatchObject({accountType:'real',server:'DerivSVG-Server',expiresAt:null});
 expect(jobs[1]).toMatchObject({accountType:'demo',server:'Deriv-Demo'});
 for(const [job,invalid] of [[jobs[0],{mode:0}],[jobs[0],{mode:1}],[jobs[0],{server:'Deriv-Demo'}],[jobs[1],{mode:2}],[jobs[1],{server:'DerivSVG-Server'}]])
  expect(await report(job,'active',invalid)).toEqual({accepted:false});
 for(const job of jobs)expect(await report(job)).toEqual({accepted:true});
 expect((await state()).connection).toMatchObject({status:'active',accountType:'real',proof:{mode:2,server:'DerivSVG-Server'}});
 await expect(q("update galaxy_labs_connections set server='Deriv-Demo' where id=$1",[jobs[0].id])).rejects.toThrow(/check constraint/);
});

it('whitelists public heartbeat proof fields and never discloses private credentials in admin views',async()=>{
 await reserve();const job=(await poll()).jobs[0];
 await q('update galaxy_labs_connections set heartbeat=$1 where id=$2',[JSON.stringify({...heartbeat(job),password:'private-value',encryptedPassword:cipher}),job.id]);
 await who(admin);const response=JSON.stringify(await adminState());expect(response).not.toContain('private-value');expect(response).not.toContain(cipher);
 expect((await adminState()).adminConnections[0].proof.login).toBe(job.login);
});

it('preserves live real reservations when the historical and new schema migrations are reapplied',async()=>{
 const row=await reserve(users[0],'100001','real');await who(admin);await expiry(row.id,3600);
 const before=(await adminState()).adminConnections[0];
 for(const file of ['20261203010000_galaxy_labs.sql','20261203020000_galaxy_labs_admin_real.sql'])
  await db.exec(readFileSync(new URL('../supabase/migrations/'+file,import.meta.url),'utf8'));
 const schema=readFileSync(new URL('../supabase/schema.sql',import.meta.url),'utf8');
 const appended=schema.slice(schema.indexOf('-- Galaxy Labs admin controls, explicit demo/real identity'),schema.indexOf('-- Galaxy Labs Analytics and connection notifications (2026-12-03).')).trimEnd()+'\n';
 expect(appended.replace('begin;\n\n','').replace(/commit;\n$/,'')).toBe(readFileSync(new URL('../supabase/migrations/20261203020000_galaxy_labs_admin_real.sql',import.meta.url),'utf8'));
 await db.exec(appended);
 expect((await adminState()).adminConnections[0]).toMatchObject({id:row.id,accountType:'real',server:'DerivSVG-Server',expiresAt:before.expiresAt,version:before.version});
 const job=(await poll()).jobs[0];expect(await report(job)).toEqual({accepted:true});
 for(const invalid of [{mode:'2'},{period:'5'},{commandVersion:String(job.version)},{login:Number(job.login)}])
  expect(await report(job,'active',invalid)).toEqual({accepted:false});
});
