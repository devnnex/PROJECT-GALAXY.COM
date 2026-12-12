import {watchVisibleResource} from './visible-refresh';
const messages={GLOBAL_PAUSED:'La pausa global de Elkin permanece activa. Reanuda desde el control de todas las cuentas.',ACCESS_DENIED:'No tienes permiso para esta acción.',CONNECTION_NOT_FOUND:'Esta conexión ya no está disponible.',WORKER_OFFLINE:'Conectando el control en vivo. Espera la confirmación.',POSITION_CHANGED:'La posición cambió. Actualiza el estado.',NOT_IN_PROFIT:'El cierre solo está disponible cuando la posición está en ganancia.',CLOSE_PENDING:'Ya hay una solicitud pendiente.',EXPOSURE_EXISTS:'La cuenta ya tiene una operación u orden. Espera a que termine.',ACCOUNT_EXPIRED:'El tiempo autorizado de la cuenta terminó.',TRADING_UNAVAILABLE:'La cuenta no permite esta entrada en este momento.',RISK_REJECTED:'El volumen no cumple el capital, margen o las condiciones del bróker.'};
const subscribers=new Map(),epochs=new Map();let watcher=null;
function normalize(data,scope){
 if(!data||data.scope!==scope||typeof data.canClose!=='boolean'||typeof data.canConfigure!=='boolean'||typeof data.holdBreakEven!=='boolean'||!Number.isFinite(Date.parse(data.serverNow)))throw Error('La respuesta del servidor necesita verificación.');
 return {...data,receivedAt:Date.now()};
}
async function request(action,scope,payload={}){
 const {supabase}=await import('./supabase');
 if(!['trade-status','trade-batch-status'].includes(action))epochs.set(scope,(epochs.get(scope)||0)+1);
 const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),20000);
 let data,error;
 try{
  // These existing RPCs enforce membership and per-account access in PostgreSQL.
  // Polling their result directly avoids an Edge invocation and duplicate auth
  // lookups, with the same freshness, cancellation and response validation.
  if(action==='trade-status')({data,error}=await supabase.rpc('get_galaxy_trade_control',{p_scope:scope}).abortSignal(controller.signal));
  else if(action==='trade-batch-status')({data,error}=await supabase.rpc('get_galaxy_trade_controls',{p_scopes:payload.scopes}).abortSignal(controller.signal));
  else ({data,error}=await supabase.functions.invoke('macro-news',{body:{action,scope,...payload},signal:controller.signal}));
 }
 finally{clearTimeout(timer);}
 if(error){const detail=await error.context?.json?.().catch(()=>null);throw Error(messages[detail?.error||error.message]||'No se pudo verificar la gestión de la operación.');}
 if(action==='trade-batch-status'){
  if(!Array.isArray(data?.snapshots)||data.snapshots.length!==payload.scopes.length||new Set(data.snapshots.map(row=>row.scope)).size!==data.snapshots.length)throw Error('El control en vivo necesita verificación.');
  return data.snapshots.map(row=>{if(!payload.scopes.includes(row.scope))throw Error('Respuesta fuera de la cuenta.');return normalize(row,row.scope);});
 }
 return normalize(data,scope);
}
export const tradeManagement={
 breakeven:async(scope,payload)=>{const {tradeFleet}=await import('./trade-fleet');await tradeFleet.submit('BE_ONE',[{connectionId:scope,identityKey:payload.identityKey}],{});return request('trade-status',scope);},
 status:scope=>request('trade-status',scope),preference:(scope,payload)=>request('trade-preference',scope,payload),close:(scope,payload)=>request('trade-close',scope,payload),
 automation:(scope,payload)=>request('trade-automation',scope,payload),entry:(scope,payload)=>request('trade-entry',scope,{...payload,requestId:crypto.randomUUID()}),
};
// One visible-tab bulk poll serves every account card, including duplicate views.
export function watchTradeManagement(scope,listener){
 if(!subscribers.has(scope)){subscribers.set(scope,new Set());epochs.set(scope,(epochs.get(scope)||0)+1);}
 subscribers.get(scope).add(listener);
 if(!watcher)watcher=watchVisibleResource({interval:1000,load:async()=>{
  const scopes=[...subscribers.keys()],observed=new Map(scopes.map(key=>[key,epochs.get(key)]));
  return {rows:await request('trade-batch-status',null,{scopes}),observed};
 },onData:({rows,observed})=>{for(const row of rows)if(epochs.get(row.scope)===observed.get(row.scope))for(const subscription of subscribers.get(row.scope)||[])subscription.onData(row);},
 onError:error=>{for(const listeners of subscribers.values())for(const subscription of listeners)subscription.onError(error);}});
 else watcher.refresh();
 return {refresh:()=>watcher?.refresh(),stop(){const listeners=subscribers.get(scope);listeners?.delete(listener);if(!listeners?.size)subscribers.delete(scope);if(!subscribers.size){watcher?.stop();watcher=null;}}};
}
