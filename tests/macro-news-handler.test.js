import { expect, it, vi } from 'vitest';
import { webcrypto } from 'node:crypto';
import { createMacroHandler, validateMacroSync } from '../supabase/functions/macro-news/handler.js';
const now=Date.parse('2026-12-06T18:00:00Z');
const secret='macro-worker-fixture-secret-long-enough';
const member={id:'00000000-0000-4000-8000-000000000001',status:'ACTIVE'};
const event={event_id:'US_CPI:2026-11',event_group_id:'US_CPI:2026-11',event_type:'US_CPI',event_name:'Consumer Price Index',country:'US',currency:'USD',source_url:'https://www.bls.gov/schedule/news_release/cpi.htm',scheduled_at_utc:'2026-12-10T13:30:00Z',last_verified_at:new Date(now).toISOString(),trading_allowed:true,verification_status:'VERIFIED',actual_value:null,forecast_value:null};
const body=()=>({action:'sync',asOf:new Date(now).toISOString(),events:[event],reports:[]});
const request=(data,headers={})=>new Request('https://galaxy.test/macro',{method:'POST',headers:{origin:'https://devnnex.github.io',authorization:'Bearer member',...headers},body:JSON.stringify(data)});
function harness(extra={}){const deps={authenticate:vi.fn(async()=>member),userRpc:vi.fn(async()=>({events:[],reports:[]})),adminRpc:vi.fn(async()=>({ok:true})),workerToken:()=>secret,crypto:webcrypto,now:()=>now,...extra};return {...deps,handle:createMacroHandler(deps)};}

it('requires worker authentication before ingestion, never trusts a member token',async()=>{
 const h=harness();expect((await h.handle(request(body()))).status).toBe(401);expect(h.adminRpc).not.toHaveBeenCalled();
 expect((await h.handle(request(body(),{'x-galaxy-labs-worker':secret}))).status).toBe(200);
 expect(h.adminRpc.mock.calls[0][0]).toBe('ingest_macro_news');
});
it('exposes only authorized member read context and no client execution action',async()=>{
 const h=harness();expect((await h.handle(request({action:'status'}))).status).toBe(200);
 expect(h.userRpc).toHaveBeenCalledWith('Bearer member','get_macro_news',{});
 expect((await h.handle(request({action:'buy-stop'}))).status).toBe(400);
 expect(h.adminRpc).not.toHaveBeenCalled();
 for(const profile of [null,{...member,isGuest:true},{...member,status:'SUSPENDED'}])expect((await harness({authenticate:async()=>profile}).handle(request({action:'status'}))).status).toBe(403);
});
it('rejects FOMC as a trading authority, invented data, unofficial links and future verification',()=>{
 for(const patch of [{event_type:'US_FOMC'},{event_type:'US_PCE'},{country:'UK'},{forecast_value:1},{actual_value:0},{source_url:'https://www.bls.gov.evil.test/schedule/'},{source_url:'http://www.bls.gov/schedule/'},{last_verified_at:'2027-01-01T00:00:00Z'},{scheduled_at_utc:'invalid'},{verification_status:'DISPUTED'}])expect(()=>validateMacroSync({...body(),events:[{...event,...patch}]},now)).toThrow();
 expect(()=>validateMacroSync({...body(),events:[event,event]},now)).toThrow();
 expect(()=>validateMacroSync({...body(),asOf:'invalid'},now)).toThrow();
 expect(()=>validateMacroSync({...body(),asOf:'2026-12-06T17:00:00Z'},now)).toThrow();
});
it('drops credentials and logins from transport and sanitizes server errors',async()=>{
 const result=validateMacroSync({...body(),events:[{...event,password:'secret',login:'123'}]},now);
 expect(JSON.stringify(result)).not.toContain('secret');expect(result.events[0]).not.toHaveProperty('login');
 const h=harness({userRpc:async()=>{throw Error('private credential');}});const response=await h.handle(request({action:'status'}));
 expect(response.status).toBe(503);expect(await response.text()).not.toContain('credential');
 expect((await h.handle(request({}, {origin:'https://evil.test'}))).status).toBe(403);
 expect((await h.handle(new Request('https://galaxy.test'))).status).toBe(405);
});

it('relays only fixed official resources for authenticated workers',async()=>{
 const fetcher=vi.fn(async()=>new Response('BEGIN:VCALENDAR\nEND:VCALENDAR'));
 const h=harness({fetcher});
 expect((await h.handle(request({action:'official-source',source:'ics'}))).status).toBe(401);
 expect(fetcher).not.toHaveBeenCalled();
 expect((await h.handle(request({action:'official-source',source:'http://localhost/private'},{'x-galaxy-labs-worker':secret}))).status).toBe(400);
 const response=await h.handle(request({action:'official-source',source:'ics'},{'x-galaxy-labs-worker':secret}));
 expect(response.status).toBe(200);expect((await response.json()).sourceUrl).toBe('https://www.bls.gov/schedule/news_release/bls.ics');
 expect(fetcher.mock.calls[0][1].redirect).toBe('error');
});

it('publishes actual account policy without treating an unset SL as unknown risk approval',()=>{
 const report={target:'slot-1',connectionId:member.id,asOf:now/1000,mode:0,state:'SCHEDULED',reason:'TRADITIONAL_STRATEGY_AVAILABLE',brokerOffset:7200,traditionalBlocked:false,simulation:true,ticket:'0',ask:null,bid:null,entry:null,
  policy:{takeProfitNFPUSD:30,takeProfitCPIUSD:15,takeProfitPPIUSD:15,stopLossUSD:0,pendingExpirySeconds:120,riskConfigured:false,password:'never-publish'}};
 const result=validateMacroSync({...body(),reports:[report]},now);
 expect(result.reports[0].policy).toEqual({takeProfitNFPUSD:30,takeProfitCPIUSD:15,takeProfitPPIUSD:15,stopLossUSD:0,pendingExpirySeconds:120,riskConfigured:false});
 expect(()=>validateMacroSync({...body(),reports:[{...report,policy:{...report.policy,stopLossUSD:-1}}]},now)).toThrow();
});

it('accepts approved disabled caps and scoped broker/capital evidence without secrets',()=>{
 const report={target:'slot-1',connectionId:member.id,asOf:now/1000,mode:2,state:'SCHEDULED',reason:'TRADITIONAL_STRATEGY_AVAILABLE',brokerOffset:7200,traditionalBlocked:false,simulation:false,ticket:'0',ask:null,bid:null,entry:null,
  policy:{takeProfitNFPUSD:30,takeProfitCPIUSD:15,takeProfitPPIUSD:15,stopLossUSD:0,pendingExpirySeconds:120,riskConfigured:true,maxSpreadUSD:0,maxDailyLoss:0,capitalLossPercent:44/49*100,brokerMarginOnly:true,tradingEnabled:true,demoOnly:false},
  account:{currency:'USD',equity:49,margin:0,freeMargin:49,stopOutMode:0,stopOutLevel:50,marginCallLevel:100,login:'must-not-leak'},
  capitalProtection:{capitalReference:49,lossLimit:44,currency:'USD',triggered:false,password:'must-not-leak'}};
 const accepted=validateMacroSync({...body(),reports:[report]},now).reports[0];
 expect(accepted.policy.maxDailyLoss).toBe(0);expect(accepted.simulation).toBe(false);
 expect(accepted.capitalProtection.lossLimit).toBe(44);expect(JSON.stringify(accepted)).not.toContain('must-not-leak');
 for(const patch of [{maxSpreadUSD:-1},{maxDailyLoss:Infinity},{capitalLossPercent:100}])
  expect(()=>validateMacroSync({...body(),reports:[{...report,policy:{...report.policy,...patch}}]},now)).toThrow();
 expect(()=>validateMacroSync({...body(),reports:[{...report,capitalProtection:{...report.capitalProtection,lossLimit:49}}]},now)).toThrow();
});
