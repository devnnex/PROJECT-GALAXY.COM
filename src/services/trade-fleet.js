import {supabase} from './supabase';
const messages={UNSUPPORTED:'La actualización del EA está pendiente en alguna cuenta.',ACCESS_DENIED:'Solo puedes operar tus cuentas; Elkin puede administrar el conjunto.',WORKER_OFFLINE:'Una cuenta aún no tiene control reciente compatible. Revisa sus indicadores antes de enviar.',POSITION_CHANGED:'Una cuenta cambió de identidad o de posición. Actualiza la selección.',EXPOSURE_EXISTS:'Una cuenta ya tiene exposición o no permite otra entrada.',ACCOUNT_EXPIRED:'Una cuenta seleccionada está vencida.',INVALID_LOT_SIZE:'El lotaje no coincide con los límites o el paso de alguna cuenta.',CLOSE_PENDING:'Una cuenta todavía tiene una orden pendiente de confirmación.',RISK_REJECTED:'El lotaje supera una condición de riesgo o de volumen.',INVALID_REQUEST:'Revisa los parámetros de la selección.',TRADING_UNAVAILABLE:'Una cuenta no está habilitada para esta acción.'};
function normalize(data){
 if(!data||typeof data.id!=='string'||!Array.isArray(data.results)||data.results.length>192||!Number.isInteger(data.pending)||data.pending<0)throw Error('El recibo necesita verificación.');
 return data;
}
async function invoke(body){
 const {data,error}=await supabase.functions.invoke('macro-news',{body});
 if(error){const details=await error.context?.json?.().catch(()=>null);throw Error(messages[details?.error]||'No se pudo confirmar la solicitud conjunta.');}
 return normalize(data);
}
export const tradeFleet={
 submit:(command,targets,settings={},batchId=crypto.randomUUID())=>invoke({action:'trade-batch',batchId,command,targets,settings}),
 status:batchId=>invoke({action:'trade-batch-result',batchId})
};
export const fleetResults={NO_POSITION:'Sin posiciones del tipo seleccionado',UNSUPPORTED:'Actualización del EA pendiente',WORKER_OFFLINE:'Sin control nativo reciente',CLOSE_PENDING:'Solicitud anterior pendiente',PENDING:'Esperando a MT5',OPENED:'Entrada confirmada',CLOSED:'Cierre confirmado',MODIFIED:'Modificación confirmada',BE_ARMED:'BE +US$1 armado; espera precio válido',BE_APPLIED:'SL +US$1 confirmado',EXPIRED:'Solicitud vencida',UNCONFIRMED:'Sin confirmar; no se reenvía',POSITION_CHANGED:'La posición cambió',RISK_REJECTED:'Riesgo o margen insuficiente',ORDER_REJECTED:'Rechazado por el bróker',INVALID_STOPS:'SL/TP fuera del rango permitido',QUOTE_UNAVAILABLE:'Sin cotización reciente',NEWS_BLOCKED:'Protección de noticias',TRADING_UNAVAILABLE:'Trading no disponible',EXPOSURE_EXISTS:'La cuenta ya tiene exposición',LOT_CHANGED:'El lotaje cambió'};
