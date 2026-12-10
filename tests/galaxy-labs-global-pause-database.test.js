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
 create table galaxy_labs_connections(id uuid,user_id uuid,slot int,status text,expires_at timestamptz,desired_state text default 'active',version bigint default 1,lease_token uuid,lease_until timestamptz,message_code text,updated_at timestamptz);`);
 for(const file of ['20261206020000_macro_news.sql','20261206050000_trade_management.sql'])await db.exec(readFileSync(new URL('../supabase/migrations/'+file,import.meta.url),'utf8'));
 await db.exec(readFileSync(new URL('../supabase/migrations/20261206050000_trade_management.sql',import.meta.url),'utf8'));
 const manual=readFileSync(new URL('../supabase/migrations/20261207010000_manual_trade_controls.sql',import.meta.url),'utf8');await db.exec(manual);await db.exec(manual);
 await db.exec(`alter table galaxy_labs_connections add column heartbeat jsonb,add column last_heartbeat_at timestamptz;
 create function get_galaxy_labs() returns jsonb language plpgsql security definer as $$begin perform require_registered_member();return jsonb_build_object('canAdmin',is_galaxy_labs_admin());end;$$;
 create function get_galaxy_labs_admin() returns jsonb language plpgsql security definer as $$begin if not is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED';end if;return get_galaxy_labs();end;$$;`);
 const global=readFileSync(new URL('../supabase/migrations/20261210020000_galaxy_labs_global_pause.sql',import.meta.url),'utf8');await db.exec(global);await db.exec(global);
},30000);
afterAll(()=>db?.close());
beforeEach(async()=>{
 await db.exec('reset role;update galaxy_labs_global_control set paused=false,revision=0;delete from galaxy_trade_close_requests;delete from galaxy_trade_preferences;delete from macro_news_runtime;delete from galaxy_labs_connections;');
 await q("insert into galaxy_labs_connections(id,user_id,slot,status) values($1,$2,1,'active')",[connection,member]);
 await db.exec('update galaxy_trade_control_runtime set worker_seen_at=null,hot_until=null');
 await q("insert into macro_news_runtime values('slot-1',$1,clock_timestamp(),$2)",[connection,proof()]);await who(member);
});

const requestId='00000000-0000-4000-8000-000000000010';
const nativeV2=()=>({identityKey:key,tradeControl:{...proof().tradeControl,version:2,ready:true,position:null,autoPaused:false,accountEnabled:true,manualExposure:false,uncertain:false,exposure:false,automationState:'AUTO',canBuy:true,canSell:true,requestedLot:.01,stopDistanceUSD:10,lastVolume:0,lastTicket:'0'}});
const readyV2=async()=>{await q('update macro_news_runtime set payload=$1,as_of=clock_timestamp()',[nativeV2()]);await who(admin);await value('select touch_galaxy_trade_control_worker()');};
const entry=(side='BUY',id=requestId)=>value('select request_galaxy_manual_entry($1,$2,$3,$4)',[connection,side,key,id]);

const globalState=async()=>{await who(admin);return (await value('select get_galaxy_labs_admin()')).globalControl;};
const change=(paused,revision)=>value('select admin_set_galaxy_labs_global_pause($1,$2)',[paused,revision]);
it('restricts the global control to Elkin and denies table/internal-helper access',async()=>{
 await expect(change(true,0)).rejects.toThrow('ACCESS_DENIED');await who(other);await expect(change(true,0)).rejects.toThrow('ACCESS_DENIED');
 await who(admin);await db.exec('set role authenticated');expect((await change(true,0)).globalControl.paused).toBe(true);
 await expect(db.exec('select * from galaxy_labs_global_control')).rejects.toThrow('permission denied');
 await expect(value('select galaxy_labs_global_pause_state()')).rejects.toThrow('permission denied');
 await db.exec('set role anon');await expect(change(false,1)).rejects.toThrow('permission denied');
});
it('pauses atomically, preserves protection preferences and rejects individual bypasses',async()=>{
 await readyV2();await who(member);await value('select set_galaxy_trade_preference($1,true)',[connection]);await who(admin);
 const result=await change(true,0);expect(result.globalControl).toMatchObject({paused:true,revision:1,total:1,confirmed:0,pending:1});
 expect(await value('select desired_state from galaxy_labs_connections')).toBe('paused');
 expect(await snapshot()).toMatchObject({globalPaused:true,autoPaused:true,holdBreakEven:true});
 expect((await value('select get_galaxy_trade_control_jobs()'))[0].autoPaused).toBe(true);
 await expect(value('select set_galaxy_automation_pause($1,false)',[connection])).rejects.toThrow('GLOBAL_PAUSED');
 await expect(db.exec("update galaxy_labs_connections set desired_state='active'")).rejects.toThrow('GLOBAL_PAUSED');
});
it('keeps pause across new enrollment and missing preferences without touching standalone owner controls',async()=>{
 await readyV2();await change(true,0);await q("insert into galaxy_labs_connections(id,user_id,slot,status) values($1,$2,2,'pending')",[other,other]);
 expect(await value('select desired_state from galaxy_labs_connections where id=$1',[other])).toBe('paused');
 expect(await value('select auto_paused from galaxy_trade_preferences where scope=$1',[other])).toBe(true);
 await db.exec('delete from galaxy_trade_preferences');expect((await value('select get_galaxy_trade_control_jobs()'))[0].autoPaused).toBe(true);
 await q("insert into macro_news_runtime values('owner-real',null,clock_timestamp(),$1)",[nativeV2()]);
 const owner=(await value('select get_galaxy_trade_control_jobs()')).find(row=>row.target==='owner-real');expect(owner.autoPaused).toBe(false);
});
it('resumes eligible accounts together while retaining expiration and disconnection restrictions',async()=>{
 await readyV2();await q("insert into galaxy_labs_connections(id,user_id,slot,status,desired_state,expires_at) values($1,$1,2,'paused','paused',clock_timestamp()-interval '1 hour')",[other]);
 await change(true,0);await change(false,1);
 expect((await globalState()).paused).toBe(false);expect(await value('select desired_state from galaxy_labs_connections where id=$1',[connection])).toBe('active');
 expect(await value('select auto_paused from galaxy_trade_preferences where scope=$1',[connection])).toBe(false);
 expect(await value('select desired_state from galaxy_labs_connections where id=$1',[other])).toBe('paused');
 expect((await globalState()).excluded).toBe(1);
});
it('makes retries idempotent and rejects stale requests that would reverse a newer decision',async()=>{
 await who(admin);await change(true,0);await change(true,0);expect((await globalState()).revision).toBe(1);
 await expect(change(false,0)).rejects.toThrow('STATE_CHANGED');await change(false,1);
 await expect(change(true,0)).rejects.toThrow('STATE_CHANGED');expect((await globalState()).paused).toBe(false);
});
it('counts only fresh matching native acknowledgements and treats missing terminals as pending',async()=>{
 await readyV2();await change(true,0);const revision=await value('select revision from galaxy_trade_preferences where scope=$1',[connection]);
 const version=await value('select version from galaxy_labs_connections where id=$1',[connection]);
 await q('update galaxy_labs_connections set heartbeat=$1,last_heartbeat_at=clock_timestamp()',[{commandVersion:version,entryEnabled:false}]);
 const data=nativeV2();Object.assign(data.tradeControl,{autoPaused:true,preferenceRevision:revision});
 await q('update macro_news_runtime set payload=$1,as_of=clock_timestamp()',[data]);expect((await globalState()).confirmed).toBe(1);
 await db.exec("update macro_news_runtime set as_of=clock_timestamp()-interval '11 seconds'");expect((await globalState()).pending).toBe(1);
});
