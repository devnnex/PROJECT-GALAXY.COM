import { useCallback, useEffect, useId, useRef, useState } from 'react';
import { ArrowRight, Atom, BarChart3, Check, CircleCheck, Cpu, Eye, EyeOff, FlaskConical, KeyRound, LoaderCircle, LockKeyhole, Pause, Play, PlugZap, RefreshCw, ShieldCheck, Unplug, X } from 'lucide-react';
import GalaxyLabsAnalyticsWorkspace from './GalaxyLabsAnalyticsWorkspace';
import { galaxyLabs, labsConnectionState, labsRemainingSeconds, canManageLabs } from '../services/galaxy-labs';
import { watchVisibleResource } from '../services/visible-refresh';
import '../galaxy-labs.css';
import '../galaxy-labs-navigation.css';

function useServerClock(state) {
  const anchor = useRef({ state: null, server: Date.now(), local: Date.now() });
  const [, tick] = useState(0);
  if (anchor.current.state !== state) {
    const local = Date.now(), server = Date.parse(state?.serverNow);
    anchor.current = { state, local: Number.isFinite(state?.receivedAt) ? state.receivedAt : local, server: Number.isFinite(server) ? server : local };
  }
  useEffect(() => { const timer = setInterval(() => tick((value) => value + 1), 1000); return () => clearInterval(timer); }, []);
  return anchor.current.server + Date.now() - anchor.current.local;
}

export function LabsCountdown({ connection, now, stale = false }) {
  const seconds = labsRemainingSeconds(connection, now);
  const days = seconds === null ? 0 : Math.floor(seconds / 86400);
  const clock = seconds === null ? 'Sin límite de tiempo' : `${days ? `${days}d ` : ''}${String(Math.floor(seconds % 86400 / 3600)).padStart(2, '0')}:${String(Math.floor(seconds % 3600 / 60)).padStart(2, '0')}:${String(seconds % 60).padStart(2, '0')}`;
  return <div className={`gl-countdown ${seconds === 0 ? 'expired' : ''}`}><small>{seconds === 0 ? 'Tiempo terminado' : 'Tiempo disponible'}{stale ? ' · estado sin verificar' : ''}</small><strong role="timer" aria-label="Tiempo disponible">{clock}</strong></div>;
}

function LaboratoryArt() {
  const id = useId().replace(/:/g, '');
  return <div className="gl-laboratory" aria-hidden="true">
    <div className="gl-art-orbit orbit-a" /><div className="gl-art-orbit orbit-b" />
    <svg className="gl-neural-map" viewBox="0 0 460 350" fill="none">
      <path d="M65 100L122 65L187 91L256 45L320 86L393 62M65 100L103 174L187 91L222 160L320 86L369 179L393 62M103 174L62 257L151 280L222 160L294 246L369 179L402 277M151 280L228 316L294 246L402 277" />
      {[[65,100],[122,65],[187,91],[256,45],[320,86],[393,62],[103,174],[222,160],[369,179],[62,257],[151,280],[294,246],[402,277],[228,316]].map(([cx,cy], i) => <circle key={i} cx={cx} cy={cy} r={i % 3 === 0 ? 3 : 2} className={`gl-node node-${i % 3}`} />)}
    </svg>
    <div className="gl-flask gl-flask-side"><div className="gl-flask-cap" /><div className="gl-flask-neck" /><div className="gl-flask-body"><div className="gl-fluid fluid-cyan"><i /><i /><i /></div><span className="gl-flask-reflection" /><b>Au</b></div><span className="gl-flask-base" /></div>
    <div className="gl-flask gl-flask-main"><div className="gl-flask-cap" /><div className="gl-flask-neck" /><div className="gl-flask-body"><div className="gl-fluid"><i /><i /><i /><i /></div><span className="gl-flask-reflection" /><div className="gl-flask-atom"><Atom strokeWidth={1.25} /></div><span className="gl-measure m1" /><span className="gl-measure m2" /><span className="gl-measure m3" /></div><span className="gl-flask-base" /></div>
    <div className="gl-art-tag gl-art-tag-a"><Cpu size={14} /><span>INTELIGENCIA<br /><b>EN EXPERIMENTACIÓN</b></span></div>
    <div className="gl-art-tag gl-art-tag-b"><span className="gl-particle-dot" />XAUUSD <span>·</span> M5</div>
    <div className="gl-platform-shadow" />
  </div>;
}

export function LabsCapacity({ state, loading = false, stale = false }) {
  const known = !loading && !stale && state?.capacity === 2;
  const occupied = known ? state.occupied : null;
  return <section className="gl-capacity" aria-labelledby="gl-capacity-title">
    <div className="gl-card-eyebrow"><FlaskConical size={15} /> LABORATORIO LIMITADO</div>
    <div className="gl-capacity-heading"><h2 id="gl-capacity-title">Solo dos lugares.<br />Una nueva órbita.</h2><span>{known ? `${occupied} de 2` : '— de 2'}<small>cupos ocupados</small></span></div>
    <div className="gl-slots" aria-label={known ? `${occupied} de 2 cupos ocupados` : 'Verificando disponibilidad'}>{[0, 1].map((index) => <div key={index} className={`gl-slot ${known ? index < occupied ? 'occupied' : 'available' : 'unknown'}`}><span className="gl-slot-number">0{index + 1}</span><FlaskConical size={24} /><span>{known ? index < occupied ? 'Cupo ocupado' : 'Cupo disponible' : 'Verificando cupo'}</span><i /></div>)}</div>
    <p className="gl-availability-counter" role="status">{known ? `${state.available} ${state.available === 1 ? 'cupo disponible' : 'cupos disponibles'}` : 'Verificando cupos disponibles'}</p>
    <p>Una cuenta por miembro. Demo y real comparten los dos cupos. Se asignan al confirmar tu solicitud.</p>
  </section>;
}

export function LabsConnectForm({ state, loading, stale, busy, onConnect = () => {} }) {
  const [reveal, setReveal] = useState(false), [consent, setConsent] = useState(false);
  const [accountType, setAccountType] = useState('demo'), [realConsent, setRealConsent] = useState(false);
  const password = useRef(null), form = useRef(null);
  const canConnect = !loading && !stale && !busy && state?.workerOnline === true && state.available > 0 && !state.connection;
  useEffect(() => { const input = password.current; return () => { if (input) input.value = ''; }; }, []);
  const submit = (event) => {
    event.preventDefault();
    if (!canConnect || !consent || (accountType === 'real' && !realConsent)) return;
    const login = String(form.current.elements.namedItem('login').value).trim();
    const secret = password.current.value;
    password.current.value = '';
    setReveal(false);
    onConnect({ login, password: secret, consent: true, accountType, realConsent: accountType === 'real' && realConsent });
  };
  const unavailable = loading || !state ? 'Verificando disponibilidad…' : stale ? 'Actualiza el estado para continuar' : !state.workerOnline ? 'Laboratorio temporalmente sin conexión' : state.available === 0 ? 'Los dos cupos están ocupados' : null;
  return <section className="gl-connect-card" aria-labelledby="gl-connect-title">
    <div className="gl-section-icon"><PlugZap size={22} /></div>
    <div className="gl-card-eyebrow">TU PRÓXIMO EXPERIMENTO</div>
    <h2 id="gl-connect-title">Conecta tu cuenta MT5</h2>
    <p className="gl-card-intro">El laboratorio prepara tu conexión y comprueba el bot antes de mostrarlo como operativo.</p>
    <div className="gl-fixed-settings"><span><b>{accountType === 'real' ? 'DerivSVG-Server' : 'Deriv-Demo'}</b><small>Servidor {accountType === 'real' ? 'real' : 'demo'}</small></span><span><b>XAUUSD</b><small>Oro</small></span><span><b>M5</b><small>Temporalidad</small></span></div>
    <form onSubmit={submit} ref={form} autoComplete="off" className="gl-connection-form">
      <label htmlFor="gl-account-type">Tipo de cuenta<select id="gl-account-type" name="accountType" value={accountType} disabled={!canConnect} onChange={(event) => { setAccountType(event.target.value); setConsent(false); setRealConsent(false); if (password.current) password.current.value = ''; setReveal(false); }}><option value="demo">Demo · Deriv-Demo</option><option value="real">Real · DerivSVG-Server</option></select></label>
      <label htmlFor="gl-account">Número de cuenta MT5<input id="gl-account" name="login" inputMode="numeric" pattern="[1-9][0-9]{0,17}" maxLength={18} autoComplete="off" placeholder={`Tu login de la cuenta ${accountType}`} required disabled={!canConnect} /></label>
      <label htmlFor="gl-password">Contraseña de trading de MT5<span className="gl-password-input"><KeyRound size={16} /><input id="gl-password" name="password" ref={password} type={reveal ? 'text' : 'password'} autoComplete="off" maxLength={256} placeholder={`Contraseña de tu cuenta ${accountType}`} required disabled={!canConnect} /><button type="button" aria-label={reveal ? 'Ocultar contraseña' : 'Mostrar contraseña'} aria-pressed={reveal} onClick={() => setReveal(!reveal)} disabled={!canConnect}>{reveal ? <EyeOff size={17} /> : <Eye size={17} />}</button></span><small>Usa la contraseña de trading de MT5, distinta de tu acceso a Deriv. La contraseña de inversor no permite operar.</small></label>
      <label className="gl-consent"><input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} disabled={!canConnect} required /><span>Autorizo al bot a realizar operaciones automáticas en mi <strong>cuenta {accountType}</strong> durante esta fase de laboratorio.</span></label>
      {accountType === 'real' && <label className="gl-consent gl-real-consent"><input name="realConsent" type="checkbox" checked={realConsent} onChange={(event) => setRealConsent(event.target.checked)} disabled={!canConnect} required /><span>Confirmo expresamente que esta es una <strong>cuenta real</strong> y autorizo operaciones con <strong>dinero real</strong>, con riesgo de pérdida de mis fondos.</span></label>}
      {unavailable && <p className="gl-availability-note" role="status">{unavailable}</p>}
      <button className="gl-primary-action" type="submit" disabled={!canConnect || !consent || (accountType === 'real' && !realConsent)}>{busy ? <><LoaderCircle size={17} className="gl-spin" />Enviando solicitud…</> : <>Conectar al laboratorio<ArrowRight size={17} /></>}</button>
    </form>
    <div className="gl-private-note"><LockKeyhole size={14} /><span>Conexión cifrada. Tu contraseña no se guarda en este navegador.</span></div>
  </section>;
}

export function LabsAccountPanel({ state, loading, stale, busy, onConnect, onAction, onRefresh, accountKey, now }) {
  if (state?.connection) return <LabsConnectionCard state={state} busy={busy} stale={stale} onAction={onAction} now={now} />;
  if (!loading && !stale && state?.capacity === 2 && state.available === 0) return <section className="gl-connect-card gl-full-card" aria-labelledby="gl-full-title">
    <div className="gl-section-icon"><FlaskConical size={25} /></div>
    <div className="gl-card-eyebrow">LOS DOS CUPOS ESTÁN OCUPADOS</div>
    <h2 id="gl-full-title">Laboratorio completo</h2>
    <p className="gl-card-intro">Los dos cupos están ocupados. No tienes una cuenta vinculada en este momento. Cuando se libere un lugar, podrás conectar tu cuenta desde aquí.</p>
    <div className="gl-full-orbits" aria-hidden="true"><span><FlaskConical size={30} /><i /></span><span><FlaskConical size={30} /><i /></span></div>
    <p className="gl-full-note">La disponibilidad se actualiza automáticamente. Los cupos no se reservan mientras esperas.</p>
    <button className="gl-secondary-action" type="button" disabled={busy} onClick={onRefresh}><RefreshCw size={16} />Comprobar disponibilidad</button>
    <div className="gl-private-note"><LockKeyhole size={14} /><span>Introduce tus datos de MT5 únicamente cuando haya un cupo disponible.</span></div>
  </section>;
  return <LabsConnectForm key={accountKey} state={state} loading={loading} stale={stale} busy={busy} onConnect={onConnect} />;
}

export function LabsConnectionCard({ state, busy, stale, onAction = () => {}, now = Date.now() }) {
  const connection = state.connection;
  const presentation = stale ? { key: 'reconnecting', label: 'Actualizando tu conexión', detail: 'No pudimos verificar el estado actual. Conservamos tu conexión mientras recuperamos la información.', tone: 'pending' } : labsConnectionState(state, now);
  const real = connection.accountType === 'real', expired = labsRemainingSeconds(connection, now) === 0;
  const verified = !stale && state.workerOnline && ['active', 'paused'].includes(presentation.key);
  const pending = ['pending', 'provisioning', 'disconnecting', 'pausing', 'reconnecting', 'expiry-pending'].includes(presentation.key);
  const problem = ({ AUTH_FAILED: 'El bróker no aceptó los datos de acceso. Revisa el login y la contraseña de trading.',
    ACCOUNT_NOT_DEMO: 'El tipo de cuenta no coincide con el servidor seleccionado.',
    ACCOUNT_TYPE_MISMATCH: 'El tipo de cuenta no coincide con el servidor seleccionado.',
    IDENTITY_MISMATCH: 'La cuenta conectada no coincide con la solicitud. No se habilitará el bot.',
    SYMBOL_UNAVAILABLE: 'XAUUSD no está disponible en esta cuenta.',
    TRADING_NOT_ALLOWED: 'La cuenta no permite operaciones automáticas. Comprueba que usaste la contraseña de trading.',
    INITIALIZATION_FAILED: 'No pudimos confirmar el inicio de la estrategia. El bot no se mostrará como operativo.',
    OPEN_POSITIONS: 'Hay posiciones u órdenes pendientes. El bot conserva la gestión de protección y el cupo sigue reservado hasta que finalicen.',
    REMOVAL_PENDING: 'Estamos comprobando que la cuenta haya quedado detenida antes de liberar su cupo.',
  })[connection.messageCode];
  return <section className={`gl-connection-card tone-${presentation.tone}`} aria-labelledby="gl-connection-title">
    <div className="gl-connection-top"><span className="gl-section-icon">{presentation.key === 'active' ? <CircleCheck size={24} /> : pending ? <LoaderCircle size={24} className="gl-spin" /> : <FlaskConical size={24} />}</span><span className={`gl-state-pill ${presentation.tone}`}><i />{presentation.key === 'active' ? `${real ? 'REAL' : 'DEMO'} ACTIVA` : presentation.key === 'paused' ? 'ENTRADAS PAUSADAS' : 'EN LABORATORIO'}</span></div>
    <div className="gl-card-eyebrow">TU CONEXIÓN PERSONAL</div>
    <h2 id="gl-connection-title" role="status" aria-live="polite">{presentation.label}</h2>
    <p className="gl-card-intro">{presentation.detail}</p>
    <div className="gl-account-summary"><span><small>Cuenta {real ? 'real' : 'demo'} MT5</small><strong>{String(connection.login || '—')}</strong></span><ShieldCheck size={25} /></div>
    <div className="gl-fixed-settings"><span><b>{real ? 'DerivSVG-Server' : 'Deriv-Demo'}</b><small>Servidor</small></span><span><b>XAUUSD</b><small>Instrumento</small></span><span><b>M5</b><small>Temporalidad</small></span></div>
    <LabsCountdown connection={connection} now={now} stale={stale} />
    {problem && <p className="gl-availability-note" role="status">{problem}</p>}
    <div className="gl-verification-steps" aria-label="Preparación del bot">{[['Solicitud registrada', true], ['Cuenta y estrategia verificadas', verified], ['Ejecución en el servidor', presentation.key === 'active']].map(([label, done], index) => <span key={label} className={done ? 'done' : ''}><i>{done ? <Check size={12} /> : index + 1}</i>{label}</span>)}</div>
    <div className="gl-connection-actions">{presentation.key === 'active' && <button className="gl-secondary-action" disabled={busy || !verified} onClick={() => onAction('pause')}><Pause size={16} />Pausar entradas</button>}{presentation.key === 'paused' && !expired && <button className="gl-primary-action" disabled={busy || !verified} onClick={() => onAction('resume')}><Play size={16} />Reanudar entradas</button>}{connection.desiredState !== 'disconnected' && <button className="gl-disconnect-action" disabled={busy} onClick={() => onAction('disconnect')}><Unplug size={15} />Desconectar cuenta {connection.login}</button>}</div>
    <div className="gl-private-note"><ShieldCheck size={15} /><span>Pausar entradas mantiene la gestión del stop y del trailing de las posiciones existentes.</span></div>
  </section>;
}

function DisconnectConfirmation({ connection, busy, onCancel, onConfirm }) {
  const panel = useRef(null);
  useEffect(() => {
    const previous = document.activeElement;
    panel.current?.focus();
    const key = (event) => {
      if (event.key === 'Escape' && !busy) onCancel();
      if (event.key !== 'Tab') return;
      const buttons = [...panel.current.querySelectorAll('button:not(:disabled)')];
      const first = buttons[0], last = buttons[buttons.length - 1];
      if (event.shiftKey && (document.activeElement === first || document.activeElement === panel.current)) { event.preventDefault(); last?.focus(); }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
    };
    document.addEventListener('keydown', key);
    return () => { document.removeEventListener('keydown', key); previous?.focus(); };
  }, [onCancel, busy]);
  return <div className="gl-confirm-overlay"><section className="gl-confirm-dialog" ref={panel} tabIndex={-1} role="dialog" aria-modal="true" aria-labelledby="gl-disconnect-title" aria-describedby="gl-disconnect-detail"><Unplug size={28} /><h2 id="gl-disconnect-title">¿Desconectar la cuenta {connection.login}?</h2><p id="gl-disconnect-detail">Solicitaremos detener nuevas entradas; el cambio requiere confirmación del servidor. Si hay posiciones abiertas, el bot mantendrá su protección hasta que se cierren. El cupo se libera al finalizar; desconectar no cierra operaciones inmediatamente.</p><div><button className="gl-secondary-action" disabled={busy} onClick={onCancel}>Conservar conexión</button><button className="gl-primary-action" disabled={busy} onClick={onConfirm}>{busy ? 'Solicitando…' : 'Solicitar desconexión'}</button></div></section></div>;
}

function AdminAccount({ connection, state, now, busy, stale, onDisconnect, onSetExpiry }) {
  const [minutes, setMinutes] = useState('60');
  const presentation = stale ? { label: 'Estado sin verificar', tone: 'pending' } : labsConnectionState({ ...state, connection }, now);
  const duration = Number(minutes), valid = Number.isInteger(duration) && duration >= 1 && duration <= 43200;
  const real = connection.accountType === 'real';
  return <article className="gl-admin-account">
    <div className="gl-admin-account-head"><div className="gl-admin-avatar" aria-hidden="true">{String(connection.username || connection.name || connection.email || '?').slice(0, 1).toUpperCase()}</div><div className="gl-admin-identity"><strong>{connection.username || connection.name || 'Miembro Galaxy'}</strong><span>{connection.email || 'Sin correo disponible'}</span></div><span className={`gl-mode-badge ${real ? 'real' : ''}`}>{real ? 'REAL' : 'DEMO'}</span></div>
    <div className="gl-admin-account-details"><div><small>Cuenta MT5</small><strong>{connection.login}</strong><span>{real ? 'DerivSVG-Server' : 'Deriv-Demo'} · XAUUSD / M5</span></div><span className={`gl-state-pill ${presentation.tone}`}><i />{presentation.label}</span></div>
    <LabsCountdown connection={connection} now={now} stale={stale} />
    {connection.expiresAt && !stale && ['pending', 'provisioning', 'reconnecting'].includes(presentation.key) && labsRemainingSeconds(connection, now) > 0 && <p className="gl-admin-expiry-note">Tiempo guardado; esperando confirmación del controlador.</p>}
    {labsRemainingSeconds(connection, now) === 0 && <p className="gl-admin-expiry-note">{presentation.key === 'paused' ? 'Pausa confirmada por el servidor.' : 'Pausa pendiente de confirmación del servidor.'} La gestión del stop y del trailing continúa.</p>}
    <form className="gl-admin-duration" onSubmit={(event) => { event.preventDefault(); if (valid && !stale && !busy) onSetExpiry(connection.id, duration * 60); }}><label htmlFor={`gl-expiry-${connection.id}`}>Asignar tiempo desde ahora <small>Minutos · máximo 30 días</small></label><div><input id={`gl-expiry-${connection.id}`} type="number" min="1" max="43200" step="1" required value={minutes} onChange={(event) => setMinutes(event.target.value)} disabled={busy || stale} /><button className="gl-secondary-action" type="submit" disabled={busy || stale || !valid}>Aplicar tiempo</button></div></form>
    <div className="gl-admin-account-actions"><button className="gl-disconnect-action" type="button" disabled={busy || stale || !connection.expiresAt} onClick={() => onSetExpiry(connection.id, null)}>Quitar límite de tiempo</button><button className="gl-disconnect-action" type="button" disabled={busy || stale || connection.desiredState === 'disconnected'} onClick={() => onDisconnect(connection)}><Unplug size={14} />Desconectar {connection.login}</button></div>
    <p className="gl-admin-time-note">Cambiar el tiempo no reanuda las entradas de una cuenta pausada.</p>
  </article>;
}

export function LabsAdminPanel({ user, state, adminState, stale, busy, now, onDisconnect = () => {}, onSetExpiry = () => {} }) {
  if (!canManageLabs(user, state)) return null;
  const verified = adminState?.canAdmin === true && Array.isArray(adminState.adminConnections);
  return <section className="gl-admin-panel" aria-labelledby="gl-admin-title"><div className="gl-admin-heading"><div><span className="gl-card-eyebrow"><ShieldCheck size={15} /> CONTROL DEL LABORATORIO</span><h2 id="gl-admin-title">Cuentas conectadas</h2><p>Dos cupos compartidos. Cada cuenta conserva la protección de sus operaciones al pausar entradas.</p></div><span>{verified && !stale ? `${adminState.adminConnections.length} / 2` : '— / 2'}</span></div>
    {stale || !verified ? <p className="gl-availability-note" role="status">No pudimos verificar la administración. Actualiza el estado para consultar las cuentas.</p> : <div className="gl-admin-grid">{adminState.adminConnections.length ? adminState.adminConnections.map((connection) => <AdminAccount key={connection.id} connection={connection} state={adminState} now={now} busy={busy} stale={stale} onDisconnect={onDisconnect} onSetExpiry={onSetExpiry} />) : <p className="gl-admin-empty">Aún no hay cuentas conectadas al laboratorio.</p>}</div>}
  </section>;
}

export default function GalaxyLabs({ user }) {
  const [state, setState] = useState(null), [loading, setLoading] = useState(true), [stale, setStale] = useState(false);
  const [busy, setBusy] = useState(false), [error, setError] = useState(''), [confirm, setConfirm] = useState(null);
  const [owner, setOwner] = useState(user?.id);
  const [adminState, setAdminState] = useState(null), [adminStale, setAdminStale] = useState(false);
  const [view, setView] = useState('laboratory');
  const now = useServerClock(state), adminNow = useServerClock(adminState);
  const alive = useRef(false), pending = useRef(false), revision = useRef(0), watcher = useRef(null);
  useEffect(() => {
    alive.current = true; revision.current++; pending.current = false;
    setState(null); setAdminState(null); setAdminStale(false); setLoading(true); setStale(false); setBusy(false); setError(''); setConfirm(false); setOwner(user?.id);
    setView('laboratory');
    const resource = watchVisibleResource({ interval: 5000,
      load: async () => {
        const version = revision.current;
        if (pending.current) return { skip: true };
        const next = await galaxyLabs.status();
        if (!canManageLabs(user, next)) return { version, next, admin: null };
        try { return { version, next, admin: await galaxyLabs.adminStatus() }; }
        catch { return { version, next, admin: null, adminError: true }; }
      },
      onData: ({ version, next, skip, admin, adminError }) => { if (!skip && version === revision.current && !pending.current) { setState(next); setAdminState(admin); setAdminStale(!!adminError); setLoading(false); setStale(false); } },
      onError: () => { if (!pending.current) { setStale(true); setAdminStale(true); setAdminState(null); setLoading(false); } },
    });
    watcher.current = resource;
    return () => { alive.current = false; revision.current++; resource.stop(); };
  }, [user?.id, user?.email]);
  const action = async (name, payload, target = state?.connection) => {
    if (pending.current) return;
    if (owner !== user?.id) return;
    if (name !== 'connect' && (!target?.id || target.id !== state?.connection?.id)) {
      setConfirm(null); setError('La conexión cambió. Revisa la cuenta vinculada antes de continuar.'); watcher.current?.refresh(); return;
    }
    pending.current = true; revision.current++; const version = revision.current; setBusy(true); setError('');
    try {
      const next = name === 'connect' ? await galaxyLabs.connect(payload) : await galaxyLabs[name](target.id);
      if (alive.current && version === revision.current) { setState(next); setStale(false); setLoading(false); setConfirm(false); }
    } catch (cause) {
      if (alive.current && version === revision.current) { setError(cause.message); setStale(true); setConfirm(false); }
    } finally {
      if (version === revision.current) { pending.current = false; revision.current++;
        if (alive.current) { setBusy(false); watcher.current?.refresh(); } }
    }
  };
  const requestAction = (name) => name === 'disconnect' ? setConfirm({ id: state.connection.id, login: state.connection.login }) : action(name);
  const closeConfirm = useCallback(() => setConfirm(false), []);
  const adminAction = async (name, connectionId, durationSeconds) => {
    if (pending.current) return;
    if (stale || adminStale || !canManageLabs(user, state) || adminState?.canAdmin !== true || !adminState.adminConnections.some((connection) => connection.id === connectionId)) {
      setError('La administración cambió. Actualiza el estado antes de continuar.'); setConfirm(false); watcher.current?.refresh(); return;
    }
    pending.current = true; revision.current++; const version = revision.current; setBusy(true); setError('');
    try {
      const next = name === 'disconnect' ? await galaxyLabs.adminDisconnect(connectionId) : await galaxyLabs.adminSetExpiry(connectionId, durationSeconds);
      if (alive.current && version === revision.current) { setAdminState(next); setAdminStale(false); setConfirm(false); }
    } catch (cause) {
      if (alive.current && version === revision.current) { setError(cause.message); setAdminState(null); setAdminStale(true); setConfirm(false); }
    } finally {
      if (version === revision.current) { pending.current = false; revision.current++; if (alive.current) { setBusy(false); watcher.current?.refresh(); } }
    }
  };
  const visibleState = owner === user?.id ? state : null;
  const adminAllowed = !stale && canManageLabs(user, visibleState);
  const activeView = adminAllowed ? view : 'laboratory';
  const switchTab = (event) => {
    if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key) || busy) return;
    event.preventDefault();
    const next = event.key === 'Home' ? 'laboratory' : event.key === 'End' ? 'analytics' : activeView === 'laboratory' ? 'analytics' : 'laboratory';
    setView(next); event.currentTarget.querySelector(`#gl-tab-${next}`)?.focus();
  };
  return <section className="gl-page" aria-labelledby="gl-title">
    <header className={`gl-hero ${activeView === 'analytics' ? 'gl-hero-compact' : ''}`}><div className="gl-hero-copy"><span className="gl-lab-label"><span />LABORATORIO GALAXY · DEMO Y REAL</span><h1 id="gl-title">Galaxy <em>Labs<span>.</span></em></h1><p className="gl-hero-lead">Donde las estrategias<br />se ponen a prueba.</p><p className="gl-hero-detail">Conecta tu cuenta y explora la ruptura de rangos en el oro. El bot trabaja en el servidor, incluso cuando tú te desconectas.</p><div className="gl-hero-tags"><span><Atom size={14} />Ruptura de rangos</span><span><ShieldCheck size={14} />Entorno experimental</span></div></div><LaboratoryArt /></header>
    {adminAllowed && <div className="gl-views" role="tablist" aria-label="Secciones privadas de Galaxy Labs" onKeyDown={switchTab}>{[['laboratory', 'Laboratorio', FlaskConical], ['analytics', 'Analytics', BarChart3]].map(([id, label, Icon]) => <button key={id} id={`gl-tab-${id}`} role="tab" aria-selected={activeView === id} aria-controls={`gl-panel-${id}`} tabIndex={activeView === id ? 0 : -1} disabled={busy} onClick={() => setView(id)}><Icon size={17} />{label}{id === 'analytics' && <span><LockKeyhole size={11} />Privado</span>}</button>)}</div>}
    <div className="gl-status-bar"><span className={`gl-lab-status ${!loading && !stale && visibleState?.workerOnline ? 'online' : ''}`}><i />{loading ? 'Comprobando laboratorio' : stale ? 'Estado sin verificar' : visibleState?.workerOnline ? 'Laboratorio disponible' : 'Laboratorio sin conexión'}</span><span>Demo / Real <b>·</b> XAUUSD <b>·</b> M5</span><button type="button" disabled={busy} onClick={() => watcher.current?.refresh()} aria-label="Actualizar estado del laboratorio"><RefreshCw size={15} />Actualizar</button></div>
    {error && <div className="gl-error-banner" role="alert"><ShieldCheck size={19} /><span>{error}</span><button aria-label="Cerrar aviso" type="button" onClick={() => setError('')}><X size={17} /></button></div>}
    {stale && !error && <div className="gl-sync-note" role="status">No pudimos actualizar el estado. Estamos reconectando; las nuevas conexiones permanecerán bloqueadas hasta verificarlo.</div>}
    {activeView === 'laboratory' ? <div id="gl-panel-laboratory" role={adminAllowed ? 'tabpanel' : undefined} aria-labelledby={adminAllowed ? 'gl-tab-laboratory' : undefined}><div className="gl-workspace"><LabsAccountPanel state={visibleState} loading={loading} stale={stale} busy={busy} accountKey={user?.id} now={now} onConnect={(payload) => action('connect', payload)} onAction={requestAction} onRefresh={() => watcher.current?.refresh()} /><aside className="gl-lab-aside"><LabsCapacity state={visibleState} loading={loading} stale={stale} /><section className="gl-protocol-card"><span className="gl-card-eyebrow"><Atom size={15} /> EL PROTOCOLO LABS</span><h2>Una conexión.<br />Tres comprobaciones.</h2><ol><li><span>01</span><div><strong>Tu cuenta, verificada</strong><p>Confirmamos el tipo de cuenta, su servidor y los permisos para operar.</p></div></li><li><span>02</span><div><strong>El bot, preparado</strong><p>Cargamos la estrategia de XAUUSD M5 en tu entorno independiente.</p></div></li><li><span>03</span><div><strong>La ejecución, confirmada</strong><p>Solo mostramos “Bot operativo” con una confirmación reciente del servidor.</p></div></li></ol></section></aside></div>
    <LabsAdminPanel user={user} state={visibleState} adminState={owner === user?.id ? adminState : null} stale={stale || adminStale} busy={busy} now={adminNow} onDisconnect={(connection) => setConfirm({ id: connection.id, login: connection.login, admin: true })} onSetExpiry={(id, seconds) => adminAction('expiry', id, seconds)} />
    </div> : <div id="gl-panel-analytics" role="tabpanel" aria-labelledby="gl-tab-analytics"><GalaxyLabsAnalyticsWorkspace key={user.id} user={user} /></div>}
    <footer className="gl-footer"><FlaskConical size={18} /><p><strong>Estamos en laboratorio.</strong> Las cuentas reales operan con dinero real y pueden perder fondos. Los resultados de las pruebas no garantizan rendimiento futuro.</p><span>GALAXY LABS / EXPERIMENTAL</span></footer>
    {confirm && owner === user?.id && (!confirm.admin || canManageLabs(user, visibleState)) && <DisconnectConfirmation connection={confirm} busy={busy} onCancel={closeConfirm} onConfirm={() => confirm.admin ? adminAction('disconnect', confirm.id) : action('disconnect', undefined, confirm)} />}
  </section>;
}
