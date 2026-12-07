import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {beforeAll,beforeEach,afterAll,it,expect} from 'vitest';
let db;
const member='00000000-0000-4000-8000-000000000001',other='00000000-0000-4000-8000-000000000002',admin='00000000-0000-4000-8000-000000000003',connection='00000000-0000-4000-8000-000000000004';
const key='a'.repeat(64),q=(sql,args=[])=>db.query(sql,args),value=async(sql,args=[])=>Object.values((await q(sql,args)).rows[0])[0];
const who=id=>q("select set_config('test.user',$1,false)",[id]);
const proof=()=>({identityKey:key,tradeControl:{version:1,holdBreakEven:false,preferenceRevision:0,position:{ticket:'5001',positionId:'4001',net:4,inProfit:true,kind:'traditional'},lastRequest:'',lastResult:''}});
const snapshot=()=>value('select get_galaxy_trade_control($1)',[connection]);
const close=(ticket='5001',id='4001',identity=key)=>value('select request_galaxy_profit_close($1,$2,$3,$4)',[connection,ticket,id,identity]);
beforeAll(async()=>{
 db=new PGlite();await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
 create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.user',true),'')::uuid$$;
 create table auth.users(id uuid primary key,email text);create table profiles(id uuid primary key,status text,is_guest boolean default false);
 insert into auth.users values('${member}','member@example.invalid'),('${other}','forged-admin@example.invalid'),('${admin}','Elkin56ty@gmail.com');
 insert into profiles(id,status) select id,'ACTIVE' from auth.users;
 create function require_registered_member() returns uuid language plpgsql as $$begin if not exists(select 1 from profiles where id=auth.uid() and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED';end if;return auth.uid();end;$$;
 create function is_galaxy_labs_admin() returns boolean language sql security definer as $$select exists(select 1 from auth.users u join profiles p on p.id=u.id where u.id=auth.uid() and lower(u.email)='elkin56ty@gmail.com' and p.status='ACTIVE' and not p.is_guest)$$;
 create table galaxy_labs_connections(id uuid,user_id uuid,slot int,status text);`);
 for(const file of ['20261206020000_macro_news.sql','20261206050000_trade_management.sql'])await db.exec(readFileSync(new URL('../supabase/migrations/'+file,import.meta.url),'utf8'));
 await db.exec(readFileSync(new URL('../supabase/migrations/20261206050000_trade_management.sql',import.meta.url),'utf8'));
},30000);
afterAll(()=>db?.close());
beforeEach(async()=>{
 await db.exec('reset role;delete from galaxy_trade_close_requests;delete from galaxy_trade_preferences;delete from macro_news_runtime;delete from galaxy_labs_connections;');
 await q("insert into galaxy_labs_connections values($1,$2,1,'active')",[connection,member]);
 await q("insert into macro_news_runtime values('slot-1',$1,clock_timestamp(),$2)",[connection,proof()]);await who(member);
});
it('isolates member preferences and rejects owner-terminal access and forged admin close',async()=>{
 expect(await snapshot()).toMatchObject({canConfigure:true,canClose:false,holdBreakEven:false});
 await expect(close()).rejects.toThrow('ACCESS_DENIED');await who(other);
 await expect(snapshot()).rejects.toThrow('CONNECTION_NOT_FOUND');
 await expect(value("select get_galaxy_trade_control('owner-demo')")).rejects.toThrow('ACCESS_DENIED');
});
it('saves opt-in per account, reports desired versus actual revision and leaves repeated values stable',async()=>{
 const saved=await value('select set_galaxy_trade_preference($1,true)',[connection]);
 expect(saved).toMatchObject({holdBreakEven:true,revision:1,control:{holdBreakEven:false,preferenceRevision:0}});
 expect(await value('select set_galaxy_trade_preference($1,true)',[connection])).toMatchObject({revision:1});
 expect(await value('select set_galaxy_trade_preference($1,false)',[connection])).toMatchObject({revision:2,holdBreakEven:false});
 await who(admin);await expect(value('select set_galaxy_trade_preference($1,true)',[connection])).rejects.toThrow('ACCESS_DENIED');
});
it('can save the next protection preference while the old EA safely finishes its open position',async()=>{
 await q('update macro_news_runtime set payload=$1',[{identityKey:key,tradeControl:null}]);
 expect(await value('select set_galaxy_trade_preference($1,true)',[connection])).toMatchObject({holdBreakEven:true,revision:1,control:null});
 await who(admin);await expect(close()).rejects.toThrow('WORKER_OFFLINE');
});
it('allows only the verified Elkin identity to queue an exact profitable position, and prevents concurrent duplicates',async()=>{
 await who(admin);await expect(close('5002')).rejects.toThrow('POSITION_CHANGED');await expect(close('5001','4002')).rejects.toThrow('POSITION_CHANGED');await expect(close('5001','4001','b'.repeat(64))).rejects.toThrow('POSITION_CHANGED');
 expect(await close()).toMatchObject({command:{status:'PENDING'}});await expect(close()).rejects.toThrow('CLOSE_PENDING');
 const jobs=await value('select get_galaxy_trade_control_jobs()');expect(jobs[0]).toMatchObject({scope:connection,target:'slot-1',identityKey:key,command:{ticket:'5001',positionId:'4001'}});
});
it('blocks loss, zero, unverified cost and stale position snapshots',async()=>{
 await who(admin);
 for(const net of [-1,0,null]){const data=proof();data.tradeControl.position.net=net;data.tradeControl.position.inProfit=false;await q('update macro_news_runtime set payload=$1',[data]);await expect(close()).rejects.toThrow('NOT_IN_PROFIT');}
 await q("update macro_news_runtime set payload=$1,as_of=clock_timestamp()-interval '31 seconds'",[proof()]);await expect(close()).rejects.toThrow('WORKER_OFFLINE');
});
it('does not carry commands across a connection reassigned to the same physical slot',async()=>{
 await who(admin);await close();await q('update galaxy_labs_connections set id=$1',[other]);
 expect(await value('select get_galaxy_trade_control_jobs()')).toEqual([]);
});
it('only reports a completed close after matching EA acknowledgement and scopes owner commands separately',async()=>{
 await who(admin);const result=await close(),data=proof();data.tradeControl.lastRequest=result.command.id;data.tradeControl.lastResult='NOT_IN_PROFIT';
 await q('update macro_news_runtime set payload=$1',[data]);expect((await snapshot()).command.status).toBe('NOT_IN_PROFIT');
 await value('select get_galaxy_trade_control_jobs()');
 await q('update macro_news_runtime set payload=$1',[proof()]);
 expect((await snapshot()).command.status).toBe('NOT_IN_PROFIT');
 expect(await value("select get_galaxy_trade_control('owner-demo')")).toMatchObject({canClose:true,canConfigure:true,fresh:false});
});
it('denies direct table writes, member worker polling and anonymous RPC calls',async()=>{
 await db.exec('set role authenticated');await expect(db.exec('select * from galaxy_trade_close_requests')).rejects.toThrow('permission denied');
 await expect(db.exec('select get_galaxy_trade_control_jobs()')).rejects.toThrow('permission denied');
 await db.exec('set role anon');await expect(value('select get_galaxy_trade_control($1)',[connection])).rejects.toThrow('permission denied');
});
