import { supabase } from './supabase';
import { normalizeLabsAnalytics } from './galaxy-labs-analytics';
import { publicStrategyFields } from './labs-strategies';
import { brokerConnection } from '../../supabase/functions/galaxy-labs/brokers';

const safeErrors = {
  ACCOUNT_LIMIT_REACHED: 'Ya tienes tres cuentas conectadas. Desconecta una para agregar otra.',
  INVALID_SERVER: 'Copia el nombre exacto del servidor MT5 y el símbolo de oro de tu bróker.',
  GLOBAL_PAUSED: 'Elkin mantiene la pausa global activa. Solo puede reanudarse desde el control conjunto.',
  STATE_CHANGED: 'El control global cambió. Actualiza el estado antes de volver a intentarlo.',
  INVALID_LOT_SIZE: 'Ese lotaje no es válido para tu cuenta. Revisa el mínimo, el máximo y el paso permitido por tu bróker.',
  LOT_SIZE_UNSUPPORTED: 'El bot aún no ha confirmado el control de lotaje. Actualiza el estado y vuelve a intentarlo.',
  CREDENTIALS_LOCKED: 'Esta conexión ya registró actividad. Solicita asistencia al administrador antes de modificar su acceso.',
  REAL_CONSENT_REQUIRED: 'Confirma expresamente que autorizas operaciones con dinero real.',
  INVALID_ACCOUNT_TYPE: 'Selecciona una cuenta demo o real.',
  ACCOUNT_EXPIRED: 'El tiempo de esta cuenta terminó. Solicita al administrador una nueva duración.',
  ADMIN_REQUIRED: 'No tienes permiso para administrar el laboratorio.',
  INVALID_DURATION: 'Indica una duración válida de hasta 30 días.',
  CAPACITY_FULL: 'Todos los cupos del laboratorio están ocupados. Vuelve cuando se libere uno.',
  WORKER_OFFLINE: 'El laboratorio está temporalmente sin conexión. Intenta de nuevo cuando esté disponible.',
  DEMO_ONLY: 'El tipo de cuenta no coincide con el servidor seleccionado.',
  INVALID_CREDENTIALS: 'No se pudo verificar la cuenta. Revisa el número de cuenta y la contraseña de trading de MT5.',
  ACCOUNT_IN_USE: 'Esta cuenta MT5 ya está vinculada. Usa una cuenta diferente.',
  CONSENT_REQUIRED: 'Autoriza las operaciones en tu cuenta para continuar.',
  ALREADY_CONNECTED: 'Ya tienes una cuenta vinculada al laboratorio.',
  NOT_FOUND: 'No encontramos esa conexión. Actualiza el estado del laboratorio.',
  UNAUTHORIZED: 'Inicia sesión en Galaxy para continuar.',
  FORBIDDEN: 'Tu cuenta Galaxy no tiene acceso al laboratorio.',
  INVALID_REQUEST: 'Revisa los datos de tu cuenta antes de continuar.',
  AUTH_REQUIRED: 'Inicia sesión en Galaxy para continuar.',
  ACCESS_DENIED: 'Tu cuenta Galaxy no tiene acceso al laboratorio.',
  INVALID_LOGIN: 'Revisa el número de cuenta de MT5.',
  OWNER_ACCOUNT_PROTECTED: 'Esta cuenta ya está administrada en el VPS. No puede conectarse aquí para evitar duplicar el EA. Usa una cuenta diferente o solicita asistencia para cambiar su conexión.',
  INVALID_PASSWORD: 'Revisa la contraseña de trading de tu cuenta de MT5.',
  ACCOUNT_ALREADY_CONNECTED: 'Esta cuenta MT5 ya está vinculada. Usa una cuenta diferente.',
  CONNECTION_EXISTS: 'Ya tienes una cuenta vinculada al laboratorio.',
  CONNECTION_NOT_FOUND: 'No encontramos esa conexión. Actualiza el estado del laboratorio.',
  INVALID_STATE: 'El estado de tu conexión ha cambiado. Actualízalo antes de continuar.',
  SERVICE_UNAVAILABLE: 'El laboratorio está temporalmente sin conexión. Intenta de nuevo cuando esté disponible.',
  RATE_LIMITED: 'Espera unos minutos antes de volver a solicitar una conexión.',
};
const fallback = 'No pudimos completar la solicitud. Actualiza el estado antes de volver a intentarlo.';
export const LABS_MAX_CAPACITY = 12;
export function hasLabsCapacity(state) {
  return Number.isInteger(state?.capacity) && state.capacity >= 2 && state.capacity <= LABS_MAX_CAPACITY
    && Number.isInteger(state.occupied) && Number.isInteger(state.available)
    && state.occupied >= 0 && state.available >= 0 && state.occupied + state.available === state.capacity;
}
const publicError = (detail) => {
  const value = detail?.code || detail?.error;
  return safeErrors[value] || safeErrors[String(value || '').replace(/^GALAXY_LABS_|^LABS_/, '')] || fallback;
};
const publicFailure = (detail) => {
  const code=String(detail?.code||detail?.error||'').replace(/^GALAXY_LABS_|^LABS_/, '');
  return Object.assign(new Error(publicError(detail)), {code:Object.prototype.hasOwnProperty.call(safeErrors,code)?code:'REQUEST_FAILED'});
};

async function request(action, payload = {}) {
  const analytics=action==='admin-analytics'||action==='my-analytics';
  const controller = new AbortController();
  let rejectDeadline;
  const deadline=analytics?new Promise((_,reject)=>{rejectDeadline=reject;}):null;
  const read=promise=>analytics?Promise.race([promise,deadline]):promise;
  const timer = setTimeout(() => { controller.abort();rejectDeadline?.(Object.assign(new Error(fallback),{code:'REQUEST_FAILED'})); }, analytics?10_000:20_000);
  try {
    const { data: auth, error: authError } = await read(supabase.auth.getSession());
    if (authError || !auth?.session?.access_token) throw publicFailure({code:'UNAUTHORIZED'});
    const { data, error } = await read(supabase.functions.invoke('galaxy-labs', {
      body: { action, ...payload }, signal: controller.signal,
      headers: { Authorization: `Bearer ${auth.session.access_token}` },
    }));
    if (error) {
      const detail = error.context?.json ? await read(error.context.json().catch(() => null)) : null;
      throw publicFailure(detail);
    }
    if (data?.error) throw publicFailure(data);
    if (analytics) {
      try {
        const result=normalizeLabsAnalytics(data,{scope:action==='my-analytics'?'member':'admin'});
        if(action==='my-analytics'&&result.userId!==auth.session.user?.id)throw new Error(fallback);
        return result;
      } catch { throw Object.assign(new Error(fallback),{code:'INVALID_ANALYTICS'}); }
    }
    if (action.startsWith('admin-')) {
      if (data?.canAdmin !== true || !Array.isArray(data.adminConnections) || !hasLabsCapacity(data) || data.adminConnections.length !== data.occupied
        || typeof data.workerOnline !== 'boolean' || !Number.isFinite(Date.parse(data.serverNow))) throw new Error(fallback);
      return { canAdmin: true, capacity: data.capacity, occupied: data.occupied, available: data.available, serverNow: data.serverNow,
        receivedAt: Date.now(), globalControl: publicGlobalControl(data.globalControl), workerOnline: data.workerOnline, slots: publicSlots(data), adminConnections: data.adminConnections.map(publicConnection) };
    }
    if (!hasLabsCapacity(data)
      || typeof data.workerOnline !== 'boolean' || !Number.isFinite(Date.parse(data.serverNow))) throw new Error(fallback);
    return { capacity: data.capacity, occupied: data.occupied, available: data.available, workerOnline: data.workerOnline,
      canAdmin: data.canAdmin === true, globalPaused: data.globalPaused === true, slots: publicSlots(data), serverNow: data.serverNow, receivedAt: Date.now(), connections: publicConnections(data), selectedConnectionId: typeof data.selectedConnectionId === 'string' ? data.selectedConnectionId : null, connection: data.connection ? publicConnection(data.connection) : null };
  } catch (error) {
    if (Object.values(safeErrors).includes(error?.message)||['REQUEST_FAILED','INVALID_ANALYTICS'].includes(error?.code)) throw error;
    throw Object.assign(new Error(fallback),{code:'REQUEST_FAILED'});
  } finally {
    clearTimeout(timer);
  }
}

// Keep credentials and unexpected backend fields out of every view model.
function publicConnections(data) {
  const rows=data.connections??(data.connection?[data.connection]:[]);
  if(!Array.isArray(rows)||rows.length>3||rows.some(row=>!row||typeof row.id!=='string')||new Set(rows.map(row=>row.id)).size!==rows.length)throw new Error(fallback);
  return rows.map(publicConnection);
}
function publicGlobalControl(value) {
  if (value == null) return null;
  if (typeof value.paused !== 'boolean' || !Number.isSafeInteger(value.revision) || value.revision < 0 || !Number.isFinite(Date.parse(value.updatedAt))
    || !['total', 'confirmed', 'pending', 'excluded'].every(key => Number.isInteger(value[key]) && value[key] >= 0 && value[key] <= LABS_MAX_CAPACITY)
    || value.confirmed + value.pending !== value.total) throw new Error(fallback);
  return Object.fromEntries(['paused', 'revision', 'updatedAt', 'total', 'confirmed', 'pending', 'excluded'].map(key => [key, value[key]]));
}

function publicConnection(connection) {
  if (connection.slot !== undefined && (!Number.isInteger(connection.slot) || connection.slot < 1 || connection.slot > LABS_MAX_CAPACITY)) throw new Error(fallback);
  if (connection.lotSize != null && (typeof connection.lotSize !== 'number' || !Number.isFinite(connection.lotSize) || connection.lotSize <= 0 || connection.lotSize > 1000000)) throw new Error(fallback);
  return {...Object.fromEntries(['id', 'slot', 'accountIndex', 'broker', 'accountPurpose', 'userId', 'username', 'name', 'email', 'login', 'accountType', 'server', 'symbol', 'timeframe', 'status', 'desiredState', 'lastHeartbeatAt', 'messageCode', 'expiresAt', 'accountExpired', 'version', 'lotSize', 'lotSizeSupported', 'lotSizeApplied', 'volumeMin', 'volumeMax', 'volumeStep', 'riskPolicyVersion', 'realUsdRiskPolicy', 'accountCurrency', 'realCapitalReady', 'realMinimumCapital', 'realReferenceLot', 'realReferenceMoveUSD'].filter((key) => Object.prototype.hasOwnProperty.call(connection, key)).map((key) => [key, connection[key]])),...publicStrategyFields(connection)};
}

function publicSlots(data) {
  // Legacy responses remain usable, but cannot assert any per-slot identity/state.
  if (data.slots === undefined) return null;
  if (!Array.isArray(data.slots) || data.slots.length !== data.capacity) throw new Error(fallback);
  const states = new Set(['available', 'pending', 'provisioning', 'active', 'paused', 'disconnecting', 'error', 'reconnecting']);
  const seen = new Set();
  const slots = data.slots.map((row) => {
    if (!row || !Number.isInteger(row.slot) || row.slot < 1 || row.slot > data.capacity || seen.has(row.slot) || !states.has(row.status)) throw new Error(fallback);
    seen.add(row.slot);
    return { slot: row.slot, status: !data.workerOnline && ['active', 'paused'].includes(row.status) ? 'reconnecting' : row.status };
  }).sort((a, b) => a.slot - b.slot);
  if (slots.filter((row) => row.status !== 'available').length !== data.occupied) throw new Error(fallback);
  return slots;
}

export const LABS_ADMIN_EMAIL = 'elkin56ty@gmail.com';
export const LABS_MAX_DURATION_SECONDS = 30 * 24 * 60 * 60;
export function canManageLabs(user, state) {
  return String(user?.email || '').trim().toLowerCase() === LABS_ADMIN_EMAIL && state?.canAdmin === true;
}

export function labsRemainingSeconds(connection, now = Date.now()) {
  const expiry = Date.parse(connection?.expiresAt);
  return Number.isFinite(expiry) ? Math.max(0, Math.ceil((expiry - now) / 1000)) : null;
}

export const galaxyLabs = {
  status: () => request('status'),
  setLotSize(connectionId, { lotSize }) {
    if (lotSize !== null && (typeof lotSize !== 'number' || !Number.isFinite(lotSize) || lotSize <= 0 || lotSize > 1000000 || Math.abs(lotSize * 1e8 - Math.round(lotSize * 1e8)) > .000001)) return Promise.reject(new Error(safeErrors.INVALID_LOT_SIZE));
    return request('set-lot-size', { connectionId, lotSize });
  },
  connect({ login, password, consent, accountType = 'demo', realConsent = false, broker='deriv',server,symbol='XAUUSD',accountPurpose }) {
    const account = String(login || '').trim();
    if (!/^[1-9][0-9]{0,17}$/.test(account) || typeof password !== 'string' || !password || password.length > 256 || /[\u0000-\u001f\u007f]/.test(password)) {
      return Promise.reject(new Error(safeErrors.INVALID_REQUEST));
    }
    if (consent !== true) return Promise.reject(new Error(safeErrors.CONSENT_REQUIRED));
    if (!['demo', 'real'].includes(accountType)) return Promise.reject(new Error(safeErrors.INVALID_ACCOUNT_TYPE));
    if (accountType === 'real' && realConsent !== true) return Promise.reject(new Error(safeErrors.REAL_CONSENT_REQUIRED));
    let profile;try{profile=brokerConnection({accountType,broker,server,symbol,accountPurpose});}catch{return Promise.reject(new Error(safeErrors.INVALID_SERVER));}
    return request('connect', { login: account, password, consent: true, ...profile, realConsent: accountType === 'real' && realConsent === true });
  },
  updateCredentials(connectionId, { password, consent, realConsent = false }) {
    if (typeof connectionId !== 'string' || !connectionId || typeof password !== 'string' || !password || new TextEncoder().encode(password).length > 256 || /[\u0000-\u001f\u007f]/.test(password)) return Promise.reject(new Error(safeErrors.INVALID_REQUEST));
    if (consent !== true) return Promise.reject(new Error(safeErrors.CONSENT_REQUIRED));
    return request('update-credentials', { connectionId, password, consent: true, realConsent: realConsent === true });
  },
  pause: (connectionId) => request('pause', { connectionId }),
  resume: (connectionId) => request('resume', { connectionId }),
  disconnect: (connectionId) => request('disconnect', { connectionId }),
  adminStatus: () => request('admin-status'),
  adminGlobalPause(paused, revision) {
    if (typeof paused !== 'boolean' || !Number.isSafeInteger(revision) || revision < 0) return Promise.reject(new Error(safeErrors.INVALID_REQUEST));
    return request('admin-global-pause', { paused, revision });
  },
  adminAnalytics(periodDays = 30) {
    if (![0, 7, 30, 90].includes(periodDays)) return Promise.reject(new Error(safeErrors.INVALID_REQUEST));
    return request('admin-analytics', { periodDays });
  },
  myAnalytics(periodDays = 30) {
    if (![0, 7, 30, 90].includes(periodDays)) return Promise.reject(new Error(safeErrors.INVALID_REQUEST));
    return request('my-analytics', { periodDays });
  },
  adminDisconnect: (connectionId) => request('admin-disconnect', { connectionId }),
  adminSetExpiry(connectionId, durationSeconds) {
    if (durationSeconds !== null && (!Number.isInteger(durationSeconds) || durationSeconds < 1 || durationSeconds > LABS_MAX_DURATION_SECONDS)) return Promise.reject(new Error(safeErrors.INVALID_DURATION));
    return request('admin-set-expiry', { connectionId, durationSeconds });
  },
};

const states = {
  pending: { label: 'Solicitud recibida', detail: 'Tu cupo está reservado. Estamos esperando a que el laboratorio prepare la cuenta.', tone: 'pending' },
  provisioning: { label: 'Preparando tu laboratorio', detail: 'Estamos comprobando la cuenta, la conexión y la estrategia. Aún no está operativa.', tone: 'pending' },
  active: { label: 'Bot operativo', detail: 'Tu cuenta está conectada y la estrategia está activa. Puedes cerrar tus aplicaciones.', tone: 'active' },
  paused: { label: 'Nuevas entradas pausadas', detail: 'El bot no abre operaciones nuevas. La gestión del stop y del trailing continúa en las posiciones existentes.', tone: 'paused' },
  pausing: { label: 'Pausando nuevas entradas', detail: 'La solicitud está en proceso. Espera la confirmación antes de dar por pausadas las entradas.', tone: 'pending' },
  disconnecting: { label: 'Desconexión en proceso', detail: 'Estamos solicitando detener nuevas entradas. Espera la confirmación del servidor; la protección de las posiciones existentes se mantiene mientras finaliza la desconexión.', tone: 'pending' },
  error: { label: 'La cuenta necesita atención', detail: 'No pudimos completar o mantener la conexión. Desconecta la cuenta y revisa los datos antes de volver a vincularla.', tone: 'error' },
  reconnecting: { label: 'Verificando conexión', detail: 'No tenemos una confirmación operativa reciente. Estamos actualizando el estado; no damos por activo el bot.', tone: 'pending' },
};

export function labsConnectionState(state, now = Date.now()) {
  const connection = state?.connection;
  if (!connection) return null;
  let key = connection.status;
  if (!states[key]) key = 'reconnecting';
  if (connection.desiredState === 'disconnected' && key !== 'error') key = 'disconnecting';
  else if (connection.desiredState === 'paused' && key === 'active') key = 'pausing';
  const heartbeat = Date.parse(connection.lastHeartbeatAt);
  const fresh = Number.isFinite(heartbeat) && now - heartbeat <= 30_000 && heartbeat - now <= 30_000;
  if (['active', 'paused'].includes(key) && (!state.workerOnline || !fresh)) key = 'reconnecting';
  if (connection.desiredState !== 'disconnected' && labsRemainingSeconds(connection, now) === 0 && key !== 'paused' && key !== 'error') {
    return { key: 'expiry-pending', label: 'Tiempo terminado · pausa pendiente', detail: 'El tiempo asignado llegó a cero. Esperamos la confirmación del servidor de que las nuevas entradas están pausadas. La protección del stop y del trailing continúa.', tone: 'pending' };
  }
  if (connection.messageCode === 'RESOURCE_BUSY' && ['pending', 'provisioning'].includes(key)) {
    return { key: 'provisioning', label: 'Esperando recursos del servidor', detail: 'Tu cupo sigue reservado. El servidor prepara las cuentas de forma gradual para cuidar las conexiones que ya están funcionando. Aún no damos por operativo tu bot.', tone: 'pending' };
  }
  if (connection.messageCode === 'UPDATING_BOT') return { key: 'provisioning', label: 'Actualizando el bot', detail: 'Esperamos a que terminen las posiciones antes de aplicar la actualización. Su gestión de protección continúa.', tone: 'pending' };
  if (key === 'error' && connection.messageCode === 'LOT_SIZE_INVALID') return { key, tone: 'error', label: 'Lotaje no válido para esta cuenta', detail: 'Revisa los límites de Deriv y corrige el lotaje, o deja el campo vacío para volver al cálculo de la estrategia.' };
  if (key === 'error' && connection.messageCode === 'AUTH_FAILED') return { key, tone: 'error', label: 'Credenciales de MT5 incorrectas', detail: 'Tu bróker rechazó el acceso a tu cuenta. Revisa el número de cuenta, la contraseña de trading y el servidor seleccionado. Corrige tus datos y vuelve a intentarlo.' };
  return { key, ...states[key] };
}
