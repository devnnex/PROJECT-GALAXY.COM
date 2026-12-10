import { LoaderCircle, Pause, Play, ShieldCheck } from 'lucide-react';
import '../labs-global-automation.css';

export default function LabsGlobalAutomation({ allowed = false, control, stale = false, busy = false, onToggle = () => {} }) {
  if (!allowed) return null;
  const verified = !!control && !stale;
  const paused = control?.paused === true;
  const applying = verified && control.revision > 0 && control.pending > 0;
  return <section className={`gl-global-automation ${paused ? 'is-paused' : ''}`} aria-labelledby="gl-global-title">
    <span className="gl-global-icon"><ShieldCheck size={21} /></span>
    <div className="gl-global-copy"><span>CONTROL EXCLUSIVO / ELKIN</span><h2 id="gl-global-title">Todas las cuentas de Galaxy Labs</h2>
      <p>{!verified ? 'Actualiza el estado para verificar el control global.' : paused ? 'Pausa persistente de entradas, también para nuevas conexiones. Las operaciones abiertas conservan su gestión.' : 'Pausa o reanuda las entradas de todas las cuentas conectadas desde un solo lugar.'}</p>
      {verified && <div className="gl-global-state" role="status"><i />{paused ? applying ? 'Aplicando pausa' : 'Pausa global activa' : applying ? 'Aplicando reanudación' : 'Sin bloqueo global'}{control.revision > 0 && control.total > 0 && <span> · {control.confirmed} / {control.total} confirmadas por MT5</span>}</div>}
      {verified && !paused && control.excluded > 0 && <small>Las cuentas vencidas o en desconexión conservan sus restricciones.</small>}
    </div>
    <button type="button" className="gl-global-toggle" disabled={busy || !verified} onClick={() => onToggle(!paused, control.revision)}>
      {busy ? <LoaderCircle size={16} className="gl-spin" /> : paused ? <Play size={16} /> : <Pause size={16} />}{paused ? 'Reanudar todos' : 'Pausar todos'}
    </button>
  </section>;
}
