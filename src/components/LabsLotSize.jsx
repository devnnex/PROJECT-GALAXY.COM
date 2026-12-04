import { useEffect, useId, useState } from 'react';
import { Check, SlidersHorizontal } from 'lucide-react';
import '../galaxy-labs-lot-size.css';

export function parseLabsLotSize(text) {
  const value = String(text ?? '').trim().replace(',', '.');
  if (!value) return { valid: true, value: null };
  if (!/^\d+(?:\.\d{0,8})?$/.test(value)) return { valid: false };
  const number = Number(value);
  return Number.isFinite(number) && number > 0 && number <= 1000000 ? { valid: true, value: number } : { valid: false };
}

export default function LabsLotSize({ connection, enabled, busy, onSubmit }) {
  const [text, setText] = useState(connection.lotSize == null ? '' : String(connection.lotSize));
  const inputId = useId(), noteId = useId();
  useEffect(() => { setText(connection.lotSize == null ? '' : String(connection.lotSize)); }, [connection.id, connection.lotSize]);
  if (!connection.lastHeartbeatAt && connection.lotSizeSupported !== true) return null;
  const parsed = parseLabsLotSize(text), saved = connection.lotSize ?? null;
  const allowed = enabled && !busy && connection.lotSizeSupported === true;
  const limits = ['volumeMin', 'volumeMax', 'volumeStep'].every(key => typeof connection[key] === 'number' && Number.isFinite(connection[key]) && connection[key] > 0);
  return <form className="gl-lot-size" aria-label="Configurar lotaje del bot" onSubmit={event => { event.preventDefault(); if (allowed && parsed.valid && parsed.value !== saved) onSubmit({ lotSize: parsed.value }); }}>
    <div className="gl-lot-heading"><SlidersHorizontal size={16} /><h3>Lotaje del bot</h3><span>{saved === null ? 'ESTRATEGIA' : 'PERSONALIZADO'}</span></div>
    <label htmlFor={inputId}>Lotaje solicitado <small>Opcional</small></label>
    <div className="gl-lot-editor"><input id={inputId} type="text" inputMode="decimal" maxLength={16} autoComplete="off" value={text} onChange={event => setText(event.target.value)} placeholder="Vacío: estrategia actual" disabled={!allowed} aria-invalid={!parsed.valid} aria-describedby={noteId} /><button className="gl-secondary-action" type="submit" disabled={!allowed || !parsed.valid || parsed.value === saved}>Guardar lotaje</button></div>
    <p id={noteId}>Si lo dejas vacío, se conserva el cálculo original. Se aplica a las próximas entradas; no cambia operaciones abiertas. El lote final puede reducirse por los límites de riesgo o margen de la estrategia.</p>
    {limits && <small className="gl-lot-limits">Deriv · Mín. {connection.volumeMin} · Máx. {connection.volumeMax} · Paso {connection.volumeStep}</small>}
    {!parsed.valid && <p role="alert" className="gl-lot-invalid">Escribe un número mayor que cero, con un máximo de 8 decimales, o deja el campo vacío.</p>}
    <div className="gl-lot-footer"><span className={connection.lotSizeApplied === true && enabled ? 'is-applied' : ''} role="status">{connection.lotSizeApplied === true && enabled ? <><Check size={13} />{saved === null ? 'Estrategia original confirmada' : `Lotaje ${saved} confirmado por el bot`}</> : connection.lotSizeSupported !== true ? 'Esperando actualización del bot' : 'Esperando confirmación del bot'}</span>{saved !== null && <button type="button" onClick={() => { if (allowed) { setText(''); onSubmit({ lotSize: null }); } }} disabled={!allowed}>Usar estrategia</button>}</div>
  </form>;
}
