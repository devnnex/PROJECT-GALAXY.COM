import { PGlite } from '@electric-sql/pglite';
import { readFileSync } from 'node:fs';
import { beforeAll,afterAll,it,expect } from 'vitest';
let db;
const owner='00000000-0000-4000-8000-000000000001',other='00000000-0000-4000-8000-000000000002',connection='00000000-0000-4000-8000-000000000003';
beforeAll(async()=>{
 db=new PGlite();await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
 create function auth.uid() returns uuid language sql as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 create function require_registered_member() returns uuid language plpgsql as $$begin if auth.uid() is null then raise exception 'ACCESS_DENIED';end if;return auth.uid();end;$$;
 create function is_galaxy_labs_admin() returns boolean language sql as $$select current_setting('test.admin',true)='yes'$$;
 create table galaxy_labs_connections(id uuid,user_id uuid,slot int,status text);
 insert into galaxy_labs_connections values('${connection}','${owner}',1,'active');`);
 const migration=readFileSync(new URL('../supabase/migrations/20261206020000_macro_news.sql',import.meta.url),'utf8');await db.exec(migration);await db.exec(migration);
 const policy=readFileSync(new URL('../supabase/migrations/20261206030000_macro_news_execution_policy.sql',import.meta.url),'utf8');await db.exec(policy);await db.exec(policy);
 await db.query(`select set_config('request.jwt.claim.sub',$1,false)`,[owner]);
},30000);
afterAll(()=>db?.close());
it('ingests events and scopes report evidence to the current connection owner',async()=>{
 const now=new Date().toISOString();const event={event_id:'US_CPI:2026-11',event_type:'US_CPI',country:'US',currency:'USD',scheduled_at_utc:now,last_verified_at:now,trading_allowed:true};
 const reports=[{target:'slot-1',connectionId:connection,asOf:Math.floor(Date.now()/1000),state:'BLOCKED'}, {target:'owner-real',connectionId:null,asOf:Math.floor(Date.now()/1000),state:'BLOCKED'}];
 await db.query('select ingest_macro_news($1::jsonb,$2::jsonb,$3::timestamptz)',[JSON.stringify([event]),JSON.stringify(reports),now]);
 const get=async()=> (await db.query('select get_macro_news() as data')).rows[0].data;
 expect((await get()).strategy).toMatchObject({maxDailyLoss:0,maxSpreadUSD:0,brokerMarginOnly:true});
 expect((await get()).strategy).not.toHaveProperty('riskComplete');
 expect((await get()).reports).toHaveLength(1);
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[other]);expect((await get()).reports).toHaveLength(0);expect((await get()).events).toHaveLength(1);
 await db.exec("select set_config('test.admin','yes',false)");expect((await get()).reports).toHaveLength(2);
 await db.exec("select set_config('test.admin','no',false);delete from galaxy_labs_connections;");expect((await get()).reports).toHaveLength(0);
});
it('blocks direct member writes, ingestion calls and FOMC trading permission',async()=>{
 await db.exec('set role authenticated');
 await expect(db.exec("select * from macro_news_runtime")).rejects.toThrow();
 await expect(db.exec("select ingest_macro_news('[]','[]',clock_timestamp())")).rejects.toThrow();
 await db.exec('reset role');
 const event={event_id:'FED:fixture',event_type:'US_FOMC',country:'US',currency:'USD',scheduled_at_utc:new Date().toISOString(),last_verified_at:new Date().toISOString(),trading_allowed:true};
 await expect(db.query('select ingest_macro_news($1::jsonb,$2::jsonb,clock_timestamp())',[JSON.stringify([event]),'[]'])).rejects.toThrow('INVALID_REQUEST');
});
