import {expect,it,vi} from 'vitest';
import {renderToStaticMarkup} from 'react-dom/server';
import {TradeManagementView} from '../src/components/TradeManagement';
import {prepareTradeStops,prepareManualStops} from '../runtime/galaxy-labs/prepare-build.mjs';
import {createMacroHandler,validateMacroSync} from '../supabase/functions/macro-news/handler.js';
const now=Date.now(),scope='00000000-0000-4000-8000-000000000001';
const fixture=()=>({scope,serverNow:new Date(now).toISOString(),asOf:new Date(now).toISOString(),fresh:true,canClose:false,canConfigure:true,revision:1,holdBreakEven:true,control:{version:1,ready:true,preferenceRevision:1,holdBreakEven:true,position:{ticket:'123',positionId:'456',kind:'traditional',net:1,inProfit:true}}});
const render=(data,admin=false)=>renderToStaticMarkup(<TradeManagementView snapshot={data} admin={admin} now={now}/>);
it('shows opt-in timing and confirmed versus pending settings, and never offers a member manual close',()=>{
 const data=fixture();expect(render(data)).toContain('Mantener break even hasta +20 USD');expect(render(data)).toContain('Protección +20 confirmada');expect(render(data)).not.toContain('Cerrar operación');
 data.control.preferenceRevision=0;expect(render(data)).toContain('esperando confirmación');
});
const v2=()=>({...fixture(),canOperate:true,canClose:true,workerOnline:true,autoPaused:false,control:{...fixture().control,version:2,position:null,requestedLot:.01,stopDistanceUSD:10,canBuy:true,canSell:true,autoPaused:false,accountEnabled:true,exposure:false,manualExposure:false,uncertain:false,automationState:'AUTO',lastVolume:0,lastTicket:'0',lastRequest:'',lastResult:''}});
it('shows fast owner-only buy/sell and pause controls without opening overlapping or unverified entries',()=>{
 const data=v2();const html=render(data,true);expect(html).toContain('Comprar XAUUSD');expect(html).toContain('Vender XAUUSD');expect(html).toContain('Pausar bot');
 expect(render(data)).not.toContain('Comprar XAUUSD');expect(render({...data,canOperate:false},true)).not.toContain('Comprar XAUUSD');
 expect(render({...data,workerOnline:false},true)).toMatch(/disabled=""[^>]*><svg[^]*?Comprar/);
 const paused={...data,autoPaused:true,control:{...data.control,autoPaused:true,automationState:'PAUSED'}};expect(render(paused,true)).toContain('Reanudar bot');
 const manual={...data,control:{...data.control,manualExposure:true,canBuy:false,canSell:false,automationState:'MANUAL'}};expect(render(manual,true)).toContain('automático espera');
});
it('extends stop management only for the wrapper-owned manual magic without touching other private functions',()=>{
 const source='before();\nvoid GestionarStops()\n{\nif((ulong)PositionGetInteger(POSITION_MAGIC)!=magicEA) continue;\n}\nafter();';
 expect(prepareManualStops(source)).toBe(source.replace('if((ulong)PositionGetInteger(POSITION_MAGIC)!=magicEA) continue;','if(!GalaxyManagedStopPosition()) continue;'));
 expect(()=>prepareManualStops('void Unsupported(){}')).toThrow();
});
it('validates native manual capabilities, receipts and attribution without retaining unexpected fields',()=>{
 const data=v2(),report={target:'slot-1',connectionId:scope,asOf:Math.floor(now/1000),mode:0,state:'SCHEDULED',reason:'TRADITIONAL_STRATEGY_AVAILABLE',brokerOffset:0,traditionalBlocked:false,simulation:false,ticket:'0',ask:null,bid:null,entry:null,identityKey:'a'.repeat(64),tradeControl:{...data.control,password:'discard'}};
 const sync=()=>({events:[],reports:[report],asOf:new Date(now).toISOString()});
 expect(validateMacroSync(sync(),now).reports[0].tradeControl).not.toHaveProperty('password');
 for(const changes of [{requestedLot:NaN},{canBuy:1},{lastResult:'FAKE'},{lastResult:'OPENED',lastVolume:0}]){
  const old=report.tradeControl;report.tradeControl={...old,...changes};expect(()=>validateMacroSync(sync(),now)).toThrow('INVALID_REQUEST');report.tradeControl=old;
 }
});
it('uses the member JWT for entry/pause and worker authentication for the fast bulk bridge',async()=>{
 const userRpc=vi.fn(async()=>v2()),adminRpc=vi.fn(async()=>({hot:true}));
 const handle=createMacroHandler({authenticate:async()=>({id:scope,status:'ACTIVE'}),userRpc,adminRpc,workerToken:()=> 'fixture-worker-token-long-enough',now:()=>now});
 const req=(body,headers={})=>new Request('https://fixture.invalid',{method:'POST',headers:{authorization:'Bearer own-token',...headers},body:JSON.stringify(body)});
 expect((await handle(req({action:'trade-entry',scope,side:'BUY',identityKey:'a'.repeat(64),requestId:scope,lotSize:99,userId:'forged'}))).status).toBe(202);
 expect(userRpc).toHaveBeenLastCalledWith('Bearer own-token','request_galaxy_manual_entry',{p_scope:scope,p_side:'BUY',p_identity_key:'a'.repeat(64),p_request_id:scope});
 expect((await handle(req({action:'trade-automation',scope,paused:true}))).status).toBe(202);
 expect(userRpc).toHaveBeenLastCalledWith('Bearer own-token','set_galaxy_automation_pause',{p_scope:scope,p_paused:true});
 expect((await handle(req({action:'trade-batch-status',scopes:[scope]}))).status).toBe(200);
 expect(userRpc).toHaveBeenLastCalledWith('Bearer own-token','get_galaxy_trade_controls',{p_scopes:[scope]});
 expect((await handle(req({action:'trade-sync',events:[],reports:[],asOf:new Date(now).toISOString()}))).status).toBe(401);
 expect(adminRpc).not.toHaveBeenCalled();
 expect((await handle(req({action:'trade-entry',scope,side:'BUY',identityKey:'a'.repeat(64),requestId:'invalid'}))).status).toBe(400);
});
it('requires admin permission and fresh positive position evidence to enable the close button',()=>{
 const data={...fixture(),canClose:true};expect(render(data,true)).toMatch(/<button type="button">Cerrar operación en profit/);
 for(const updates of [{fresh:false},{asOf:new Date(now-31000).toISOString()},{control:{...data.control,position:{...data.control.position,inProfit:false}}}])expect(render({...data,...updates},true)).toMatch(/<button type="button" disabled="">Cerrar operación en profit/);
 expect(render({...data,canClose:false},true)).not.toContain('Cerrar operación');
});
it('changes only the theoretical trailing price in the strict private adapter',()=>{
 const original='before;double teorico=compra ? MathMax(entrada,cierre-DistanciaTrailingUSD)\n : MathMin(entrada,cierre+DistanciaTrailingUSD);after;';
 expect(prepareTradeStops(original)).toBe('before;double teorico=GalaxyStopPrice(compra,entrada,cierre,avance);after;');
 expect(()=>prepareTradeStops('unsupported')).toThrow();expect(()=>prepareTradeStops(original+original)).toThrow();
});
it('routes member settings and owner close through the user JWT without forged user/ownership fields',async()=>{
 const userRpc=vi.fn(async()=>fixture()),adminRpc=vi.fn();
 const handle=createMacroHandler({authenticate:async()=>({id:scope,status:'ACTIVE'}),userRpc,adminRpc});
 const req=body=>new Request('https://fixture.invalid',{method:'POST',headers:{authorization:'Bearer own-token'},body:JSON.stringify(body)});
 expect((await handle(req({action:'trade-preference',scope,holdBreakEven:true,userId:'forged',canAdmin:true}))).status).toBe(202);
 expect(userRpc).toHaveBeenLastCalledWith('Bearer own-token','set_galaxy_trade_preference',{p_scope:scope,p_hold:true});
 expect((await handle(req({action:'trade-close',scope,ticket:'123',positionId:'456',identityKey:'a'.repeat(64)}))).status).toBe(202);
 expect(userRpc).toHaveBeenLastCalledWith('Bearer own-token','request_galaxy_profit_close',{p_scope:scope,p_ticket:'123',p_position_id:'456',p_identity_key:'a'.repeat(64)});
 expect(adminRpc).not.toHaveBeenCalled();
 for(const patch of [{scope:'../owner-real'},{ticket:'0'},{identityKey:'forged'}])expect((await handle(req({action:'trade-close',scope,ticket:'123',positionId:'456',identityKey:'a'.repeat(64),...patch}))).status).toBe(400);
});
