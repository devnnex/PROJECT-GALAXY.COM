import {expect,it,vi} from 'vitest';
import {renderToStaticMarkup} from 'react-dom/server';
import {TradeManagementView} from '../src/components/TradeManagement';
import {prepareTradeStops} from '../runtime/galaxy-labs/prepare-build.mjs';
import {createMacroHandler} from '../supabase/functions/macro-news/handler.js';
const now=Date.now(),scope='00000000-0000-4000-8000-000000000001';
const fixture=()=>({scope,serverNow:new Date(now).toISOString(),asOf:new Date(now).toISOString(),fresh:true,canClose:false,canConfigure:true,revision:1,holdBreakEven:true,control:{version:1,ready:true,preferenceRevision:1,holdBreakEven:true,position:{ticket:'123',positionId:'456',kind:'traditional',net:1,inProfit:true}}});
const render=(data,admin=false)=>renderToStaticMarkup(<TradeManagementView snapshot={data} admin={admin} now={now}/>);
it('shows opt-in timing and confirmed versus pending settings, and never offers a member manual close',()=>{
 const data=fixture();expect(render(data)).toContain('Mantener break even hasta +20 USD');expect(render(data)).toContain('Protección +20 confirmada');expect(render(data)).not.toContain('Cerrar operación');
 data.control.preferenceRevision=0;expect(render(data)).toContain('esperando confirmación');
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
