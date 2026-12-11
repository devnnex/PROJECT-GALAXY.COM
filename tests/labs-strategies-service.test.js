import {afterEach,expect,it,vi} from 'vitest';
const backend=vi.hoisted(()=>({invoke:vi.fn(),getSession:vi.fn()}));
vi.mock('../src/services/supabase',()=>({supabase:{functions:{invoke:backend.invoke},auth:{getSession:backend.getSession}}}));
import {galaxyLabs} from '../src/services/galaxy-labs';
const id='00000000-0000-4000-8000-000000000001',requestId='00000000-0000-4000-8000-000000000002';
const now='2026-12-11T15:00:00.000Z';
afterEach(()=>{vi.resetAllMocks();vi.unstubAllGlobals();});
it('retains desired and observed revisions independently, with only public native signal fields',async()=>{
 backend.getSession.mockResolvedValue({data:{session:{access_token:'fixture'}}});
 const strategy={strategyId:'adaptive_runner',strategyRevision:4,activeStrategyId:'ranges',activeStrategyRevision:3,strategySupported:true,strategyStatus:'waiting_exposure',strategySignal:{id:'candidate-1',at:now,side:'BUY',setup:'sweep',state:'candidate',quality:72,components:{wick:80},entry:2600,sl:2592,tp:2630,slDistance:8,tpDistance:30,estimatedLoss:9.4,currency:'EUR',reason:'WAITING_CONFIRMATION',modelVersion:null,password:'discard'},strategyLearning:{state:'collecting',version:null,samples:12,validationSamples:0,password:'discard'}};
 backend.invoke.mockResolvedValue({data:{capacity:2,occupied:1,available:1,workerOnline:true,serverNow:now,connections:[{id,...strategy}]}});
 const value=(await galaxyLabs.status()).connections[0];
 const expected=JSON.parse(JSON.stringify(strategy));delete expected.strategySignal.password;delete expected.strategyLearning.password;
 expect(value).toMatchObject(expected);
 expect(JSON.stringify(value)).not.toContain('discard');
});
it('does not turn absent legacy strategy proof or malformed quality into active new strategy',async()=>{
 backend.getSession.mockResolvedValue({data:{session:{access_token:'fixture'}}});
 const ready=connection=>({data:{capacity:2,occupied:1,available:1,workerOnline:true,serverNow:now,connections:[{id,...connection}]}});
 backend.invoke.mockResolvedValue(ready({}));
 expect((await galaxyLabs.status()).connections[0]).toMatchObject({strategyId:'ranges',strategyRevision:0,strategySupported:false,activeStrategyId:null,strategySignal:null});
 backend.invoke.mockResolvedValue(ready({strategyId:'liquidity_sweep',strategyRevision:1,strategySignal:{quality:101}}));
 expect((await galaxyLabs.status()).connections[0].strategySignal).toBeNull();
});
it('normalizes native epoch seconds for the signal timestamp without losing quality',async()=>{
 backend.getSession.mockResolvedValue({data:{session:{access_token:'fixture'}}});
 const signal={id:'native-candidate',at:1797001200,side:'BUY',setup:'sweep',state:'candidate',quality:82,components:{rejection:90},entry:2600,sl:2592,tp:2610,slDistance:8,tpDistance:10,estimatedLoss:12.4,currency:'EUR',reason:'SIGNAL_VALID',modelVersion:null};
 backend.invoke.mockResolvedValue({data:{capacity:2,occupied:1,available:1,workerOnline:true,serverNow:now,connections:[{id,strategySignal:signal}]}});
 expect((await galaxyLabs.status()).connections[0].strategySignal).toMatchObject({quality:82,at:'2026-12-11T15:00:00.000Z'});
});
it('submits explicit CAS targets through the user session and verifies receipt before notifying refresh',async()=>{
 const {labsStrategies}=await import('../src/services/labs-strategies');
 backend.getSession.mockResolvedValue({data:{session:{access_token:'fixture'}}});
 backend.invoke.mockResolvedValue({data:{requestId,strategyId:'liquidity_sweep',results:[{connectionId:id,strategyId:'liquidity_sweep',strategyRevision:5}],serverNow:now}});
 const events=[];vi.stubGlobal('window',{dispatchEvent:event=>events.push(event.type)});
 const receipt=await labsStrategies.setStrategies('liquidity_sweep',[{connectionId:id,revision:4}],requestId);
 expect(receipt.results[0].strategyRevision).toBe(5);
 expect(backend.invoke.mock.calls[0][1]).toMatchObject({headers:{Authorization:'Bearer fixture'},body:{action:'set-strategies',requestId,strategyId:'liquidity_sweep',targets:[{connectionId:id,revision:4}]}});
 expect(events).toEqual(['galaxy:labs-strategies-changed']);
 vi.unstubAllGlobals();
});
it('rejects duplicates, unknown strategies and mismatched confirmations without reporting success',async()=>{
 const {labsStrategies}=await import('../src/services/labs-strategies');
 backend.getSession.mockResolvedValue({data:{session:{access_token:'fixture'}}});
 await expect(labsStrategies.setStrategies('invented',[{connectionId:id,revision:0}],requestId)).rejects.toThrow();
 await expect(labsStrategies.setStrategies('ranges',[{connectionId:id,revision:0},{connectionId:id,revision:0}],requestId)).rejects.toThrow();
 expect(backend.invoke).not.toHaveBeenCalled();
 backend.invoke.mockResolvedValue({data:{requestId,strategyId:'ranges',results:[],serverNow:now}});
 await expect(labsStrategies.setStrategies('ranges',[{connectionId:id,revision:0}],requestId)).rejects.toThrow();
});
it('does not submit a strategy request without an authenticated session',async()=>{
 const {labsStrategies}=await import('../src/services/labs-strategies');
 backend.getSession.mockResolvedValue({data:{session:null}});
 await expect(labsStrategies.setStrategies('ranges',[{connectionId:id,revision:0}],requestId)).rejects.toThrow('Inicia sesión');
 expect(backend.invoke).not.toHaveBeenCalled();
});
it('rejects unchanged revisions or a substituted target and emits no success event',async()=>{
 const {labsStrategies}=await import('../src/services/labs-strategies');
 backend.getSession.mockResolvedValue({data:{session:{access_token:'fixture'}}});
 const dispatch=vi.fn();vi.stubGlobal('window',{dispatchEvent:dispatch});
 for(const result of [{connectionId:id,strategyId:'ranges',strategyRevision:3},{connectionId:requestId,strategyId:'ranges',strategyRevision:4}]){
  backend.invoke.mockResolvedValue({data:{requestId,strategyId:'ranges',results:[result],serverNow:now}});
  await expect(labsStrategies.setStrategies('ranges',[{connectionId:id,revision:3}],requestId)).rejects.toThrow('verificar');
 }
 expect(dispatch).not.toHaveBeenCalled();
});
it('allows an explicit ranges rollback with a verified account view but requires recent native proof for new modes',async()=>{
 const {canApplyLabsStrategy}=await import('../src/services/labs-strategies');
 const clock=Date.parse(now),legacy={id,strategySupported:false,strategyStatus:'stale',desiredState:'paused'};
 expect(canApplyLabsStrategy('ranges',[legacy],{now:clock,stale:false})).toBe(true);
 expect(canApplyLabsStrategy('liquidity_sweep',[legacy],{now:clock,stale:false})).toBe(false);
 const native={...legacy,strategySupported:true,strategyStatus:'pending',lastHeartbeatAt:now};
 expect(canApplyLabsStrategy('adaptive_runner',[native],{now:clock,stale:false})).toBe(true);
 expect(canApplyLabsStrategy('adaptive_runner',[native],{now:clock+31_000,stale:false})).toBe(false);
 expect(canApplyLabsStrategy('ranges',[legacy],{now:clock,stale:true})).toBe(false);
});
