const messages={ACCESS_DENIED:'No tienes permiso para esta acción.',CONNECTION_NOT_FOUND:'Esta conexión ya no está disponible.',WORKER_OFFLINE:'Espera una confirmación reciente del bot.',POSITION_CHANGED:'La posición cambió. Actualiza el estado.',NOT_IN_PROFIT:'El cierre solo está disponible cuando la posición está en ganancia.',CLOSE_PENDING:'Ya hay una solicitud de cierre pendiente.'};
async function request(action,scope,payload={}){
 const {supabase}=await import('./supabase');
 const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),20000);
 let data,error;
 try{({data,error}=await supabase.functions.invoke('macro-news',{body:{action,scope,...payload},signal:controller.signal}));}
 finally{clearTimeout(timer);}
 if(error){const detail=await error.context?.json?.().catch(()=>null);throw Error(messages[detail?.error]||'No se pudo verificar la gestión de la operación.');}
 if(!data||data.scope!==scope||typeof data.canClose!=='boolean'||typeof data.canConfigure!=='boolean'||typeof data.holdBreakEven!=='boolean'||!Number.isFinite(Date.parse(data.serverNow)))throw Error('La respuesta del servidor necesita verificación.');
 return {...data,receivedAt:Date.now()};
}
export const tradeManagement={status:scope=>request('trade-status',scope),preference:(scope,payload)=>request('trade-preference',scope,payload),close:(scope,payload)=>request('trade-close',scope,payload)};
