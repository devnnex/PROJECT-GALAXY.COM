import { webcrypto } from 'node:crypto';
import { expect,it,vi } from 'vitest';
import { createLabsHandler } from '../supabase/functions/galaxy-labs/handler.js';
import { validateMemberInput,validateWorkerInput } from '../supabase/functions/galaxy-labs/protocol.js';

const id='00000000-0000-4000-8000-000000000001',other='00000000-0000-4000-8000-000000000002';
const token='a-worker-secret-at-least-32-characters';
const sample={id:'sweep-1',groupId:'liquidity_sweep:wick:BUY:1780000200',at:1780000200,resolvedAt:null,strategyId:'liquidity_sweep',policyVersion:1,features:[.8,.2,.3,.4,.01,2,0,1],label:null,netReturnR:null,reason:'unresolved'};
const model={version:1,policyVersion:1,featureVersion:1,weights:Array(8).fill(.1),mean:Array(8).fill(0),scale:Array(8).fill(1),bias:0,trainSamples:200,validationSamples:100,trainingThrough:1780000000,validationThrough:1780000200,trainedAt:1780000300,metrics:{logLoss:.5,baselineLogLoss:.7,activeLogLoss:null,meanNetR:.2,baselineMeanNetR:.1,maxDrawdownR:2,baselineMaxDrawdownR:3,validationCostSamples:100,selectedCostSamples:30},sha256:'a'.repeat(64)};
const request=(body,worker=false)=>new Request('https://example.test',{method:'POST',headers:{authorization:'Bearer exact-member-jwt',...(worker?{'x-galaxy-labs-worker':token}:{})},body:JSON.stringify(body)});
function harness(extra={}){const userRpc=vi.fn(async(_jwt,name,args)=>({name,args})),adminRpc=vi.fn(async(name,args)=>({name,args}));return {userRpc,adminRpc,handle:createLabsHandler({authenticate:async()=>({id,status:'ACTIVE'}),userRpc,adminRpc,workerToken:()=>token,crypto:webcrypto,...extra})};}

it('sends strategy CAS only through the authenticated caller and rejects duplicate, foreign authority and malformed targets',async()=>{
 const h=harness();const payload={action:'set-strategies',requestId:other,strategyId:'liquidity_sweep',targets:[{connectionId:id,revision:0}],role:'admin',userId:other};
 const result=await h.handle(request(payload));expect(result.status).toBe(202);expect(await result.json()).toEqual({name:'set_galaxy_lab_strategies',args:{p_request_id:other,p_strategy:'liquidity_sweep',p_targets:[{connectionId:id,revision:0}]}});
 expect(h.userRpc.mock.calls[0][0]).toBe('Bearer exact-member-jwt');expect(h.adminRpc).not.toHaveBeenCalled();
 for(const update of [{targets:[payload.targets[0],payload.targets[0]]},{targets:[]},{strategyId:'custom'},{targets:[{connectionId:id,revision:-1}]},{targets:[{connectionId:id,revision:'0'}]}])expect(()=>validateMemberInput({...payload,...update})).toThrow('INVALID_REQUEST');
});
it('returns a stable conflict when native strategy support is missing',async()=>{
 const h=harness();h.userRpc.mockRejectedValueOnce(new Error('STRATEGY_UNSUPPORTED'));
 const result=await h.handle(request({action:'set-strategies',requestId:other,strategyId:'adaptive_runner',targets:[{connectionId:id,revision:0}]}));expect(result.status).toBe(409);expect(await result.json()).toMatchObject({code:'STRATEGY_UNSUPPORTED'});
});
it('returns a protected-account conflict after valid enrollment input instead of blaming the number',async()=>{
 const keys=await webcrypto.subtle.generateKey({name:'RSA-OAEP',modulusLength:2048,publicExponent:new Uint8Array([1,0,1]),hash:'SHA-256'},true,['encrypt','decrypt']);
 const publicKey=Buffer.from(await webcrypto.subtle.exportKey('spki',keys.publicKey)).toString('base64');
 const h=harness({publicKey:()=>publicKey});h.adminRpc.mockRejectedValueOnce(new Error('OWNER_ACCOUNT_PROTECTED'));
 const response=await h.handle(request({action:'connect',login:'700001',password:'fixture-private-password',consent:true}));expect(response.status).toBe(409);expect(await response.json()).toEqual({error:'OWNER_ACCOUNT_PROTECTED',code:'OWNER_ACCOUNT_PROTECTED'});
 expect((await h.handle(request({action:'connect',login:'0',password:'fixture-private-password',consent:true}))).status).toBe(400);
});
it('requires a separate worker credential for all learning routes and forwards no member authority',async()=>{
 for(const body of [{action:'worker-strategy-samples',id,version:1,leaseToken:other,samples:[sample]},{action:'worker-strategy-training',strategyId:'liquidity_sweep'},{action:'worker-strategy-model',strategyId:'liquidity_sweep',model}]){
  const h=harness();expect((await h.handle(request(body))).status).toBe(401);expect(h.adminRpc).not.toHaveBeenCalled();const response=await h.handle(request(body,true));expect(response.status).toBe(200);expect((await response.json()).name).toMatch(/^(ingest_galaxy_strategy_samples|get_galaxy_strategy_training|publish_galaxy_strategy_model)$/);expect(h.userRpc).not.toHaveBeenCalled();
 }
});
it('retains unknown costs and strips extra fields while rejecting poisoned arrays and resource abuse',()=>{
 const body={action:'worker-strategy-samples',id,version:1,leaseToken:other,samples:[{...sample,password:'secret'}]};
 expect(validateWorkerInput(body).samples).toEqual([sample]);
 for(const update of [{features:[1,2]},{features:[...sample.features.slice(0,7),Infinity]},{features:[...sample.features.slice(0,7),'1']},{label:2},{netReturnR:1e20},{at:-1},{reason:'x'.repeat(257)}])expect(()=>validateWorkerInput({...body,samples:[{...sample,...update}]})).toThrow('INVALID_REQUEST');
 expect(()=>validateWorkerInput({...body,samples:Array(129).fill(sample)})).toThrow('INVALID_REQUEST');
 for(const update of [{scale:Array(8).fill(0)},{scale:Array(8).fill(1e-8)},{bias:21},{weights:Array(8).fill(21)},{weights:Array(8).fill(Infinity)},{validationSamples:99},{trainingThrough:model.validationThrough},{sha256:'bad'}])expect(()=>validateWorkerInput({action:'worker-strategy-model',strategyId:'liquidity_sweep',model:{...model,...update}})).toThrow('INVALID_REQUEST');
});
it('allows bounded sample payloads over 8KB while keeping other actions capped',async()=>{
 const h=harness(),samples=Array.from({length:40},(_,i)=>({...sample,id:'s'+i,groupId:sample.groupId+i}));
 expect((await h.handle(request({action:'worker-strategy-samples',id,version:1,leaseToken:other,samples},true))).status).toBe(200);
 expect((await h.handle(request({action:'status',padding:'x'.repeat(9000)}))).status).toBe(413);
 expect((await h.handle(request({action:'worker-strategy-samples',id,version:1,leaseToken:other,samples,padding:'x'.repeat(131072)},true))).status).toBe(413);
});
it('validates optional strategy proof as a complete versioned whitelist without rejecting legacy reports',()=>{
 const proof={login:'100001',server:'Deriv-Demo',mode:0,symbol:'XAUUSD',period:5,commandVersion:1,positions:0,orders:0,initialized:true,connected:true,terminalTradeAllowed:true,mqlTradeAllowed:true,accountTradeAllowed:true,accountExpertAllowed:true,entryEnabled:true};
 const body={action:'worker-report',id,version:1,leaseToken:other,status:'active',messageCode:'ACTIVE',heartbeat:proof};
 expect(validateWorkerInput(body).heartbeat).toEqual(proof);
 const strategy={strategyControlVersion:1,activeStrategyId:'ranges',activeStrategyRevision:0,strategyStatus:'pending',strategySignal:null,strategyLearning:{state:'collecting',version:null,samples:0,validationSamples:0}};
 expect(validateWorkerInput({...body,heartbeat:{...proof,...strategy}}).heartbeat).toEqual({...proof,...strategy});
 for(const update of [{strategyControlVersion:2},{activeStrategyRevision:'0'},{strategyStatus:'confirmed'},{strategyLearning:{state:'validated',version:null,samples:200,validationSamples:100}},{strategySignal:{id:'a',side:'BUY',quality:Infinity}}])expect(()=>validateWorkerInput({...body,heartbeat:{...proof,...strategy,...update}})).toThrow('INVALID_REQUEST');
 expect(()=>validateWorkerInput({...body,heartbeat:{...proof,activeStrategyId:'adaptive_runner'}})).toThrow('INVALID_REQUEST');
 const signal={id:'candidate-1',at:1780000000,side:'BUY',setup:'sweep',state:'candidate',quality:80,components:{wick:30},entry:2500,sl:2490,tp:2510,slDistance:10,tpDistance:10,estimatedLoss:null,currency:null,reason:'',modelVersion:null};
 expect(validateWorkerInput({...body,heartbeat:{...proof,...strategy,strategySignal:signal}}).heartbeat.strategySignal).toEqual(signal);
});
it('retains verified costs even if the shadow classification outcome is unknown',()=>{
 const body={action:'worker-strategy-samples',id,version:1,leaseToken:other,samples:[{...sample,reason:'',netReturnR:-.2}]};
 expect(validateWorkerInput(body).samples[0]).toMatchObject({label:null,netReturnR:-.2,reason:''});
});
