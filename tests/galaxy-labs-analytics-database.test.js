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
 for(const name of ['20261203010000_galaxy_labs.sql','20261203020000_galaxy_labs_admin_real.sql','20261203030000_galaxy_labs_analytics.sql','20261203040000_galaxy_labs_member_analytics.sql','20261210010000_galaxy_labs_account_analytics.sql']){
  const migration=readFileSync(new URL('../supabase/migrations/'+name,import.meta.url),'utf8');await db.exec(migration);await db.exec(migration);
 }
 await db.exec("insert into galaxy_labs_protected_accounts(login) values('700001'),('700002')");
},30000);
beforeEach(async()=>{
 await db.exec(`reset role;truncate galaxy_labs_connections,galaxy_labs_attempts;truncate galaxy_labs_analytics_accounts cascade;truncate notifications cascade;
 update profiles set status='ACTIVE',is_guest=false;update auth.users set email='Elkin56TY@GMAIL.COM' where id='${admin}';`);
 await who(member);await poll();
});
afterAll(async()=>db?.close());

it('replaces legacy bot totals with recalculated account totals and prevents scope downgrade',async()=>{
 await reserve();const job=(await poll()).jobs[0];await report(job);
 const legacy=metrics(job);expect(await ingest(job,legacy)).toEqual({accepted:true});
 const revised={...basic(),netProfit:75,grossProfit:110};
 const accountWide={...legacy,...revised,schemaVersion:2,asOf:legacy.asOf+1,daily:[{date:legacy.daily[0].date,...revised}]};
 expect(await ingest(job,accountWide)).toEqual({accepted:true});
 await who(admin);const updated=(await analytics()).accounts[0];
 expect(updated.metrics.schemaVersion).toBe(2);expect(updated.metrics.netProfit).toBe(75);expect(updated.daily[0].netProfit).toBe(75);
 await who(member);expect((await value('select get_my_galaxy_labs_analytics(30) result')).accounts[0].metrics.schemaVersion).toBe(2);
 expect(await ingest(job,{...legacy,asOf:legacy.asOf+2})).toEqual({accepted:false});
 for(const schemaVersion of [0,3,'2',null])expect(await ingest(job,{...accountWide,asOf:legacy.asOf+3,schemaVersion})).toEqual({accepted:false});
});

it('lets each registered member read only their own current and archived statistics',async()=>{
 await reserve();await reserve(other,'100002');
 const jobs=(await poll()).jobs;
 for(const job of jobs){await report(job);expect(await ingest(job)).toEqual({accepted:true});}
 const mine=()=>value('select get_my_galaxy_labs_analytics(30) result');
 await who(member);let own=await mine();
 expect(own).toMatchObject({canAdmin:false,canViewOwn:true,userId:member});
 expect(own.accounts).toHaveLength(1);expect(own.accounts[0]).toMatchObject({userId:member,login:'100001'});
 expect(JSON.stringify(own)).not.toContain('100002');
 await expect(analytics()).rejects.toThrow('ACCESS_DENIED');
 await who(other);own=await mine();expect(own.accounts).toHaveLength(1);expect(own.accounts[0].login).toBe('100002');
 await who(admin);expect((await mine()).accounts).toHaveLength(0);expect((await analytics()).accounts).toHaveLength(2);
 await who(member);const row=jobs.find(job=>job.login==='100001');
 await value("select request_galaxy_lab_action($1,'disconnect') result",[row.id]);
 const removed=(await poll()).jobs.find(job=>job.id===row.id);expect(await report(removed,'disconnected')).toEqual({accepted:true});
 own=await mine();expect(own.accounts[0].disconnectedAt).toBeTruthy();expect(own.accounts[0].metrics.netProfit).toBe(65);
 expect(JSON.stringify(own)).not.toMatch(/encrypted_password|leaseToken|100002/);
});

it('denies member analytics to anonymous, suspended and guest identities without granting table access',async()=>{
 const mine=()=>value('select get_my_galaxy_labs_analytics(30) result');
 await who(null);await expect(mine()).rejects.toThrow('ACCESS_DENIED');
 await who(member);await q("update profiles set status='SUSPENDED' where id=$1",[member]);await expect(mine()).rejects.toThrow('ACCESS_DENIED');
 await q("update profiles set status='ACTIVE',is_guest=true where id=$1",[member]);await expect(mine()).rejects.toThrow('ACCESS_DENIED');
 await q("update profiles set is_guest=false where id=$1",[member]);await db.exec('set role authenticated');
 expect((await mine()).canViewOwn).toBe(true);
 await expect(q('select * from galaxy_labs_analytics_accounts')).rejects.toThrow(/permission denied/);
 await db.exec('reset role;set role anon');await expect(mine()).rejects.toThrow(/permission denied/);
});

it('reserves one physical slot immediately and notifies only after the first verified active proof',async()=>{
 await reserve();
 expect(await value('select get_galaxy_labs() result')).toMatchObject({available:1,occupied:1});
 expect((await q('select count(*) n from notifications')).rows[0].n).toBe(0);
 const job=(await poll()).jobs[0];expect(job.createdAt).toBeTruthy();
 expect(await report(job)).toEqual({accepted:true});expect(await report(job)).toEqual({accepted:true});
 const rows=(await q('select * from notifications')).rows;
 expect(rows).toHaveLength(1);expect(rows[0]).toMatchObject({user_id:admin,actor_id:member,type:'GALAXY_LABS_CONNECTED',resource_type:'GalaxyLabs',resource_id:job.id});
 expect(rows[0].body).toContain('Cupos disponibles: 1 de 2');expect((await q('select count(*) n from push_delivery_jobs')).rows[0].n).toBe(1);
 await q('delete from notifications');await report(job);
 expect((await q('select count(*) n from notifications')).rows[0].n).toBe(0);
});

it('never announces invalid proof or pending preparation as connected',async()=>{
 await reserve();const job=(await poll()).jobs[0];
 const invalid={...proof(job),login:'999999'};
 expect(await value('select report_galaxy_lab($1,$2,$3,$4,$5,$6,false) result',[job.id,job.version,job.leaseToken,'active','ACTIVE',invalid])).toEqual({accepted:false});
 await value('select report_galaxy_lab($1,$2,$3,$4,$5,$6,false) result',[job.id,job.version,job.leaseToken,'provisioning','PROVISIONING',proof(job)]);
 expect((await q('select count(*) n from notifications')).rows[0].n).toBe(0);
});

it('retains exact currency-scoped metrics and an archive after physical disconnection',async()=>{
 await reserve();const job=(await poll()).jobs[0];await report(job);const data=metrics(job);
 expect(await ingest(job,data)).toEqual({accepted:true});await who(admin);
 const row=(await analytics()).accounts[0];expect(row.metrics).toEqual({...data,daily:undefined});
 expect(row.daily).toEqual(data.daily);expect(row).toMatchObject({connectionId:job.id,login:'100001',accountType:'demo'});
 expect(JSON.stringify(row)).not.toMatch(/encryptedPassword|encrypted_password|leaseToken|lease_token/);
 await who(member);await value("select request_galaxy_lab_action($1,'disconnect') result",[job.id]);
 const disconnected=(await poll()).jobs[0];
 expect(await ingest(disconnected,data,{...proof(disconnected),entryEnabled:true})).toEqual({accepted:false});
 expect(await ingest(disconnected,data,proof(disconnected))).toEqual({accepted:true});
 expect(await report(disconnected,'disconnected')).toEqual({accepted:true});
 await who(admin);const archived=(await analytics()).accounts[0];expect(archived.disconnectedAt).toBeTruthy();expect(archived.metrics.netProfit).toBe(65);
 expect(archived.events.some(event=>event.kind==='requested_disconnect')).toBe(true);expect(archived.events.some(event=>event.kind==='disconnected')).toBe(true);
});

it('makes telemetry retries idempotent and rejects old, conflicting, stale or misattributed samples',async()=>{
 await reserve();const job=(await poll()).jobs[0];const data=metrics(job);
 expect(await ingest(job,data)).toEqual({accepted:true});expect(await ingest(job,data)).toEqual({accepted:true});
 expect(await ingest(job,{...data,balance:1200})).toEqual({accepted:false});
 for(const mutation of [{asOf:data.asOf-100},{asOf:data.asOf+20},{since:data.since-1},{netProfit:999},{grossLoss:-20},{winningTrades:2},
  {daily:[...data.daily,...data.daily]},{daily:[{...data.daily[0],date:'2026-02-30'}]},{daily:[{...data.daily[0],date:'2000-01-01'}]},
  {currency:'<svg>'},{currencyDigits:20},{excludedMixedPositions:-1},{equity:'1000'}])expect(await ingest(job,{...data,...mutation})).toEqual({accepted:false});
 expect(await ingest(job,{...data,schemaVersion:'1'})).toEqual({accepted:false});
 expect(await ingest(job,{...data,asOf:data.asOf+1,currency:'EUR'})).toEqual({accepted:false});
 for(const mutation of [{login:'999999'},{server:'DerivSVG-Server'},{mode:2},{period:1},{initialized:false},{connected:false},{commandVersion:999}])
  expect(await ingest(job,data,{...proof(job),...mutation})).toEqual({accepted:false});
 await value("select request_galaxy_lab_action($1,'pause') result",[job.id]);expect(await ingest(job,data)).toEqual({accepted:false});
 expect((await q('select count(*) n from galaxy_labs_analytics_daily')).rows[0].n).toBe(1);
});

it('keeps Analytics and raw telemetry private to the exact active owner identity',async()=>{
 await reserve();await who(other);await expect(analytics()).rejects.toThrow('ACCESS_DENIED');
 await who(admin);expect((await analytics()).canAdmin).toBe(true);
 await q("update profiles set status='SUSPENDED' where id=$1",[admin]);await expect(analytics()).rejects.toThrow('ACCESS_DENIED');
 await q("update profiles set status='ACTIVE',is_guest=true where id=$1",[admin]);await expect(analytics()).rejects.toThrow('ACCESS_DENIED');
 await q("update profiles set is_guest=false where id=$1",[admin]);await q("update auth.users set email='attacker@example.test' where id=$1",[admin]);await expect(analytics()).rejects.toThrow('ACCESS_DENIED');
 await db.exec('set role authenticated');
 await expect(q('select * from galaxy_labs_analytics_accounts')).rejects.toThrow(/permission denied/);
 await expect(value('select ingest_galaxy_lab_analytics(null,null,null,null,null) result')).rejects.toThrow(/permission denied/);
});

it('does not invent active time across gaps and exposes pauses plus requested-action chronology',async()=>{
 await reserve();const job=(await poll()).jobs[0];await report(job);
 await q("update galaxy_labs_analytics_accounts set created_at=clock_timestamp()-interval '2 hours' where connection_id=$1",[job.id]);
 await q('delete from galaxy_labs_analytics_activity where connection_id=$1',[job.id]);
 await q("insert into galaxy_labs_analytics_activity(connection_id,state,started_at,last_seen_at,ended_at) values($1,'active',clock_timestamp()-interval '1 hour',clock_timestamp()-interval '55 minutes',clock_timestamp()-interval '55 minutes'),($1,'paused',clock_timestamp()-interval '20 minutes',clock_timestamp()-interval '15 minutes',clock_timestamp()-interval '15 minutes')",[job.id]);
 await value("select request_galaxy_lab_action($1,'pause') result",[job.id]);
 const paused=(await poll()).jobs[0];await report(paused,'paused');await who(admin);
 const row=(await analytics()).accounts[0];expect(row.activeSeconds).toBeCloseTo(300,0);expect(row.pausedSeconds).toBeGreaterThanOrEqual(300);
 expect(row.unobservedSeconds).toBeGreaterThan(6500);expect(row.activity).toHaveLength(3);
 expect(row.events.some(event=>event.kind==='requested_pause')).toBe(true);expect(row.events.some(event=>event.kind==='verified'&&event.state==='paused')).toBe(true);
 for(const days of [7,30,90,0])expect((await analytics(days)).periodDays).toBe(days);
 await expect(analytics(8)).rejects.toThrow('INVALID_REQUEST');
});
