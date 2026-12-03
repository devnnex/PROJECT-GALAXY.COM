import { supabase } from './supabase';

const safeErrors = {
  CAPACITY_FULL: 'Los dos cupos del laboratorio están ocupados. Vuelve cuando se libere uno.',
  WORKER_OFFLINE: 'El laboratorio está temporalmente sin conexión. Intenta de nuevo cuando esté disponible.',
  DEMO_ONLY: 'Galaxy Labs acepta únicamente cuentas demo de Deriv-Demo.',
  INVALID_CREDENTIALS: 'No se pudo verificar la cuenta demo. Revisa el número de cuenta y la contraseña de trading de MT5.',
  ACCOUNT_IN_USE: 'Esta cuenta MT5 ya está vinculada. Usa una cuenta demo diferente.',
  CONSENT_REQUIRED: 'Autoriza las operaciones en tu cuenta demo para continuar.',
  ALREADY_CONNECTED: 'Ya tienes una cuenta vinculada al laboratorio.',
  NOT_FOUND: 'No encontramos esa conexión. Actualiza el estado del laboratorio.',
  UNAUTHORIZED: 'Inicia sesión en Galaxy para continuar.',
  FORBIDDEN: 'Tu cuenta Galaxy no tiene acceso al laboratorio.',
  INVALID_REQUEST: 'Revisa los datos de tu cuenta demo antes de continuar.',
  AUTH_REQUIRED: 'Inicia sesión en Galaxy para continuar.',
  ACCESS_DENIED: 'Tu cuenta Galaxy no tiene acceso al laboratorio.',
  INVALID_LOGIN: 'Revisa el número de cuenta demo de MT5.',
  INVALID_PASSWORD: 'Revisa la contraseña de trading de tu cuenta demo de MT5.',
  ACCOUNT_ALREADY_CONNECTED: 'Esta cuenta MT5 ya está vinculada. Usa una cuenta demo diferente.',
  CONNECTION_EXISTS: 'Ya tienes una cuenta vinculada al laboratorio.',
  CONNECTION_NOT_FOUND: 'No encontramos esa conexión. Actualiza el estado del laboratorio.',
  INVALID_STATE: 'El estado de tu conexión ha cambiado. Actualízalo antes de continuar.',
  SERVICE_UNAVAILABLE: 'El laboratorio está temporalmente sin conexión. Intenta de nuevo cuando esté disponible.',
  RATE_LIMITED: 'Espera unos minutos antes de volver a solicitar una conexión.',
};
const fallback = 'No pudimos completar la solicitud. Actualiza el estado antes de volver a intentarlo.';
const publicError = (detail) => {
  const value = detail?.code || detail?.error;
  return safeErrors[value] || safeErrors[String(value || '').replace(/^GALAXY_LABS_|^LABS_/, '')] || fallback;
};

async function request(action, payload = {}) {
  const { data: auth, error: authError } = await supabase.auth.getSession();
  if (authError || !auth?.session?.access_token) throw new Error(safeErrors.UNAUTHORIZED);
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 20_000);
  try {
    const { data, error } = await supabase.functions.invoke('galaxy-labs', {
      body: { action, ...payload }, signal: controller.signal,
      headers: { Authorization: `Bearer ${auth.session.access_token}` },
    });
    if (error) {
      const detail = error.context?.json ? await error.context.json().catch(() => null) : null;
      throw new Error(publicError(detail));
    }
    if (data?.error) throw new Error(publicError(data));
    if (data?.capacity !== 2 || !Number.isInteger(data.occupied) || !Number.isInteger(data.available)
      || data.occupied < 0 || data.available < 0 || data.occupied + data.available !== 2
      || typeof data.workerOnline !== 'boolean') throw new Error(fallback);
    return data;
  } catch (error) {
    if (Object.values(safeErrors).includes(error?.message)) throw error;
    throw new Error(fallback);
  } finally {
    clearTimeout(timer);
  }
}

export const galaxyLabs = {
  status: () => request('status'),
  connect({ login, password, consent }) {
    const account = String(login || '').trim();
    if (!/^[1-9][0-9]{0,17}$/.test(account) || typeof password !== 'string' || !password || password.length > 256 || /[\u0000-\u001f\u007f]/.test(password)) {
      return Promise.reject(new Error(safeErrors.INVALID_REQUEST));
    }
    if (consent !== true) return Promise.reject(new Error(safeErrors.CONSENT_REQUIRED));
    return request('connect', { login: account, password, consent: true });
  },
  pause: (connectionId) => request('pause', { connectionId }),
  resume: (connectionId) => request('resume', { connectionId }),
  disconnect: (connectionId) => request('disconnect', { connectionId }),
};

const states = {
  pending: { label: 'Solicitud recibida', detail: 'Tu cupo está reservado. Estamos esperando a que el laboratorio prepare la cuenta.', tone: 'pending' },
  provisioning: { label: 'Preparando tu laboratorio', detail: 'Estamos comprobando la cuenta demo, la conexión y la estrategia. Aún no está operativa.', tone: 'pending' },
  active: { label: 'Bot operativo', detail: 'Tu cuenta demo está conectada y la estrategia está activa. Puedes cerrar tus aplicaciones.', tone: 'active' },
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
  return { key, ...states[key] };
}
