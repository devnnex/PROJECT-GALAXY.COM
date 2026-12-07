import { useEffect, useRef, useState } from 'react';
import { ShieldCheck } from 'lucide-react';
import { tradeManagement } from '../services/trade-management';
import { watchVisibleResource } from '../services/visible-refresh';
import '../trade-management.css';

const results={PENDING:'Solicitud enviada. Esperando comprobación del EA.',CLOSED:'Cierre confirmado por el bróker.',NOT_IN_PROFIT:'El EA rechazó el cierre: la posición ya no estaba en ganancia.',POSITION_CHANGED:'La posición cambió o ya está cerrada.',EXPIRED:'La solicitud venció sin ejecutar el cierre.',UNCONFIRMED:'El bróker aún no confirma el resultado. Comprueba la posición antes de repetir.',QUOTE_UNAVAILABLE:'No había una cotización reciente para comprobar el cierre.',TRADING_UNAVAILABLE:'El terminal no tenía permisos para cerrar.'};
export default function TradeManagement({ scope, admin = false }) {
  const [snapshot,setSnapshot]=useState(null),[error,setError]=useState(''),[busy,setBusy]=useState(false),[now,setNow]=useState(Date.now());
  const revision=useRef(0),mutation=useRef(0),watcher=useRef(null),pending=useRef(false);
  useEffect(()=>{
    const version=++revision.current;setSnapshot(null);setError('');setBusy(false);pending.current=false;
    const clock=setInterval(()=>setNow(Date.now()),1000);
    const resource=watchVisibleResource({interval:15000,load:async()=>{const epoch=mutation.current;return {snapshot:await tradeManagement.status(scope),epoch};},onData:data=>{if(version===revision.current&&!pending.current&&data.epoch===mutation.current){setSnapshot(data.snapshot);setError('');}},onError:()=>{if(version===revision.current)setError('Actualiza el estado para verificar la protección y la posición.');}});
    watcher.current=resource;
    return()=>{revision.current++;clearInterval(clock);resource.stop();};
  },[scope]);
  const serverNow=snapshot?Date.parse(snapshot.serverNow)+now-snapshot.receivedAt:now;
  const fresh=!error&&snapshot?.fresh===true&&Math.abs(serverNow-Date.parse(snapshot.asOf))<=30000;
  const supported=fresh&&snapshot.control?.version===1;
  async function act(action,payload){
    if(pending.current||!(action==='preference'?fresh:supported))return;
    const version=revision.current;mutation.current++;pending.current=true;setBusy(true);setError('');
    try{const next=await tradeManagement[action](scope,payload);if(version===revision.current)setSnapshot(next);}
    catch(failure){if(version===revision.current)setError(failure.message);}
    finally{if(version===revision.current){pending.current=false;setBusy(false);watcher.current?.refresh();}}
  }
  return <TradeManagementView snapshot={snapshot} error={error} busy={busy} now={serverNow} admin={admin} onAction={act}/>;
}
export function TradeManagementView({snapshot,error='',busy=false,now=Date.now(),admin=false,onAction=()=>{}}){
  const fresh=!error&&snapshot?.fresh===true&&Math.abs(now-Date.parse(snapshot.asOf))<=30000;
  const supported=fresh&&snapshot.control?.version===1;
  const position=supported?snapshot.control.position:null;
  const applied=supported&&snapshot.control.ready===true&&snapshot.control.preferenceRevision===snapshot.revision&&snapshot.control.holdBreakEven===snapshot.holdBreakEven;
  return <section className="gt-control" aria-label="Gestión de la operación del bot">
    <div className="gt-heading"><ShieldCheck size={15}/><strong>Protección de la operación</strong></div>
    {snapshot?.canConfigure&&<><label className="gt-check"><input type="checkbox" checked={snapshot.holdBreakEven===true} disabled={busy||!fresh} onChange={e=>onAction('preference',{holdBreakEven:e.target.checked})}/><span>Mantener break even hasta +20 USD<small>A +5 USD, SL en la entrada. Desde +20 USD de movimiento a favor, trailing a 5 USD del precio.</small></span></label><p>Puede volver a la entrada y salir con poca ganancia o pérdida por costes. Un SL más favorable nunca retrocede. Aplica a la estrategia tradicional de esta cuenta.</p><span className="gt-state" role="status">{!fresh?'Esperando conexión reciente del EA':!supported?'Actualización del EA pendiente; preferencia sin confirmar':applied?(snapshot.holdBreakEven?'Protección +20 confirmada por el EA':'Trailing habitual confirmado por el EA'):'Cambio guardado; esperando confirmación del EA'}</span></>}
    {admin&&snapshot?.canClose&&<div className="gt-close"><span>{position?`Operación ${position.kind==='news'?'de noticias':'tradicional'} · ${position.net===null?'Neto sin verificar':`Neto estimado ${position.net.toFixed(2)}`}`:supported?'Sin operaciones abiertas del bot':'Posición pendiente de verificación'}</span><button type="button" disabled={busy||!supported||!position?.inProfit||snapshot.command?.status==='PENDING'} onClick={()=>onAction('close',{ticket:position.ticket,positionId:position.positionId,identityKey:snapshot.identityKey})}>Cerrar operación en profit</button><small>El EA vuelve a comprobar que esté en ganancia antes del envío. El precio final y los costes dependen del bróker.</small></div>}
    {snapshot?.command&&admin&&<p role="status">{results[snapshot.command.status]||'Resultado pendiente de verificación.'}</p>}
    {error&&<p role="alert">{error}</p>}
  </section>;
}
