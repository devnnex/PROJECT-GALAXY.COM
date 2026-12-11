import {expect,it,vi} from 'vitest';
import {renderToStaticMarkup} from 'react-dom/server';
vi.mock('../src/services/supabase',()=>({supabase:{}}));
import {LabsConnectionCard} from '../src/components/GalaxyLabs';
import LabsFleetDesk from '../src/components/LabsFleetDesk';
const now=Date.now(),own='00000000-0000-4000-8000-000000000001';
const connection={id:own,userId:'member',login:'12345',accountType:'real',status:'active',desiredState:'active',lastHeartbeatAt:new Date(now).toISOString(),strategyId:'liquidity_sweep',strategyRevision:2,activeStrategyId:'ranges',activeStrategyRevision:1,strategySupported:true,strategyStatus:'waiting_exposure'};
const state={capacity:2,occupied:1,available:1,workerOnline:true,connection};
const detail=(row=connection,extra={})=>renderToStaticMarkup(<LabsConnectionCard state={{...state,connection:row}} accountKey="member" now={now} {...extra}/>);
it('makes automatic strategy selection visible in connected account detail, preserving manual controls',()=>{
 const html=detail();expect(html).toContain('Estrategia automática');expect(html).toContain('Liquidity Sweep');expect(html).toContain('Runner adaptativo');expect(html).toContain('type="radio"');
 expect(html).toContain('Esperando a quedar sin exposición');expect(html).toContain('Solicitada:');expect(html).toContain('Confirmada:');expect(html).not.toContain('Estrategia aplicada');
 expect(html).toContain('10 unidades de precio');expect(html).toContain('pérdida máxima de USD10');
});
it('keeps choices visible for legacy EAs and disables applying without fresh compatibility',()=>{
 const html=detail({...connection,strategySupported:false});expect(html).toContain('Actualización del EA pendiente');expect(html).toContain('Liquidity Sweep');expect(html).toMatch(/<button[^>]*disabled=""[^>]*>Guardar estrategia/);
 expect(detail({...connection,lastHeartbeatAt:new Date(now-31_000).toISOString()})).toContain('Sin confirmación reciente');
});
it('claims an applied strategy only when native ID and revision match the request',()=>{
 const confirmed={...connection,strategyStatus:'active',activeStrategyId:'liquidity_sweep',activeStrategyRevision:2};
 expect(detail(confirmed)).toContain('Estrategia aplicada');
 for(const update of [{activeStrategyRevision:1},{activeStrategyId:'ranges'},{strategyStatus:'pending'},{strategyStatus:'model_invalid'}])expect(detail({...confirmed,...update})).not.toContain('Estrategia aplicada');
 expect(detail({...confirmed,strategyStatus:'model_invalid'})).toContain('Modelo inválido');
});
it('does not offer automatic strategy controls on a foreign account',()=>{
 expect(detail({...connection,userId:'someone-else'})).not.toContain('Estrategia automática');
 const html=renderToStaticMarkup(<LabsFleetDesk user={{id:'member'}} connections={[connection,{...connection,id:'foreign',userId:'someone-else',login:'99999'}]}/>);
 expect(html).toContain('Estrategia automática');expect(html).not.toContain('99999');
});
it('shows technical score with snapshot, reasons, account currency loss and collecting evidence',async()=>{
 const {default:Selector}=await import('../src/components/LabsStrategySelector');
 const signal={id:'signal-1',at:new Date(now).toISOString(),side:'BUY',setup:'sweep',state:'blocked',quality:82,components:{wick:90},entry:2600,sl:2592,tp:2610,slDistance:8,tpDistance:10,estimatedLoss:12.4,currency:'EUR',reason:'SPREAD_TOO_HIGH',modelVersion:null};
 const html=renderToStaticMarkup(<Selector connection={{...connection,strategySignal:signal,strategyLearning:{state:'collecting',version:null,samples:87,validationSamples:0}}} userId="member" now={now}/>);
 expect(html).toContain('Calidad técnica: 82%');expect(html).toContain('No es una probabilidad de ganar');expect(html).toContain('Señal bloqueada');expect(html).toContain('Spread');expect(html).toContain('12,4');expect(html).toContain('EUR');expect(html).toContain('87 muestras');expect(html).toContain('<time');
 for(const update of [{strategySignal:null},{strategySignal:{...signal,at:new Date(now-301_000).toISOString()}},{strategyStatus:'stale'}]){
  const empty=renderToStaticMarkup(<Selector connection={{...connection,strategySignal:signal,...update}} userId="member" now={now}/>);
  expect(empty).not.toContain('Calidad técnica: 82%');expect(empty).not.toContain('0%');
 }
});
it('uses the fleet selection for Elkin group strategy changes and renders a selector per card',()=>{
 const html=renderToStaticMarkup(<LabsFleetDesk user={{id:'elkin'}} admin connections={[connection,{...connection,id:'second',login:'67890'}]}/>);
 expect(html).toContain('Estrategia para la selección');expect(html.match(/Estrategia automática/g)).toHaveLength(2);
 const names=[...html.matchAll(/type="radio" name="([^"]+)"/g)].map(value=>value[1]);expect(names).toHaveLength(9);expect(new Set(names).size).toBe(3);
 expect(html).toContain('SL del grupo');expect(html).toContain('value="10"');expect(html).toContain('TP del grupo');expect(html).toContain('value="15"');
});
