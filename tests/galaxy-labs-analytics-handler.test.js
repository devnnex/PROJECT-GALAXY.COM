import { webcrypto } from 'node:crypto';
import { expect,it,vi } from 'vitest';
import { createLabsHandler } from '../supabase/functions/galaxy-labs/handler.js';
import { validateAnalyticsInput,validateMemberInput,validateWorkerInput } from '../supabase/functions/galaxy-labs/protocol.js';

const id='00000000-0000-4000-8000-000000000001';
const secret='worker-private-fixture-secret-at-least32chars';
const stats={netProfit:65,grossProfit:100,grossLoss:20,commission:-10,swap:-3,fees:-2,closedTrades:2,winningTrades:1,losingTrades:1,breakevenTrades:0};
const metrics=()=>({schemaVersion:1,asOf:1800000000,since:1799999900,currency:'USD',currencyDigits:2,dayBasis:'broker',serverUtcOffsetSeconds:0,
 balance:1065,equity:1070,floatingBot:5,excludedMixedPositions:0,...stats,daily:[{date:'2027-01-15',...stats}]});
const heartbeat=()=>({login:'100001',server:'Deriv-Demo',mode:0,symbol:'XAUUSD',period:5,commandVersion:1,positions:0,orders:0,
 initialized:true,connected:true,terminalTradeAllowed:true,mqlTradeAllowed:true,accountTradeAllowed:true,accountExpertAllowed:true,entryEnabled:true});
const request=(body,worker=false)=>new Request('https://galaxy.test/labs',{method:'POST',headers:{origin:'https://devnnex.github.io',authorization:'Bearer member',...(worker?{'x-galaxy-labs-worker':secret}:{})},body:JSON.stringify(body)});
function harness(){
 const deps={authenticate:vi.fn(async()=>({id,status:'ACTIVE',isGuest:false})),userRpc:vi.fn(async()=>({canAdmin:true,accounts:[]})),adminRpc:vi.fn(async()=>({accepted:true})),workerToken:()=>secret,crypto:webcrypto};
 return {...deps,handler:createLabsHandler(deps)};
}

it('routes member analytics through its JWT without accepting a target user or connection',async()=>{
 const h=harness();
 expect((await h.handler(request({action:'my-analytics',periodDays:7,userId:'someone-else',connectionId:id}))).status).toBe(200);
 expect(h.userRpc).toHaveBeenCalledExactlyOnceWith('Bearer member','get_my_galaxy_labs_analytics',{p_period_days:7});
 expect(h.adminRpc).not.toHaveBeenCalled();
 for(const periodDays of [0,7,30,90])expect(validateMemberInput({action:'my-analytics',periodDays})).toEqual({action:'my-analytics',periodDays});
 for(const periodDays of ['30',365,-1,null])expect(()=>validateMemberInput({action:'my-analytics',periodDays})).toThrow('INVALID_REQUEST');
});

it('forwards Analytics reads through the authenticated member JWT and bounds supported ranges',async()=>{
 const h=harness();
 const response=await h.handler(request({action:'admin-analytics',periodDays:7,userId:'spoofed'}));
 expect(response.status).toBe(200);expect(h.userRpc).toHaveBeenCalledWith('Bearer member','get_galaxy_labs_analytics',{p_period_days:7});expect(h.adminRpc).not.toHaveBeenCalled();
 for(const periodDays of [0,7,30,90])expect(validateMemberInput({action:'admin-analytics',periodDays})).toEqual({action:'admin-analytics',periodDays});
 expect(validateMemberInput({action:'admin-analytics'})).toEqual({action:'admin-analytics',periodDays:30});
 for(const periodDays of [-1,1,8,365,'30',null,Infinity])expect(()=>validateMemberInput({action:'admin-analytics',periodDays})).toThrow('INVALID_REQUEST');
});

it('requires worker authentication and forwards only the agreed telemetry projection',async()=>{
 const h=harness();
 const body={action:'worker-analytics',id,version:1,leaseToken:id,heartbeat:{...heartbeat(),password:'must-not-forward'},analytics:{...metrics(),password:'must-not-forward',daily:[{...metrics().daily[0],secret:'never-forward'}]},password:'must-not-forward'};
 expect((await h.handler(request(body))).status).toBe(401);
 expect((await h.handler(request(body,true))).status).toBe(200);
 expect(h.adminRpc).toHaveBeenLastCalledWith('ingest_galaxy_lab_analytics',{p_id:id,p_version:1,p_lease_token:id,p_heartbeat:heartbeat(),p_analytics:metrics()});
 expect(JSON.stringify(h.adminRpc.mock.calls)).not.toContain('must-not-forward');expect(JSON.stringify(h.adminRpc.mock.calls)).not.toContain('never-forward');
 expect(h.authenticate).not.toHaveBeenCalled();
});

it('accepts a 92-day bounded report without relaxing the normal credential body limit',async()=>{
 const h=harness(),data=metrics();
 data.daily=Array.from({length:92},(_,index)=>({date:new Date(Date.UTC(2026,0,1+index)).toISOString().slice(0,10),...stats}));
 const body={action:'worker-analytics',id,version:1,leaseToken:id,heartbeat:heartbeat(),analytics:data};
 expect(JSON.stringify(body).length).toBeGreaterThan(8192);expect((await h.handler(request(body,true))).status).toBe(200);
 expect((await h.handler(request({action:'connect',password:'x'.repeat(10000)}))).status).toBe(413);
 expect((await h.handler(request({...body,untrusted:'x'.repeat(150000)},true))).status).toBe(413);
});

it('preserves account-wide scope through authenticated worker validation without accepting unknown versions',()=>{
 expect(validateAnalyticsInput({...metrics(),schemaVersion:2}).schemaVersion).toBe(2);
 for(const schemaVersion of [0,3,'2',true,null])expect(()=>validateAnalyticsInput({...metrics(),schemaVersion})).toThrow('INVALID_REQUEST');
});

it('rejects nonfinite amounts, broken conservation, duplicate/impossible days, modes and unbounded arrays',()=>{
 for(const change of [{netProfit:NaN},{grossLoss:-1},{commission:Infinity},{balance:1e13},{closedTrades:2.5},{winningTrades:2},
  {currency:'USD<script>'},{currencyDigits:9},{excludedMixedPositions:-1},{since:1800000001},{schemaVersion:'1'},{dayBasis:'UTC'},
  {daily:[metrics().daily[0],metrics().daily[0]]},{daily:[{...metrics().daily[0],date:'2026-02-30'}]},
  {daily:Array.from({length:93},()=>metrics().daily[0])}])expect(()=>validateAnalyticsInput({...metrics(),...change})).toThrow('INVALID_REQUEST');
 const body={action:'worker-analytics',id,version:1,leaseToken:id,heartbeat:heartbeat(),analytics:metrics()};
 expect(()=>validateWorkerInput({...body,heartbeat:null})).toThrow('INVALID_REQUEST');
 expect(()=>validateWorkerInput({...body,heartbeat:{...heartbeat(),initialized:'true'}})).toThrow('INVALID_REQUEST');
 expect(()=>validateWorkerInput({...body,version:0})).toThrow('INVALID_REQUEST');
});
