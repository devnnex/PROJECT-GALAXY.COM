import { useCallback, useEffect, useId, useRef, useState } from 'react';
import { ArrowRight, Atom, BarChart3, Bot, Check, CircleCheck, Clock3, Cog, Eye, EyeOff, FlaskConical, KeyRound, LoaderCircle, LockKeyhole, Pause, Play, PlugZap, RefreshCw, ShieldCheck, Unplug, X } from 'lucide-react';
import GalaxyLabsAnalyticsWorkspace from './GalaxyLabsAnalyticsWorkspace';
import GalaxyLaboratoryArt from './GalaxyLaboratoryArt';
import LabsCredentialCorrection from './LabsCredentialCorrection';
import LabsLotSize from './LabsLotSize';
import LabsStrategySelector from './LabsStrategySelector';
import TradeManagement from './TradeManagement';
import LabsRealRiskRules from './LabsRealRiskRules';
import MacroNewsDashboard from './MacroNewsDashboard';
import LabsGlobalAutomation from './LabsGlobalAutomation';
import {BROKERS} from '../../supabase/functions/galaxy-labs/brokers';
import LabsFleetDesk from './LabsFleetDesk';
import { galaxyLabs, labsConnectionState, labsRemainingSeconds, canManageLabs, hasLabsCapacity } from '../services/galaxy-labs';
import { watchVisibleResource } from '../services/visible-refresh';
import { lockAppScroll } from '../services/lock-app-scroll';
import '../galaxy-labs.css';
import '../galaxy-labs-navigation.css';
import '../galaxy-labs-slots.css';
import '../galaxy-labs-consent.css';
import '../galaxy-labs-accounts.css';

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

const slotStates = new Set(['available', 'pending', 'provisioning', 'active', 'paused', 'disconnecting', 'error', 'reconnecting']);

function validAdminSnapshot(user, state, adminState, stale, now) {
  if (stale || !canManageLabs(user, state) || adminState?.canAdmin !== true || !hasLabsCapacity(adminState)
    || adminState.capacity !== state?.capacity || !Array.isArray(adminState.adminConnections)
    || adminState.adminConnections.length !== adminState.occupied
    || !Number.isFinite(Date.parse(adminState.serverNow)) || Math.abs(now - Date.parse(adminState.serverNow)) > 30_000) return false;
  const slots = new Set(), identities = new Set();
  return adminState.adminConnections.every((row) => {
    if (!Number.isInteger(row.slot) || row.slot < 1 || row.slot > state.capacity || typeof row.id !== 'string' || !row.id
      || slots.has(row.slot) || identities.has(row.id)) return false;
    slots.add(row.slot); identities.add(row.id); return true;
  });
}

export function LabsSlotBot({ active = false }) {
  return <span className={`gl-slot-bot ${active ? 'is-powered' : ''}`} aria-hidden="true"><Bot className="gl-slot-bot-face" strokeWidth={1.45} /><Cog className="gl-slot-bot-gear" strokeWidth={1.6} /></span>;
}

export function LabsCapacity({ state, user, adminState, adminStale = false, loading = false, stale = false, busy = false, now = Date.now(), onInspect = () => {} }) {
  const known = !loading && !stale && hasLabsCapacity(state);
  const capacity = known ? state.capacity : null;
  const occupied = known ? state.occupied : null;
  const metadata = known && Array.isArray(state.slots) && state.slots.length === capacity
    && state.slots.every((slot) => Number.isInteger(slot.slot) && slot.slot >= 1 && slot.slot <= capacity && slotStates.has(slot.status))
    && new Set(state.slots.map((slot) => slot.slot)).size === capacity
    && state.slots.filter((slot) => slot.status !== 'available').length === occupied;
  const adminTime = Date.parse(adminState?.serverNow);
  const verifiedAdmin = known && Math.abs(now - adminTime) <= 30_000 && validAdminSnapshot(user, state, adminState, stale || adminStale, now);
  const snapshotTime = Date.parse(state?.serverNow);
  const snapshotFresh = Number.isFinite(snapshotTime) && Math.abs(now - snapshotTime) <= 30_000;
  const slots = known ? Array.from({ length: capacity }, (_, index) => {
    const number = index + 1;
    const item = metadata ? state.slots.find((row) => row.slot === number) : null;
    const account = verifiedAdmin ? adminState.adminConnections.find((row) => row.slot === number) : null;
    let status = item?.status || (occupied === 0 ? 'available' : occupied === capacity ? 'pending' : 'unknown');
    if (status === 'active' || status === 'paused') {
      if (!state.workerOnline || !snapshotFresh) status = 'reconnecting';
      else if (account) status = labsConnectionState({ ...adminState, connection: account }, now)?.key || 'reconnecting';
    }
    const active = status === 'active';
    const label = ({ available: 'Disponible', pending: 'Reservado', provisioning: 'Iniciando', active: 'Activo', paused: 'En pausa', disconnecting: 'Retirando', error: 'Revisar conexión', reconnecting: 'Verificando', pausing: 'Pausando', 'expiry-pending': 'Pausa pendiente', unknown: 'Sin verificar' })[status] || 'Verificando';
    return { number, status, active, label, account, occupied: item ? item.status !== 'available' : occupied === capacity,
      inspectable: metadata && !!account && item.status !== 'available' };
  }) : [];
  return <section className="gl-capacity" aria-labelledby="gl-capacity-title">
    <div className="gl-card-eyebrow"><FlaskConical size={15} /> LABORATORIO LIMITADO</div>
    <div className="gl-capacity-heading"><h2 id="gl-capacity-title">Tu próxima órbita.<br />Un lugar en Labs.</h2><span>{known ? `${occupied} de ${capacity}` : '—'}<small>{known ? 'cupos ocupados' : 'verificando cupos'}</small></span></div>
    {known ? <div className={`gl-slots gl-server-slots ${capacity > 2 ? 'gl-slots-expanded' : ''}`} aria-label={`${occupied} de ${capacity} cupos ocupados`}>{slots.map((slot) => {
      const Tag = slot.inspectable ? 'button' : 'div';
      return <Tag key={slot.number} type={slot.inspectable ? 'button' : undefined} disabled={slot.inspectable ? busy : undefined} className={`gl-slot gl-server-slot ${slot.occupied ? 'occupied' : slot.status === 'available' ? 'available' : 'unknown'} state-${slot.status} ${slot.inspectable ? 'is-inspectable' : ''}`} data-slot={slot.number} aria-label={`Cupo ${String(slot.number).padStart(2, '0')}: ${slot.label}${slot.inspectable ? '. Ver detalles de la cuenta' : ''}`} onClick={slot.inspectable ? () => onInspect(slot.account.id) : undefined}>
        <span className="gl-slot-number">{String(slot.number).padStart(2, '0')}</span><LabsSlotBot active={slot.active} />
        <span className="gl-slot-schedule">24/7</span><span className="gl-slot-health"><i />{slot.label}</span>
        <span className="gl-slot-occupancy">{slot.occupied ? 'Cupo ocupado' : slot.status === 'available' ? 'Cupo disponible' : 'Estado por confirmar'}</span>
        {slot.inspectable && <span className="gl-slot-open">Ver detalles <ArrowRight size={10} /></span>}
      </Tag>;
    })}</div> : <div className="gl-capacity-checking"><LoaderCircle size={18} className="gl-spin" />Verificando cupos</div>}
    <p className="gl-availability-counter" role="status">{known ? `${state.available} ${state.available === 1 ? 'cupo disponible' : 'cupos disponibles'}` : 'Verificando cupos disponibles'}</p>
    <p>Hasta tres cuentas por miembro. Demo, real y fondeo MT5 comparten los cupos. Se asignan al confirmar tu solicitud.</p>
  </section>;
}

export function LabsConnectForm({ state, loading, stale, busy, onConnect = () => {} }) {
  const [reveal, setReveal] = useState(false), [consent, setConsent] = useState(false);
  const [accountType, setAccountType] = useState('demo'), [realConsent, setRealConsent] = useState(false);
  const [broker,setBroker]=useState('deriv'),[purpose,setPurpose]=useState('demo');
  const password = useRef(null), form = useRef(null);
  const canConnect = !loading && !stale && !busy && hasLabsCapacity(state) && state.workerOnline === true && state.available > 0 && (state.connections?.length ?? (state.connection?1:0)) < 3;
  useEffect(() => { const input = password.current; return () => { if (input) input.value = ''; }; }, []);
  const submit = (event) => {
    event.preventDefault();
    if (!canConnect || !consent || (accountType === 'real' && !realConsent)) return;
    const login = String(form.current.elements.namedItem('login').value).trim();
    const secret = password.current.value;
    password.current.value = '';
    setReveal(false);
    onConnect({ login, password: secret, consent: true, accountType, broker, accountPurpose:purpose, server:broker==='deriv'?(accountType==='real'?'DerivSVG-Server':'Deriv-Demo'):String(form.current.elements.namedItem('server').value).trim(),symbol:broker==='deriv'?'XAUUSD':String(form.current.elements.namedItem('symbol').value).trim(), realConsent: accountType === 'real' && realConsent });
  };
  const unavailable = loading || !hasLabsCapacity(state) ? 'Verificando disponibilidad…' : stale ? 'Actualiza el estado para continuar' : !state.workerOnline ? 'Laboratorio temporalmente sin conexión' : state.available === 0 ? 'Todos los cupos están ocupados' : null;
  return <section className="gl-connect-card" aria-labelledby="gl-connect-title">
    <div className="gl-section-icon"><PlugZap size={22} /></div>
    <div className="gl-card-eyebrow">TU PRÓXIMO EXPERIMENTO</div>
    <h2 id="gl-connect-title">Conecta tu cuenta MT5</h2>
    <p className="gl-card-intro">El laboratorio prepara tu conexión y comprueba el bot antes de mostrarlo como operativo.</p>
    <div className="gl-fixed-settings"><span><b>{broker==='deriv'?(accountType === 'real' ? 'DerivSVG-Server' : 'Deriv-Demo'):'Servidor MT5'}</b><small>Servidor {accountType === 'real' ? 'real' : 'demo'}</small></span><span><b>XAUUSD</b><small>Oro</small></span><span><b>M5</b><small>Temporalidad</small></span></div>
    <form onSubmit={submit} ref={form} autoComplete="off" className="gl-connection-form">
      <label htmlFor="gl-broker">Bróker / proveedor<select id="gl-broker" value={broker} disabled={!canConnect} onChange={event=>{setBroker(event.target.value);setPurpose(['ftmo','fundingpips'].includes(event.target.value)?'funded':'demo');setAccountType('demo');setConsent(false);setRealConsent(false);if(password.current)password.current.value='';}}>{BROKERS.map(value=><option key={value.id} value={value.id}>{value.label}</option>)}</select></label>
      {broker!=='deriv'&&<><label htmlFor="gl-server">Servidor exacto de MT5<input id="gl-server" name="server" maxLength={80} placeholder="Cópialo de los datos de acceso de tu cuenta" required disabled={!canConnect}/></label><label htmlFor="gl-symbol">Símbolo de oro<input id="gl-symbol" name="symbol" defaultValue="XAUUSD" maxLength={18} required disabled={!canConnect}/><small>El nombre exacto en MT5; por ejemplo, XAUUSD, XAUUSD.r o GOLD.</small></label><label htmlFor="gl-purpose">Uso de la cuenta<select id="gl-purpose" value={purpose} disabled={!canConnect} onChange={event=>setPurpose(event.target.value)}><option value="demo">Demo / práctica</option><option value="live">Cuenta real</option><option value="funded">Fondeo / evaluación</option></select></label><p className="gl-availability-note">Debe ser una cuenta MetaTrader 5. El sistema confirma servidor, símbolo y permisos antes de habilitar operaciones. Usa el modo de acceso que indique tu proveedor.</p></>}
      <label htmlFor="gl-account-type">Tipo de cuenta<select id="gl-account-type" name="accountType" value={accountType} disabled={!canConnect} onChange={(event) => { setAccountType(event.target.value); if(purpose!=='funded')setPurpose(event.target.value==='real'?'live':'demo'); setConsent(false); setRealConsent(false); if (password.current) password.current.value = ''; setReveal(false); }}><option value="demo">{broker==='deriv'?'Demo · Deriv-Demo':'Demo MT5 / fondeo'}</option><option value="real">{broker==='deriv'?'Real · DerivSVG-Server':'Real MT5'}</option></select></label>
      <label htmlFor="gl-account">Número de cuenta MT5<input id="gl-account" name="login" inputMode="numeric" pattern="[1-9][0-9]{0,17}" maxLength={18} autoComplete="off" placeholder={`Tu login de la cuenta ${accountType}`} required disabled={!canConnect} /></label>
      <label htmlFor="gl-password">Contraseña de trading de MT5<span className="gl-password-input"><KeyRound size={16} /><input id="gl-password" name="password" ref={password} type={reveal ? 'text' : 'password'} autoComplete="off" maxLength={256} placeholder={`Contraseña de tu cuenta ${accountType}`} required disabled={!canConnect} /><button type="button" aria-label={reveal ? 'Ocultar contraseña' : 'Mostrar contraseña'} aria-pressed={reveal} onClick={() => setReveal(!reveal)} disabled={!canConnect}>{reveal ? <EyeOff size={17} /> : <Eye size={17} />}</button></span><small>Usa la contraseña de trading de MT5, distinta de tu acceso al área de cliente del bróker. La contraseña de inversor no permite operar.</small></label>
      <label className="gl-consent"><input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} disabled={!canConnect} required /><span>Autorizo al bot a realizar operaciones automáticas en mi <strong>cuenta {accountType}</strong> durante esta fase de laboratorio.</span></label>
      {accountType === 'real' && <label className="gl-consent gl-real-consent"><input name="realConsent" type="checkbox" checked={realConsent} onChange={(event) => setRealConsent(event.target.checked)} disabled={!canConnect} required /><span>Confirmo expresamente que esta es una <strong>cuenta real</strong> y autorizo operaciones con <strong>dinero real</strong>, con riesgo de pérdida de mis fondos.</span></label>}
      {accountType === 'real' && <LabsRealRiskRules preview />}
      {unavailable && <p className="gl-availability-note" role="status">{unavailable}</p>}
      <button className="gl-primary-action" type="submit" disabled={!canConnect || !consent || (accountType === 'real' && !realConsent)}>{busy ? <><LoaderCircle size={17} className="gl-spin" />Enviando solicitud…</> : <>Conectar al laboratorio<ArrowRight size={17} /></>}</button>
    </form>
    <div className="gl-private-note"><LockKeyhole size={14} /><span>Conexión cifrada. Tu contraseña no se guarda en este navegador.</span></div>
  </section>;
}

export function LabsAccountPanel({ state, loading, stale, busy, onConnect, onAction, onRefresh, accountKey, now }) {
  if (state?.connection) return <LabsConnectionCard state={state} busy={busy} stale={stale} onAction={onAction} now={now} accountKey={accountKey} />;
  if (!loading && !stale && hasLabsCapacity(state) && state.available === 0) return <section className="gl-connect-card gl-full-card" aria-labelledby="gl-full-title">
    <div className="gl-section-icon"><FlaskConical size={25} /></div>
    <div className="gl-card-eyebrow">TODOS LOS CUPOS ESTÁN OCUPADOS</div>
    <h2 id="gl-full-title">Laboratorio completo</h2>
    <p className="gl-card-intro">Todos los cupos están ocupados. No tienes una cuenta vinculada en este momento. Cuando se libere un lugar, podrás conectar tu cuenta desde aquí.</p>
    <div className="gl-full-orbits" aria-hidden="true"><span><FlaskConical size={30} /><i /></span><span><FlaskConical size={30} /><i /></span></div>
    <p className="gl-full-note">La disponibilidad se actualiza automáticamente. Los cupos no se reservan mientras esperas.</p>
    <button className="gl-secondary-action" type="button" disabled={busy} onClick={onRefresh}><RefreshCw size={16} />Comprobar disponibilidad</button>
    <div className="gl-private-note"><LockKeyhole size={14} /><span>Introduce tus datos de MT5 únicamente cuando haya un cupo disponible.</span></div>
  </section>;
  return <LabsConnectForm key={accountKey} state={state} loading={loading} stale={stale} busy={busy} onConnect={onConnect} />;
}

export function LabsConnectionCard({ state, busy, stale, onAction = () => {}, now = Date.now(), accountKey }) {
  const [tradeMode,setTradeMode]=useState('');
  const connection = state.connection;
  const presentation = stale ? { key: 'reconnecting', label: 'Actualizando tu conexión', detail: 'No pudimos verificar el estado actual. Conservamos tu conexión mientras recuperamos la información.', tone: 'pending' } : tradePresentation(labsConnectionState(state, now),tradeMode);
  const real = connection.accountType === 'real', expired = labsRemainingSeconds(connection, now) === 0;
  const verified = !stale && state.workerOnline && ['active', 'paused'].includes(presentation.key);
  const pending = ['pending', 'provisioning', 'disconnecting', 'pausing', 'reconnecting', 'expiry-pending'].includes(presentation.key);
  const problem = ({ AUTH_FAILED: 'Usa la contraseña de trading de tu cuenta MT5; la contraseña de tu perfil Galaxy no sirve para conectar el bot.',
    ACCOUNT_NOT_DEMO: 'El tipo de cuenta no coincide con el servidor seleccionado.',
    ACCOUNT_TYPE_MISMATCH: 'El tipo de cuenta no coincide con el servidor seleccionado.',
    IDENTITY_MISMATCH: 'La cuenta conectada no coincide con la solicitud. No se habilitará el bot.',
    SYMBOL_UNAVAILABLE: 'XAUUSD no está disponible en esta cuenta.',
    TRADING_NOT_ALLOWED: 'La cuenta no permite operaciones automáticas. Comprueba que usaste la contraseña de trading.',
    LOT_SIZE_INVALID: 'Deriv no permite el lotaje solicitado. Corrígelo en el campo de lotaje o selecciona Usar estrategia.',
    CREDENTIALS_LOCKED: 'Esta conexión ya registró actividad. No reiniciaremos su entorno al corregir el acceso; solicita asistencia al administrador.',
    INITIALIZATION_FAILED: 'No pudimos confirmar el inicio de la estrategia. El bot no se mostrará como operativo.',
    OPEN_POSITIONS: 'Hay posiciones u órdenes pendientes. El bot conserva la gestión de protección y el cupo sigue reservado hasta que finalicen.',
    REMOVAL_PENDING: 'Estamos comprobando que la cuenta haya quedado detenida antes de liberar su cupo.',
  })[connection.messageCode];
  return <section className={`gl-connection-card tone-${presentation.tone}`} aria-labelledby="gl-connection-title">
    <div className="gl-connection-top"><span className="gl-section-icon">{presentation.key === 'active' ? <CircleCheck size={24} /> : pending ? <LoaderCircle size={24} className="gl-spin" /> : <FlaskConical size={24} />}</span>{presentation.key === 'active' ? <button type="button" className="gl-connected-status" aria-label="Conectado: bot operativo" aria-disabled="true"><i />Conectado<Check size={15} /></button> : <span className={`gl-state-pill ${presentation.tone}`}><i />{presentation.key === 'paused' ? 'ENTRADAS PAUSADAS' : 'EN LABORATORIO'}</span>}</div>
    <div className="gl-card-eyebrow">TU CONEXIÓN PERSONAL</div>
    <h2 id="gl-connection-title" role="status" aria-live="polite">{presentation.label}</h2>
    <p className="gl-card-intro">{presentation.detail}</p>
    <div className="gl-account-summary"><span><small>Cuenta {real ? 'real' : 'demo'} MT5</small><strong>{String(connection.login || '—')}</strong></span><ShieldCheck size={25} /></div>
    <div className="gl-connection-actions">{presentation.key === 'active' && <button className="gl-secondary-action" disabled={busy || !verified} onClick={() => onAction('pause')}><Pause size={16} />Pausar entradas</button>}{presentation.key === 'paused' && !expired && <button className="gl-primary-action" disabled={busy || !verified} onClick={() => onAction('resume')}><Play size={16} />Reanudar entradas</button>}{connection.desiredState !== 'disconnected' && <button className="gl-disconnect-action" disabled={busy} onClick={() => onAction('disconnect')}><Unplug size={15} />Desconectar cuenta {connection.login}</button>}</div>
    <div className="gl-fixed-settings"><span><b>{real ? 'DerivSVG-Server' : 'Deriv-Demo'}</b><small>Servidor</small></span><span><b>XAUUSD</b><small>Instrumento</small></span><span><b>M5</b><small>Temporalidad</small></span></div>
    <LabsCountdown connection={connection} now={now} stale={stale} />
    {real && <details className="gl-settings-disclosure"><summary><ShieldCheck size={16} />Reglas de riesgo de tu cuenta real</summary><LabsRealRiskRules connection={connection} fresh={!stale && state.workerOnline && Math.abs(now - Date.parse(connection.lastHeartbeatAt)) <= 30_000} /></details>}
    {(connection.lastHeartbeatAt || connection.lotSizeSupported === true) && <details className="gl-settings-disclosure" open={connection.messageCode === 'LOT_SIZE_INVALID' || undefined}><summary><Cog size={16} />Configurar lotaje del bot</summary><LabsLotSize connection={connection} enabled={connection.desiredState !== 'disconnected' && (verified || !stale && state.workerOnline && connection.messageCode === 'LOT_SIZE_INVALID' && Math.abs(now - Date.parse(connection.lastHeartbeatAt)) <= 30_000)} busy={busy} onSubmit={(payload) => onAction('setLotSize', payload)} /></details>}
    <LabsStrategySelector connection={connection} userId={accountKey} stale={stale} busy={busy} now={now} />
    <TradeManagement scope={connection.id} admin={state.canAdmin===true} onMode={setTradeMode}/>
    {problem && <p className="gl-availability-note" role="status">{problem}</p>}
    <div className="gl-verification-steps" aria-label="Preparación del bot">{[['Solicitud registrada', true], ['Cuenta y estrategia verificadas', verified], ['Ejecución en el servidor', presentation.key === 'active']].map(([label, done], index) => <span key={label} className={done ? 'done' : ''}><i>{done ? <Check size={12} /> : index + 1}</i>{label}</span>)}</div>
    <LabsCredentialCorrection connection={connection} busy={busy} stale={stale} onSubmit={(payload) => onAction('updateCredentials', payload)} />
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

function tradePresentation(base,mode){
  if(base?.key!=='active')return base;
  const changed={PAUSED:['Bot pausado','La pausa de Elkin se mantiene hasta reanudar.'],MANUAL:['Manual · automático en pausa','La gestión automática espera a que termine la operación manual.'],VERIFYING:['Verificando operación','Se está verificando el estado antes de permitir más entradas.'],ACCOUNT_PAUSED:['Entradas pausadas','La cuenta conserva su pausa y la gestión de posiciones.']}[mode];
  return changed?{...base,label:changed[0],detail:changed[1],tone:mode==='VERIFYING'?'pending':'paused'}:base;
}
function AdminAccount({ connection, state, now, busy, stale, onDisconnect, onSetExpiry, compactIdentity = false }) {
  const [tradeMode,setTradeMode]=useState('');
  const [minutes, setMinutes] = useState('60');
  const expiryInput = `gl-expiry-${connection.id}-${useId().replace(/:/g, '')}`;
  const presentation = stale ? { label: 'Estado sin verificar', tone: 'pending' } : tradePresentation(labsConnectionState({ ...state, connection }, now),tradeMode);
  const duration = Number(minutes), valid = Number.isInteger(duration) && duration >= 1 && duration <= 43200;
  const real = connection.accountType === 'real';
  return <article className={`gl-admin-account tone-${presentation.tone}`}>
    {!compactIdentity && <><div className="gl-admin-account-head"><div className="gl-admin-avatar" aria-hidden="true">{String(connection.username || connection.name || connection.email || '?').slice(0, 1).toUpperCase()}</div><div className="gl-admin-identity"><strong>{connection.username || connection.name || 'Miembro Galaxy'}</strong><span>{connection.email || 'Sin correo disponible'}</span></div><span className={`gl-mode-badge ${real ? 'real' : ''}`}>{real ? 'REAL' : 'DEMO'}</span></div>
    <div className="gl-admin-account-details"><div><small>Cuenta MT5</small><strong>{connection.login}</strong><span>{connection.server || (real ? 'DerivSVG-Server' : 'Deriv-Demo')} · {connection.symbol || 'XAUUSD'} / M5</span></div><span className={`gl-state-pill ${presentation.tone}`}><i />{presentation.label}</span></div></>}
    <LabsCountdown connection={connection} now={now} stale={stale} />
    <TradeManagement scope={connection.id} admin onMode={setTradeMode}/>
    {connection.expiresAt && !stale && ['pending', 'provisioning', 'reconnecting'].includes(presentation.key) && labsRemainingSeconds(connection, now) > 0 && <p className="gl-admin-expiry-note">Tiempo guardado; esperando confirmación del controlador.</p>}
    {labsRemainingSeconds(connection, now) === 0 && <p className="gl-admin-expiry-note">{presentation.key === 'paused' ? 'Pausa confirmada por el servidor.' : 'Pausa pendiente de confirmación del servidor.'} La gestión del stop y del trailing continúa.</p>}
    <div className="gl-admin-card-controls"><details className="gl-admin-time-editor"><summary><Clock3 size={14} /><span>Gestionar tiempo</span><span className="gl-admin-expand" aria-hidden="true">+</span></summary><div className="gl-admin-time-content"><form className="gl-admin-duration" onSubmit={(event) => { event.preventDefault(); if (valid && !stale && !busy) onSetExpiry(connection.id, duration * 60); }}><label htmlFor={expiryInput}>Asignar tiempo desde ahora <small>Minutos · máximo 30 días</small></label><div><input id={expiryInput} type="number" min="1" max="43200" step="1" required value={minutes} onChange={(event) => setMinutes(event.target.value)} disabled={busy || stale} /><button className="gl-secondary-action" type="submit" disabled={busy || stale || !valid}>Aplicar tiempo</button></div></form><button className="gl-admin-clear-time" type="button" disabled={busy || stale || !connection.expiresAt} onClick={() => onSetExpiry(connection.id, null)}>Quitar límite de tiempo</button><p className="gl-admin-time-note">Cambiar el tiempo no reanuda las entradas de una cuenta pausada.</p></div></details><button className="gl-admin-disconnect" type="button" disabled={busy || stale || connection.desiredState === 'disconnected'} aria-label={`Desconectar ${connection.login}`} onClick={() => onDisconnect(connection)}><Unplug size={13} /><span>Desconectar</span></button></div>
  </article>;
}

export function LabsSlotDetails({ user, state, adminState, connectionId, busy = false, stale = false, now = Date.now(), onClose = () => {}, onDisconnect = () => {}, onSetExpiry = () => {} }) {
  const panel = useRef(null);
  const currentBusy = useRef(busy); currentBusy.current = busy;
  const allowed = validAdminSnapshot(user, state, adminState, stale, now);
  const connection = allowed ? adminState.adminConnections.find((row) => row.id === connectionId) : null;
  useEffect(() => {
    if (!connection) return undefined;
    const previous = document.activeElement, releaseScroll = lockAppScroll();
    panel.current?.focus();
    const key = (event) => {
      if (event.key === 'Escape' && !currentBusy.current) { event.preventDefault(); event.stopPropagation(); onClose(); }
      if (event.key !== 'Tab') return;
      const controls = [...(panel.current?.querySelectorAll('button:not(:disabled),input:not(:disabled),select:not(:disabled),[tabindex="0"]') || [])].filter((element) => element.getClientRects().length);
      const first = controls[0], last = controls.at(-1);
      if (event.shiftKey && (document.activeElement === first || document.activeElement === panel.current)) { event.preventDefault(); last?.focus(); }
      else if (!event.shiftKey && (document.activeElement === last || document.activeElement === panel.current)) { event.preventDefault(); first?.focus(); }
    };
    document.addEventListener('keydown', key);
    return () => { document.removeEventListener('keydown', key); releaseScroll(); if (previous?.isConnected) previous.focus(); };
  }, [connection?.id, onClose]);
  useEffect(() => { if (!connection) onClose(); }, [connection?.id, onClose]);
  if (!connection) return null;
  const presentation = labsConnectionState({ ...adminState, connection }, now);
  return <div className="gl-slot-overlay" onMouseDown={(event) => { if (!busy && event.currentTarget === event.target) onClose(); }}>
    <section className="gl-slot-dialog" ref={panel} tabIndex={-1} role="dialog" aria-modal="true" aria-labelledby="gl-slot-detail-title" aria-describedby="gl-slot-detail-description">
      <header className="gl-slot-dialog-header"><span className={`gl-slot-detail-bot ${presentation.key === 'active' ? 'active' : ''}`}><LabsSlotBot active={presentation.key === 'active'} /></span><div><span className="gl-card-eyebrow">CUPO {String(connection.slot).padStart(2, '0')} · ADMINISTRACIÓN PRIVADA</span><h2 id="gl-slot-detail-title">Detalle de la cuenta</h2></div><button type="button" className="gl-slot-close" aria-label="Cerrar detalles de la cuenta" disabled={busy} onClick={onClose}><X size={18} /></button></header>
      <p id="gl-slot-detail-description">Consulta al titular y administra únicamente esta conexión.</p>
      <dl className="gl-slot-owner-details"><div><dt>Titular</dt><dd>{connection.name || connection.username || 'Miembro Galaxy'}</dd></div><div><dt>Usuario Galaxy</dt><dd>{connection.username || 'Sin usuario disponible'}</dd></div><div className="gl-slot-detail-email"><dt>Correo</dt><dd>{connection.email || 'Sin correo disponible'}</dd></div><div><dt>Cuenta MT5</dt><dd>{connection.login}</dd></div><div><dt>Tipo</dt><dd><span className={`gl-mode-badge ${connection.accountType === 'real' ? 'real' : ''}`}>{connection.accountType === 'real' ? 'REAL' : 'DEMO'}</span></dd></div><div className="gl-slot-detail-server"><dt>Servidor y estrategia</dt><dd>{connection.server || (connection.accountType === 'real' ? 'DerivSVG-Server' : 'Deriv-Demo')} · {connection.symbol||'XAUUSD'} / M5</dd></div></dl>
      <div className={`gl-slot-detail-status tone-${presentation.tone}`}><span className={`gl-state-pill ${presentation.tone}`}><i />{presentation.label}</span><p>{presentation.detail}</p></div>
      <AdminAccount compactIdentity connection={connection} state={adminState} now={now} busy={busy} stale={stale} onDisconnect={onDisconnect} onSetExpiry={onSetExpiry} />
    </section>
  </div>;
}

export function LabsAdminPanel({ user, state, adminState, stale, busy, now, onDisconnect = () => {}, onSetExpiry = () => {} }) {
  if (!canManageLabs(user, state)) return null;
  const verified = adminState?.canAdmin === true && hasLabsCapacity(adminState) && Array.isArray(adminState.adminConnections) && adminState.adminConnections.length === adminState.occupied;
  return <section className="gl-admin-panel" aria-labelledby="gl-admin-title"><div className="gl-admin-heading"><div><span className="gl-card-eyebrow"><ShieldCheck size={15} /> CONTROL DEL LABORATORIO</span><h2 id="gl-admin-title">Cuentas conectadas</h2><p>Cupos compartidos entre demo y real. Cada cuenta conserva la protección de sus operaciones al pausar entradas.</p></div><span>{verified && !stale ? `${adminState.adminConnections.length} / ${adminState.capacity}` : '—'}</span></div>
    {stale || !verified ? <p className="gl-availability-note" role="status">No pudimos verificar la administración. Actualiza el estado para consultar las cuentas.</p> : <div className="gl-admin-grid">{adminState.adminConnections.length ? adminState.adminConnections.map((connection) => <AdminAccount key={connection.id} connection={connection} state={adminState} now={now} busy={busy} stale={stale} onDisconnect={onDisconnect} onSetExpiry={onSetExpiry} />) : <p className="gl-admin-empty">Aún no hay cuentas conectadas al laboratorio.</p>}</div>}
  </section>;
}

export default function GalaxyLabs({ user }) {
  const [state, setState] = useState(null), [loading, setLoading] = useState(true), [stale, setStale] = useState(false);
  const [busy, setBusy] = useState(false), [error, setError] = useState(''), [confirm, setConfirm] = useState(null);
  const [owner, setOwner] = useState(user?.id);
  const [adminState, setAdminState] = useState(null), [adminStale, setAdminStale] = useState(false);
  const [view, setView] = useState('laboratory');
  const [slotDetails, setSlotDetails] = useState(null);
  const [selectedOwn,setSelectedOwn]=useState(''),[addingAccount,setAddingAccount]=useState(false);
  const ownConnections=state?.connections??(state?.connection?[state.connection]:[]);
  const currentConnection=ownConnections.find(value=>value.id===selectedOwn)||ownConnections[0]||null;
  const now = useServerClock(state), adminNow = useServerClock(adminState);
  const alive = useRef(false), pending = useRef(false), revision = useRef(0), watcher = useRef(null);
  useEffect(() => {
    alive.current = true; revision.current++; pending.current = false;
    setState(null); setAdminState(null); setAdminStale(false); setLoading(true); setStale(false); setBusy(false); setError(''); setConfirm(false); setOwner(user?.id);
    setView('laboratory'); setSlotDetails(null);setSelectedOwn('');setAddingAccount(false);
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
    const strategiesChanged = () => resource.refresh();
    window.addEventListener('galaxy:labs-strategies-changed', strategiesChanged);
    return () => { alive.current = false; revision.current++; resource.stop(); window.removeEventListener('galaxy:labs-strategies-changed', strategiesChanged); };
  }, [user?.id, user?.email]);
  const action = async (name, payload, target = currentConnection) => {
    if (pending.current) return;
    if (owner !== user?.id) return;
    if (name !== 'connect' && (!target?.id || !ownConnections.some(value=>value.id===target.id))) {
      setConfirm(null); setError('La conexión cambió. Revisa la cuenta vinculada antes de continuar.'); watcher.current?.refresh(); return;
    }
    pending.current = true; revision.current++; const version = revision.current; setBusy(true); setError('');
    try {
      const next = name === 'connect' ? await galaxyLabs.connect(payload) : ['updateCredentials', 'setLotSize'].includes(name) ? await galaxyLabs[name](target.id, payload) : await galaxyLabs[name](target.id);
      if (alive.current && version === revision.current) { setState(next); if(next.selectedConnectionId)setSelectedOwn(next.selectedConnectionId);setAddingAccount(false);setStale(false); setLoading(false); setConfirm(false); }
    } catch (cause) {
      if (alive.current && version === revision.current) { setError(cause.message); setStale(true); setConfirm(false); }
    } finally {
      if (version === revision.current) { pending.current = false; revision.current++;
        if (alive.current) { setBusy(false); watcher.current?.refresh(); } }
    }
  };
  const requestAction = (name, payload) => name === 'disconnect' ? setConfirm({ id: currentConnection.id, login: currentConnection.login }) : action(name, payload);
  const closeConfirm = useCallback(() => setConfirm(false), []);
  const closeSlotDetails = useCallback(() => setSlotDetails(null), []);
  const requestAdminDisconnect = useCallback((connection) => {
    setSlotDetails(null);
    setConfirm({ id: connection.id, login: connection.login, admin: true });
  }, []);
  const adminAction = async (name, connectionId, durationSeconds) => {
    if (pending.current) return;
    if (stale || adminStale || Math.abs(now - Date.parse(adminState?.serverNow)) > 30_000 || !canManageLabs(user, state) || adminState?.canAdmin !== true || (name === 'global' ? !adminState.globalControl : !adminState.adminConnections.some((connection) => connection.id === connectionId))) {
      setError('La administración cambió. Actualiza el estado antes de continuar.'); setConfirm(false); watcher.current?.refresh(); return;
    }
    pending.current = true; revision.current++; const version = revision.current; setBusy(true); setError('');
    try {
      const next = name === 'global' ? await galaxyLabs.adminGlobalPause(connectionId, durationSeconds) : name === 'disconnect' ? await galaxyLabs.adminDisconnect(connectionId) : await galaxyLabs.adminSetExpiry(connectionId, durationSeconds);
      if (alive.current && version === revision.current) { setAdminState(next); setAdminStale(false); setConfirm(false); }
    } catch (cause) {
      if (alive.current && version === revision.current) { setError(cause.message); setAdminState(null); setAdminStale(true); setConfirm(false); }
    } finally {
      if (version === revision.current) { pending.current = false; revision.current++; if (alive.current) { setBusy(false); watcher.current?.refresh(); } }
    }
  };
  const visibleState = owner === user?.id && state ? {...state,connection:currentConnection} : null;
  const adminAllowed = !stale && canManageLabs(user, visibleState);
  useEffect(() => {
    if (!adminAllowed || adminStale || view !== 'capacity') setSlotDetails(null);
  }, [adminAllowed, adminStale, view]);
  const views = [
    ['laboratory', visibleState?.connection ? 'Mi cuenta' : 'Conectar', PlugZap],
    ...(visibleState?.connection ? [['results', 'Mis resultados', BarChart3]] : []),
    ...((ownConnections.length||adminAllowed)?[['trading','Operar',ArrowRight]]:[]),
    ['capacity', 'Cupos', Bot], ['macro', 'Macro News', Clock3], ['guide', 'Cómo funciona', FlaskConical],
    ...(adminAllowed ? [['administration', 'Cuentas', ShieldCheck], ['analytics', 'Analytics', BarChart3]] : []),
  ];
  const activeView = views.some(([id]) => id === view) ? view : 'laboratory';
  const selectView = (next) => { setView(next); setSlotDetails(null); };
  const switchTab = (event) => {
    if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key) || busy) return;
    event.preventDefault();
    const index = views.findIndex(([id]) => id === activeView);
    const nextIndex = event.key === 'Home' ? 0 : event.key === 'End' ? views.length - 1 : (index + (event.key === 'ArrowRight' ? 1 : -1) + views.length) % views.length;
    const next = views[nextIndex][0];
    selectView(next); event.currentTarget.querySelector(`#gl-tab-${next}`)?.focus();
  };
  return <section className="gl-page" aria-labelledby="gl-title">
    <header className={`gl-hero ${activeView !== 'guide' ? 'gl-hero-compact' : ''}`}><div className="gl-hero-copy"><span className="gl-lab-label"><span />LABORATORIO GALAXY · DEMO Y REAL</span><h1 id="gl-title">Galaxy <em>Labs<span>.</span></em></h1><p className="gl-hero-lead">{visibleState?.connection ? <>Tu laboratorio.<br />Tu bot, a la vista.</> : <>Donde las estrategias<br />se ponen a prueba.</>}</p><p className="gl-hero-detail">{visibleState?.connection ? 'Consulta el estado y los resultados de tu cuenta. Tu laboratorio permanece en el servidor cuando cierras tus aplicaciones.' : 'Conecta tu cuenta y explora la ruptura de rangos en el oro. El bot trabaja en el servidor, incluso cuando tú te desconectas.'}</p><div className="gl-hero-tags"><span><Atom size={14} />Ruptura de rangos</span><span><ShieldCheck size={14} />Entorno experimental</span></div></div><GalaxyLaboratoryArt /></header>
    <div className="gl-views" role="tablist" aria-label="Secciones de Galaxy Labs" onKeyDown={switchTab}>{views.map(([id, label, Icon]) => <button key={id} id={`gl-tab-${id}`} role="tab" aria-selected={activeView === id} aria-controls={`gl-panel-${id}`} tabIndex={activeView === id ? 0 : -1} disabled={busy} onClick={() => selectView(id)}><Icon size={17} />{label}{id === 'analytics' && <span><LockKeyhole size={11} />Privado</span>}</button>)}</div>
    <div className="gl-status-bar"><span className={`gl-lab-status ${!loading && !stale && visibleState?.workerOnline ? 'online' : ''}`}><i />{loading ? 'Comprobando laboratorio' : stale ? 'Estado sin verificar' : visibleState?.workerOnline ? 'Laboratorio disponible' : 'Laboratorio sin conexión'}</span><span>Demo / Real <b>·</b> XAUUSD <b>·</b> M5</span><button type="button" disabled={busy} onClick={() => watcher.current?.refresh()} aria-label="Actualizar estado del laboratorio"><RefreshCw size={15} />Actualizar</button></div>
    <LabsGlobalAutomation allowed={adminAllowed} control={owner === user?.id ? adminState?.globalControl : null} stale={adminStale || stale || Math.abs(adminNow - Date.parse(adminState?.serverNow)) > 30_000} busy={busy} onToggle={(paused, revision) => adminAction('global', paused, revision)} />
    {error && <div className="gl-error-banner" role="alert"><ShieldCheck size={19} /><span>{error}</span><button aria-label="Cerrar aviso" type="button" onClick={() => setError('')}><X size={17} /></button></div>}
    {stale && !error && <div className="gl-sync-note" role="status">No pudimos actualizar el estado. Estamos reconectando; las nuevas conexiones permanecerán bloqueadas hasta verificarlo.</div>}
    <div id={`gl-panel-${activeView}`} role="tabpanel" tabIndex={0} aria-labelledby={`gl-tab-${activeView}`}>
      {activeView === 'macro' && <MacroNewsDashboard />}
      {activeView === 'trading' && <LabsFleetDesk user={user} admin={adminAllowed} connections={adminAllowed?(adminState?.adminConnections||[]):ownConnections} stale={stale||(adminAllowed&&adminStale)}/>}
      {activeView === 'laboratory' && <div className="gl-focused-workspace">{ownConnections.length>0&&<div className="gl-own-accounts" aria-label="Mis cuentas conectadas">{ownConnections.map(value=><button key={value.id} type="button" disabled={busy} aria-pressed={!addingAccount&&currentConnection?.id===value.id} onClick={()=>{setSelectedOwn(value.id);setAddingAccount(false);}}><b>Cuenta {value.accountIndex||ownConnections.indexOf(value)+1}</b><span>{value.server} · {value.login}</span></button>)}{ownConnections.length<3&&<button type="button" disabled={busy||stale} aria-pressed={addingAccount} onClick={()=>setAddingAccount(true)}>+ Agregar cuenta<small>{ownConnections.length} de 3 conectadas</small></button>}</div>}{!visibleState?.connection && <div className="gl-quick-steps" aria-label="Pasos para conectar"><span className="current"><i>01</i>Conecta tu cuenta</span><span><i>02</i>Verifica el bot</span><span><i>03</i>Consulta resultados</span></div>}<LabsAccountPanel state={addingAccount?{...visibleState,connection:null}:visibleState} loading={loading} stale={stale} busy={busy} accountKey={user?.id} now={now} onConnect={(payload) => action('connect', payload)} onAction={requestAction} onRefresh={() => watcher.current?.refresh()} /></div>}
      {activeView === 'capacity' && <LabsCapacity state={visibleState} user={user} adminState={owner === user?.id ? adminState : null} adminStale={adminStale} loading={loading} stale={stale} busy={busy} now={now} onInspect={setSlotDetails} />}
      {activeView === 'guide' && <section className="gl-protocol-card"><span className="gl-card-eyebrow"><Atom size={15} /> EL PROTOCOLO LABS</span><h2>Una conexión.<br />Tres comprobaciones.</h2><ol><li><span>01</span><div><strong>Tu cuenta, verificada</strong><p>Confirmamos el tipo de cuenta, su servidor y los permisos para operar.</p></div></li><li><span>02</span><div><strong>El bot, preparado</strong><p>Cargamos la estrategia de XAUUSD M5 en tu entorno independiente.</p></div></li><li><span>03</span><div><strong>La ejecución, confirmada</strong><p>Solo mostramos “Bot operativo” con una confirmación reciente del servidor.</p></div></li></ol><button className="gl-primary-action" onClick={() => selectView('laboratory')}>Ir a mi cuenta<ArrowRight size={17} /></button></section>}
      {activeView === 'results' && visibleState?.connection && <GalaxyLabsAnalyticsWorkspace key={user.id+'-'+visibleState.connection.id} user={user} scope="member" />}
      {activeView === 'administration' && adminAllowed && <LabsAdminPanel user={user} state={visibleState} adminState={owner === user?.id ? adminState : null} stale={stale || adminStale} busy={busy} now={adminNow} onDisconnect={requestAdminDisconnect} onSetExpiry={(id, seconds) => adminAction('expiry', id, seconds)} />}
      {activeView === 'analytics' && adminAllowed && <GalaxyLabsAnalyticsWorkspace key={user.id} user={user} />}
    </div>
    <footer className="gl-footer"><FlaskConical size={18} /><p><strong>Estamos en laboratorio.</strong> Las cuentas reales operan con dinero real y pueden perder fondos. Los resultados de las pruebas no garantizan rendimiento futuro.</p><span>GALAXY LABS / EXPERIMENTAL</span></footer>
    {slotDetails && owner === user?.id && adminAllowed && !adminStale && activeView === 'capacity' && <LabsSlotDetails user={user} state={visibleState} adminState={adminState} connectionId={slotDetails} busy={busy} stale={stale || adminStale} now={adminNow} onClose={closeSlotDetails} onDisconnect={requestAdminDisconnect} onSetExpiry={(id, seconds) => adminAction('expiry', id, seconds)} />}
    {confirm && owner === user?.id && (!confirm.admin || canManageLabs(user, visibleState)) && <DisconnectConfirmation connection={confirm} busy={busy} onCancel={closeConfirm} onConfirm={() => confirm.admin ? adminAction('disconnect', confirm.id) : action('disconnect', undefined, confirm)} />}
  </section>;
}
