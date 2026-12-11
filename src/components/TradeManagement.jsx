import { useEffect, useRef, useState } from 'react';
import { ArrowDownRight,ArrowUpRight,LoaderCircle,Pause,Play,ShieldCheck } from 'lucide-react';
import { tradeManagement,watchTradeManagement } from '../services/trade-management';
import '../trade-management.css';

const results={MODIFIED:'Modificación confirmada por el bróker.',BE_ARMED:'BE +US$1 armado; se aplicará cuando el precio permita un SL válido.',BE_APPLIED:'SL +US$1 confirmado por el bróker.',INVALID_STOPS:'El bróker no permite ese SL/TP con el precio actual.',PENDING:'Solicitud enviada. Esperando confirmación de MT5.',CLOSED:'Cierre confirmado por el bróker.',OPENED:'Entrada manual confirmada por el bróker.',NOT_IN_PROFIT:'El EA rechazó el cierre: la posición ya no estaba en ganancia.',POSITION_CHANGED:'La posición cambió o ya está cerrada.',EXPIRED:'La solicitud venció sin ejecutarse.',UNCONFIRMED:'Resultado sin confirmar. El sistema está verificando la orden; no la repetirá automáticamente.',QUOTE_UNAVAILABLE:'La cotización cambió o perdió vigencia. No se envió una nueva entrada.',TRADING_UNAVAILABLE:'El terminal no tenía permisos para operar.',EXPOSURE_EXISTS:'La cuenta ya tiene exposición. No se abrió otra operación.',RISK_REJECTED:'Capital, margen o condiciones insuficientes para esta entrada.',NEWS_BLOCKED:'La protección de noticias impide esta entrada.',LOT_CHANGED:'El lotaje cambió; revisa la cuenta antes de operar.',ORDER_REJECTED:'El bróker rechazó la entrada. No se reintentó.'};
const modes={AUTO:'Automático disponible',PAUSED:'Bot pausado',MANUAL:'Manual en curso',ACCOUNT_PAUSED:'Entradas de la cuenta pausadas',NEWS:'Protección de noticias',VERIFYING:'Verificando operación'};
export default function TradeManagement({ scope, admin = false, onMode }) {
  const [snapshot,setSnapshot]=useState(null),[error,setError]=useState(''),[busy,setBusy]=useState(false),[now,setNow]=useState(Date.now()),[busyAction,setBusyAction]=useState('');
  const revision=useRef(0),watcher=useRef(null),pending=useRef(false);
  useEffect(()=>{
    const version=++revision.current;setSnapshot(null);setError('');setBusy(false);pending.current=false;
    const clock=setInterval(()=>setNow(Date.now()),1000);
    const resource=watchTradeManagement(scope,{onData:data=>{if(version===revision.current&&!pending.current){setSnapshot(data);setError('');}},onError:()=>{if(version===revision.current)setError('El control en vivo necesita conexión reciente.');}});
    watcher.current=resource;
    return()=>{revision.current++;clearInterval(clock);resource.stop();};
  },[scope]);
  const serverNow=snapshot?Date.parse(snapshot.serverNow)+now-snapshot.receivedAt:now;
  const fresh=!error&&snapshot?.fresh===true&&Math.abs(serverNow-Date.parse(snapshot.asOf))<=30000;
  const supported=fresh&&[1,2,3].includes(snapshot.control?.version);
  const mode=fresh&&snapshot.control?.version>=2?snapshot.control.automationState:'';
  useEffect(()=>{onMode?.(mode);},[mode,onMode]);
  async function act(action,payload){
    if(pending.current||!(action==='preference'?fresh:supported))return;
    const version=revision.current;pending.current=true;setBusy(true);setBusyAction(payload?.side||action);setError('');
    try{const next=await tradeManagement[action](scope,payload);if(version===revision.current)setSnapshot(next);}
    catch(failure){if(version===revision.current)setError(failure.message);}
    finally{if(version===revision.current){pending.current=false;setBusy(false);setBusyAction('');watcher.current?.refresh();}}
  }
  return <TradeManagementView snapshot={snapshot} error={error} busy={busy} busyAction={busyAction} now={serverNow} admin={admin} onAction={act}/>;
}
export function TradeManagementView({snapshot,error='',busy=false,busyAction='',now=Date.now(),admin=false,onAction=()=>{}}){
  const fresh=!error&&snapshot?.fresh===true&&Math.abs(now-Date.parse(snapshot.asOf))<=30000;
  const supported=fresh&&[1,2,3].includes(snapshot.control?.version),manual=supported&&snapshot.control.version>=2;
  const position=supported?snapshot.control.position:null;
  const fleetPositions=snapshot?.control?.version===3?snapshot.control.positions||[]:[];
  const armed=fleetPositions.length>0&&fleetPositions.every(row=>row.breakEvenArmed);
  const beApplied=fleetPositions.length>0&&fleetPositions.every(row=>row.sl>0&&(row.side==='BUY'?row.sl>=row.entry+1-1e-8:row.sl<=row.entry-1+1e-8));
  const applied=supported&&snapshot.control.ready===true&&snapshot.control.preferenceRevision===snapshot.revision&&snapshot.control.holdBreakEven===snapshot.holdBreakEven;
  const operating=admin&&snapshot?.canOperate===true,waiting=snapshot?.command?.status==='PENDING';
  const paused=snapshot?.autoPaused===true,pauseApplied=manual&&snapshot.control.preferenceRevision===snapshot.revision&&snapshot.control.autoPaused===paused;
  const openReady=manual&&snapshot.control.ready===true&&snapshot.workerOnline===true&&!busy&&!waiting;
  return <section className="gt-control" aria-label="Gestión de la operación del bot">
    <div className="gt-heading"><ShieldCheck size={15}/><strong>Protección de la operación</strong></div>
    {operating&&<div className="gt-desk">
      <div className="gt-desk-top"><span className={`gt-mode ${manual&&['PAUSED','MANUAL','VERIFYING','ACCOUNT_PAUSED'].includes(snapshot.control.automationState)?'waiting':''}`}><i/>{!manual?'Actualizando control':!pauseApplied?'Aplicando ajuste…':modes[snapshot.control.automationState]}</span><button type="button" className="gt-pause" disabled={busy||!manual} onClick={()=>onAction('automation',{paused:manual&&snapshot.control.automationState==='ACCOUNT_PAUSED'?false:!paused})}>{busyAction==='automation'?<LoaderCircle size={13} className="gt-spin"/>:paused||manual&&snapshot.control.automationState==='ACCOUNT_PAUSED'?<Play size={13}/>:<Pause size={13}/>} {paused?'Reanudar bot':manual&&snapshot.control.automationState==='ACCOUNT_PAUSED'?'Activar bot':'Pausar bot'}</button></div>
      <div className="gt-market-actions"><button type="button" className="gt-buy" aria-label="Comprar XAUUSD" disabled={!openReady||!snapshot.control.canBuy} onClick={()=>onAction('entry',{side:'BUY',identityKey:snapshot.identityKey})}>{busyAction==='BUY'?<LoaderCircle className="gt-spin" size={18}/>:<ArrowUpRight size={18}/>}<span>Comprar<small>XAUUSD · a mercado</small></span></button><button type="button" className="gt-sell" aria-label="Vender XAUUSD" disabled={!openReady||!snapshot.control.canSell} onClick={()=>onAction('entry',{side:'SELL',identityKey:snapshot.identityKey})}>{busyAction==='SELL'?<LoaderCircle className="gt-spin" size={18}/>:<ArrowDownRight size={18}/>}<span>Vender<small>XAUUSD · a mercado</small></span></button></div>
      <div className="gt-order-context"><span>{manual?`Hasta ${snapshot.control.requestedLot} lotes · SL ${snapshot.control.stopDistanceUSD} USD de movimiento`:'Esperando configuración de la cuenta'}</span><span className={manual&&snapshot.workerOnline?'live':''}>{manual&&snapshot.workerOnline?'Control en vivo':'Conectando control'}</span></div>
      <p>{manual&&snapshot.control.manualExposure?'El automático espera a que termine la operación manual.':paused?'Pausa explícita: se conserva hasta que elijas reanudar.':'Las entradas manuales pausan el automático mientras están abiertas.'}</p>
    </div>}
    {admin&&snapshot?.control?.version===3&&/^[a-f0-9-]{36}$/i.test(snapshot.scope||'')&&<div className="gt-instant-be"><button type="button" aria-pressed={armed||beApplied} disabled={busy||!manual||!fleetPositions.length||waiting||armed||beApplied} onClick={()=>onAction('breakeven',{identityKey:snapshot.identityKey})}><ShieldCheck size={15}/>{beApplied?'BE +US$1 protegido':armed?'BE +US$1 armado':'Activar break even +US$1'}</button><small>Coloca el SL US$1 más allá de la entrada cuando el precio lo permita. Conserva un SL que ya sea más favorable.</small></div>}
    {snapshot?.canConfigure&&!(snapshot.control?.version===3&&snapshot.control.exitMode==='fixed')&&<><label className="gt-check"><input type="checkbox" checked={snapshot.holdBreakEven===true} disabled={busy||!fresh} onChange={e=>onAction('preference',{holdBreakEven:e.target.checked})}/><span>Mantener break even hasta +20 USD<small>A +5 USD, SL en la entrada. Desde +20 USD de movimiento a favor, trailing a 5 USD del precio.</small></span></label><p>Puede volver a la entrada y salir con poca ganancia o pérdida por costes. Un SL más favorable nunca retrocede. Protege las entradas tradicionales y manuales de esta cuenta.</p><span className="gt-state" role="status">{!fresh?'Esperando conexión reciente del EA':!supported?'Actualización del EA pendiente; preferencia sin confirmar':applied?(snapshot.holdBreakEven?'Protección +20 confirmada por el EA':'Trailing habitual confirmado por el EA'):'Cambio guardado; esperando confirmación del EA'}</span></>}
    {admin&&snapshot?.canClose&&<div className="gt-close"><span>{position?`Operación ${position.kind==='news'?'de noticias':position.kind==='manual'?'manual':'tradicional'}${position.side?` · ${position.side==='BUY'?'Compra':'Venta'} · ${position.volume} lotes`:''} · ${position.net===null?'Neto sin verificar':`Neto estimado ${position.net.toFixed(2)}`}`:supported?'Sin operaciones abiertas del bot':'Posición pendiente de verificación'}</span><button type="button" disabled={busy||!supported||!position?.inProfit||waiting} onClick={()=>onAction('close',{ticket:position.ticket,positionId:position.positionId,identityKey:snapshot.identityKey})}>Cerrar operación en profit</button><small>El EA comprueba la ganancia antes del envío. El precio final y los costes dependen del bróker.</small></div>}
    {busy&&admin?<p role="status">{busyAction==='BUY'?'Enviando compra manual…':busyAction==='SELL'?'Enviando venta manual…':'Enviando solicitud…'}</p>:snapshot?.command&&admin&&<p role="status">{results[snapshot.command.status]||'Resultado pendiente de verificación.'}{snapshot.command.status==='OPENED'&&snapshot.command.volume>0?` · ${snapshot.command.volume} lotes`:''}</p>}
    {error&&<p role="alert">{error}</p>}
  </section>;
}
