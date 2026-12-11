import {useEffect,useId,useRef,useState} from 'react';
import {LABS_STRATEGIES,labsStrategies,publicStrategyFields,canApplyLabsStrategy} from '../services/labs-strategies';
import '../labs-strategies.css';

const name=id=>LABS_STRATEGIES.find(value=>value.id===id)?.name||'Sin confirmar';
const number=value=>typeof value==='number'&&Number.isFinite(value)?value.toLocaleString('es-CO',{maximumFractionDigits:4}):'No disponible';
const reasons={SPREAD_TOO_HIGH:'Spread demasiado alto',SPREAD_LIMIT:'Spread fuera del límite',WAITING_CONFIRMATION:'Esperando confirmación de la señal',SL_TOO_WIDE:'La distancia del stop supera el máximo',SL_DISTANCE:'La distancia del stop no es válida',RISK_REJECTED:'Riesgo o margen insuficiente',MODEL_INVALID:'Modelo inválido; entradas bloqueadas',NO_SIGNAL:'En espera de señal',EXPOSURE_EXISTS:'La cuenta ya tiene exposición',NEWS_BLOCKED:'Protección de noticias activa',TECHNICAL_POLICY:'Reglas técnicas; recogiendo muestras',SIGNAL_VALID:'Reglas técnicas confirmadas'};
const components={wick:'Rechazo de la mecha',rejection:'Rechazo',reclaim:'Recuperación',level:'Fuerza del nivel',context:'Contexto',execution:'Ejecución y spread',trend:'Tendencia',confirmation:'Confirmación',momentum:'Impulso',room:'Espacio para recorrido',spread:'Spread'};
function fresh(row,now){const at=Date.parse(row.lastHeartbeatAt);return row.strategySupported===true&&Number.isFinite(at)&&Math.abs(now-at)<=30_000&&row.strategyStatus!=='stale';}
function StrategyObservation({connection,now,stale}){
 const row={...connection,...publicStrategyFields(connection)};
 const recent=!stale&&fresh(row,now);
 const applied=recent&&row.strategyStatus==='active'&&row.activeStrategyId===row.strategyId&&row.activeStrategyRevision===row.strategyRevision;
 const state=!row.strategySupported?'Actualización del EA pendiente':!recent?'Sin confirmación reciente':row.strategyStatus==='model_invalid'?'Modelo inválido · entradas bloqueadas':row.strategyStatus==='waiting_exposure'?'Esperando a quedar sin exposición':applied?'Estrategia aplicada':'Cambio pendiente de confirmación';
 const signal=row.strategySignal,signalRecent=recent&&signal&&Math.abs(now-Date.parse(signal.at))<=300_000;
 const learning=row.strategyLearning;
 return <div className="gs-observation">
  <p className={`gs-state ${applied?'confirmed':''}`} role="status">{state}</p>
  <div className="gs-revisions"><span>Solicitada: <b>{name(row.strategyId)}</b><small>Revisión {row.strategyRevision}</small></span><span>Confirmada: <b>{name(row.activeStrategyId)}</b><small>{row.activeStrategyRevision===null?'Sin revisión verificada':`Revisión ${row.activeStrategyRevision}`}{!recent?' · dato anterior':''}</small></span></div>
  <details className="gs-explanation"><summary>Calidad, señal y aprendizaje</summary>
   {signalRecent?<div className="gs-signal"><strong>{signal.quality===null?'Calidad técnica no disponible':`Calidad técnica: ${number(signal.quality)}%`}</strong><p>No es una probabilidad de ganar.</p><p>{signal.state==='executed'?'Entrada ejecutada':signal.state==='blocked'?'Señal bloqueada':'Señal candidata'} · {signal.side==='BUY'?'Compra':'Venta'}</p><time dateTime={signal.at}>{new Date(signal.at).toLocaleString('es-CO')}</time><p>{reasons[signal.reason]||`Motivo del motor: ${signal.reason.replaceAll('_',' ').toLowerCase()}`}</p><dl className="gs-components">{Object.entries(signal.components).map(([key,value])=><div key={key}><dt>{components[key]||key.replaceAll('_',' ')}</dt><dd>{number(value)}</dd></div>)}</dl><dl className="gs-signal-prices"><div><dt>Entrada</dt><dd>{number(signal.entry)}</dd></div><div><dt>SL</dt><dd>{number(signal.sl)}</dd></div><div><dt>TP</dt><dd>{number(signal.tp)}</dd></div><div><dt>Distancia SL / TP</dt><dd>{number(signal.slDistance)} / {number(signal.tpDistance)}</dd></div><div><dt>Pérdida estimada al SL</dt><dd>{signal.estimatedLoss!==null&&signal.currency?`${number(signal.estimatedLoss)} ${signal.currency}`:'No disponible'}</dd></div></dl><p>La pérdida estimada depende del lotaje, contrato y costes del bróker.</p></div>:<p>{signal?'Datos de señal anteriores; sin calidad vigente.':'En espera de señal. La calidad aparecerá cuando el motor publique datos.'}</p>}
   <div className="gs-learning"><strong>{!learning?'Aprendizaje sin datos verificados':learning.state==='validated'?`Modelo validado · versión ${learning.version}`:learning.state==='paused'?'Aprendizaje pausado':'Recogiendo muestras · reglas técnicas'}</strong>{learning&&<p>{learning.samples} muestras · {learning.validationSamples} de validación{!recent?' · último informe recibido':''}</p>}</div>
  </details>
 </div>;
}

export default function LabsStrategySelector({connection,connections,userId,admin=false,stale=false,busy=false,now=Date.now(),group=false,onBusyChange}){
 const rows=(connections||(connection?[connection]:[])).filter(row=>admin||!!userId&&(!row.userId||row.userId===userId));
 const scope=rows.map(row=>`${row.id}:${row.strategyRevision??0}`).join(',');
 const initial=rows.length===1?(rows[0].strategyId||'ranges'):'';
 const [choice,setChoice]=useState(initial),[saving,setSaving]=useState(false),[error,setError]=useState(''),[receipt,setReceipt]=useState(null);
 const pending=useRef(false),generation=useRef(0),id=useId();
 useEffect(()=>{generation.current++;setChoice(initial);setError('');setReceipt(null);},[scope,userId,admin]);
 useEffect(()=>()=>{generation.current++;},[]);
 if(!rows.length)return null;
 const compatible=canApplyLabsStrategy(choice,rows,{stale,now});
 const changed=!!choice&&rows.some(row=>(row.strategyId||'ranges')!==choice);
 async function save(){
  if(pending.current||busy||!compatible||!changed)return;
  const version=generation.current;pending.current=true;setSaving(true);setError('');setReceipt(null);onBusyChange?.(true);
  try{
   const result=await labsStrategies.setStrategies(choice,rows.map(row=>({connectionId:row.id,revision:row.strategyRevision??0})));
   if(version===generation.current)setReceipt(result);
  }catch(failure){if(version===generation.current)setError(failure.message);}
  finally{pending.current=false;setSaving(false);onBusyChange?.(false);}
 }
 return <section className={`gs-selector ${group?'gs-group':''}`} aria-labelledby={`${id}-title`}>
  <div className="gs-heading"><h3 id={`${id}-title`}>{group?'Estrategia para la selección':'Estrategia automática'}</h3><span>{group?`${rows.length} cuentas`:rows[0].accountType==='real'?'Cuenta real':'Cuenta demo'}</span></div>
  <fieldset className="gs-options" disabled={saving||busy}><legend className="gs-sr-only">{group?'Seleccionar estrategia para las cuentas seleccionadas':'Seleccionar estrategia de esta cuenta'}</legend>{LABS_STRATEGIES.map(option=><label key={option.id} className={choice===option.id?'selected':''}><input type="radio" name={`${id}-strategy`} value={option.id} checked={choice===option.id} onChange={()=>{setChoice(option.id);setError('');setReceipt(null);}}/><span><b>{option.name}</b><small>{option.summary}</small></span></label>)}</fieldset>
  <p className="gs-risk">Sweep y Runner: SL máximo de 10 unidades de precio; no es una pérdida máxima de USD10 de la cuenta. Las distancias de TP y break even también son movimientos de precio.</p>
  <p className="gs-note">El cambio espera si hay posiciones u órdenes. Conserva su gestión y tus pausas; no cierra posiciones ni cambia el SL/TP del formulario manual.</p>
  {(!compatible)&&<p className="gs-note">{rows.some(row=>row.strategySupported!==true)?'Actualización del EA pendiente. Puedes explorar las estrategias; para guardar esperamos compatibilidad reciente en cada cuenta.':'Sin confirmación reciente. Actualiza el estado para guardar una estrategia.'}</p>}
  <button className="gs-save" type="button" disabled={saving||busy||!compatible||!changed} onClick={save}>{saving?'Guardando solicitud…':group?'Guardar en la selección':'Guardar estrategia'}</button>
  {error&&<p className="gs-error" role="alert">{error}</p>}
  {receipt&&<p className="gs-receipt" role="status">Solicitud guardada para {receipt.results.length} {receipt.results.length===1?'cuenta':'cuentas'}. Esperando confirmación del EA; consulta el estado actualizado.</p>}
  {!group&&<StrategyObservation connection={rows[0]} now={now} stale={stale}/>}
 </section>;
}
