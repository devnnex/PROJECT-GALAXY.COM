import {supabase} from './supabase';

export const LABS_STRATEGIES = [
 {id:'ranges',name:'Ruptura de rangos',summary:'La estrategia original de Galaxy Labs.'},
 {id:'liquidity_sweep',name:'Liquidity Sweep',summary:'Barrido y recuperación con mecha. TP 10; break even +1 al avanzar +5.'},
 {id:'adaptive_runner',name:'Runner adaptativo',summary:'Confirmación de continuidad. TP 30, con una extensión condicional a 60.'},
];
const ids=new Set(LABS_STRATEGIES.map(value=>value.id));
const revision=value=>Number.isSafeInteger(value)&&value>=0;
const uuid=value=>typeof value==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
const text=(value,max=120)=>typeof value==='string'&&value.length<=max&&!/[\u0000-\u001f]/.test(value);
const amount=value=>value===null||(typeof value==='number'&&Number.isFinite(value)&&value>=0&&value<=1e12);
const fallback='No pudimos verificar el cambio de estrategia. Actualiza el estado antes de volver a intentarlo.';
const messages={STRATEGY_UNSUPPORTED:'El EA aún no confirma compatibilidad reciente. Espera su actualización.',UNSUPPORTED:'El EA aún no confirma compatibilidad reciente. Espera su actualización.',WORKER_OFFLINE:'Falta una confirmación reciente del servidor.',STATE_CHANGED:'La selección cambió. Actualiza el estado antes de volver a intentarlo.',REVISION_CONFLICT:'La selección cambió. Actualiza el estado antes de volver a intentarlo.',ACCESS_DENIED:'Solo puedes cambiar tus cuentas. Elkin puede administrar el conjunto.',FORBIDDEN:'Solo puedes cambiar tus cuentas. Elkin puede administrar el conjunto.',INVALID_REQUEST:'Revisa la estrategia y las cuentas seleccionadas.'};

function publicSignal(value){
 const timestamp=typeof value?.at==='number'&&Number.isSafeInteger(value.at)&&value.at>=0&&value.at<=253402300799?value.at*1000:typeof value?.at==='string'?Date.parse(value.at):NaN;
 if(!value||!text(value.id,160)||!Number.isFinite(timestamp)||!['BUY','SELL'].includes(value.side)||!text(value.setup,80)||!['candidate','executed','blocked'].includes(value.state)||!(value.quality===null||(typeof value.quality==='number'&&Number.isFinite(value.quality)&&value.quality>=0&&value.quality<=100))||!text(value.reason,256)||!(value.modelVersion===null||(revision(value.modelVersion)&&value.modelVersion>0)))return null;
 if(!['entry','sl','tp','slDistance','tpDistance','estimatedLoss'].every(key=>amount(value[key]))||!(value.currency===null||(typeof value.currency==='string'&&/^[A-Z][A-Z0-9]{2,7}$/.test(value.currency))))return null;
 if(!value.components||typeof value.components!=='object'||Array.isArray(value.components)||Object.keys(value.components).length>16||!Object.entries(value.components).every(([key,number])=>/^[a-zA-Z][a-zA-Z0-9_]{0,39}$/.test(key)&&typeof number==='number'&&Number.isFinite(number)&&number>=0&&number<=100))return null;
 return {...Object.fromEntries(['id','side','setup','state','quality','entry','sl','tp','slDistance','tpDistance','estimatedLoss','currency','reason','modelVersion'].map(key=>[key,value[key]])),at:new Date(timestamp).toISOString(),components:{...value.components}};
}
function publicLearning(value){
 if(!value||!['collecting','validated','paused'].includes(value.state)||!(value.version===null||(revision(value.version)&&value.version>0))||!revision(value.samples)||!revision(value.validationSamples)||value.state==='validated'&&value.version===null)return null;
 return Object.fromEntries(['state','version','samples','validationSamples'].map(key=>[key,value[key]]));
}
export function publicStrategyFields(connection){
 return {strategyId:ids.has(connection.strategyId)?connection.strategyId:'ranges',strategyRevision:revision(connection.strategyRevision)?connection.strategyRevision:0,
 activeStrategyId:ids.has(connection.activeStrategyId)?connection.activeStrategyId:null,activeStrategyRevision:revision(connection.activeStrategyRevision)?connection.activeStrategyRevision:null,
 strategySupported:connection.strategySupported===true,strategyStatus:['active','pending','waiting_exposure','stale','model_invalid'].includes(connection.strategyStatus)?connection.strategyStatus:'stale',strategySignal:publicSignal(connection.strategySignal),strategyLearning:publicLearning(connection.strategyLearning)};
}

export function canApplyLabsStrategy(strategyId,rows,{stale=false,now=Date.now()}={}){
 return ids.has(strategyId)&&!stale&&Array.isArray(rows)&&rows.length>0&&rows.every(row=>row.desiredState!=='disconnected'&&(strategyId==='ranges'||row.strategySupported===true&&row.strategyStatus!=='stale'&&Math.abs(now-Date.parse(row.lastHeartbeatAt))<=30_000));
}

export const labsStrategies={
 async setStrategies(strategyId,targets,requestId=crypto.randomUUID()){
  if(!ids.has(strategyId)||!uuid(requestId)||!Array.isArray(targets)||targets.length<1||targets.length>12||targets.some(row=>!row||!uuid(row.connectionId)||!revision(row.revision))||new Set(targets.map(row=>row.connectionId)).size!==targets.length)throw Error(messages.INVALID_REQUEST);
  const {data:auth,error:authError}=await supabase.auth.getSession();
  if(authError||!auth?.session?.access_token)throw Error('Inicia sesión en Galaxy para cambiar la estrategia.');
  const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),20_000);
  try{
   const {data,error}=await supabase.functions.invoke('galaxy-labs',{body:{action:'set-strategies',requestId,strategyId,targets:targets.map(({connectionId,revision})=>({connectionId,revision}))},headers:{Authorization:`Bearer ${auth.session.access_token}`},signal:controller.signal});
   if(error||data?.error){const detail=error?.context?.json?await error.context.json().catch(()=>null):data;const code=String(detail?.code||detail?.error||'').replace(/^GALAXY_LABS_|^LABS_/,'');throw Error(messages[code]||fallback);}
   if(data?.requestId!==requestId||data.strategyId!==strategyId||!Number.isFinite(Date.parse(data.serverNow))||!Array.isArray(data.results)||data.results.length!==targets.length||new Set(data.results.map(row=>row?.connectionId)).size!==targets.length||data.results.some(row=>{const target=targets.find(target=>target.connectionId===row?.connectionId);return !target||row.strategyId!==strategyId||!revision(row.strategyRevision)||row.strategyRevision<=target.revision;}))throw Error(fallback);
   const receipt={requestId,strategyId,results:data.results.map(({connectionId,strategyId,strategyRevision})=>({connectionId,strategyId,strategyRevision})),serverNow:data.serverNow};
   if(typeof window!=='undefined')window.dispatchEvent(new Event('galaxy:labs-strategies-changed'));
   return receipt;
  }catch(error){throw Error(Object.values(messages).includes(error?.message)?error.message:fallback);}
  finally{clearTimeout(timer);}
 }
};
