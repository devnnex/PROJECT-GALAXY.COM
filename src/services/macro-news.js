import { supabase } from './supabase';

export const MACRO_LABELS = { US_NFP:'NFP · Empleo', US_CPI:'CPI · Inflación', US_PPI:'PPI · Productores', US_FOMC:'FOMC', US_FOMC_MINUTES:'Minutas FOMC' };
export const MACRO_TARGETS = Object.freeze({ US_NFP:30, US_CPI:15, US_PPI:15 });
export function macroTargetDistance(family, policy) {
  const key={US_NFP:'takeProfitNFPUSD',US_CPI:'takeProfitCPIUSD',US_PPI:'takeProfitPPIUSD'}[family];
  const value=key&&policy?.[key];
  return Number.isFinite(value)&&value>0?value:(MACRO_TARGETS[family]??null);
}
export const MACRO_STATES = { SCHEDULED:'Programado', VERIFIED:'Verificado', ARMED:'Preparado', VALIDATING:'Validando', SUBMITTING:'Enviando solicitud', PENDING:'Orden confirmada', TRIGGERED:'Posición confirmada', PRE_NEWS_TRIGGER:'Activada antes de la noticia', EXPIRED:'Vencida', CANCELLED:'Cancelada', BLOCKED:'En espera', SKIPPED:'Omitida', ERROR:'Requiere revisión', COMPLETED:'Finalizada' };
export function macroReason(reason) {
  if(reason==='BROKER_POSITION_AND_TARGET_CONFIRMED') return 'Posición y TP desde la entrada real confirmados por el bróker.';
  if(reason==='TARGET_UPDATE_PENDING') return 'El bróker aún no confirma el TP; el motor volverá a comprobarlo.';
  if(reason==='TARGET_CLOSE_CONFIRMED') return 'Objetivo alcanzado y cierre confirmado por el bróker.';
  if(reason==='TARGET_CLOSE_PENDING') return 'Objetivo alcanzado; el cierre necesita confirmación del bróker.';
  if(reason==='BROKER_NEWS_EXIT_CONFIRMED') return 'Cierre de la posición de noticias confirmado en el historial del bróker.';
  if(reason==='CAPITAL_PROTECTION_CLOSE_CONFIRMED') return 'Cierre de protección de capital confirmado por el bróker.';
  if(reason==='CAPITAL_PROTECTION_CLOSE_PENDING') return 'Umbral de pérdida alcanzado. El motor está solicitando y verificando el cierre.';
  return ({STRADDLE_BROKER_CONFIRMED:'Ambas pendientes confirmadas por el bróker.',STRADDLE_BROKER_PREFLIGHT_FAILED:'No se pudieron validar ambas pendientes con las condiciones del bróker.',STRADDLE_SETUP_RECONCILE_ONLY:'Preparación incompleta: se cancelan las pendientes restantes sin repetir el envío.',OCO_CANCEL_PENDING:'La cancelación de la pendiente restante necesita confirmación del bróker.',TRADITIONAL_STRATEGY_AVAILABLE:'La estrategia tradicional no tiene bloqueo por noticias.',PRE_NEWS_PROTECTION:'Protección previa a la publicación.',POST_NEWS_60_MINUTES:'Pausa hasta completar una hora desde la noticia.',SIMULATION_RISK_INCOMPLETE:'Simulación: falta completar y aprobar el riesgo de noticias.',SIMULATION_NO_ORDER:'Simulación realizada. No se envió una orden.',BROKER_CONFIRMED:'Orden confirmada por el bróker.',BROKER_POSITION_CONFIRMED:'Posición confirmada por el bróker.',FEED_OR_CLOCK_UNAVAILABLE:'Calendario o reloj pendientes de verificación.',CALENDAR_OR_CLOCK_UNVERIFIED:'La fecha o el reloj no tienen verificación reciente.',EMERGENCY_STOP:'Protección de emergencia activada.',RISK_OR_EXECUTION_NOT_APPROVED:'La ejecución o el riesgo necesitan aprobación.',QUOTE_UNAVAILABLE:'No hay una cotización verificable.',QUOTE_STALE_OR_INVALID:'La cotización perdió vigencia.',PERMISSIONS_OR_EXISTING_EXPOSURE:'Revisa permisos y operaciones existentes antes de continuar.',LOSS_OR_MARGIN_LIMIT:'La orden supera el límite de pérdida o el margen disponible.',EXECUTION_WINDOW_MISSED:'La ventana de preparación terminó. No se recuperará la entrada.',TRADITIONAL_CLOSED_CONFIRMED:'Cierre de la operación tradicional confirmado.',TRADITIONAL_CLOSE_PENDING:'El cierre aún necesita confirmación del bróker.',SUBMISSION_UNCONFIRMED_NO_RESEND:'El envío necesita reconciliación. No se repetirá la solicitud.'})[reason] || 'Consulta el registro de esta cuenta para revisar la validación.';
}
export const macroDate = value => new Intl.DateTimeFormat('en-CA',{timeZone:'America/Bogota',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(value));
export const macroTime = (value, zone='America/Bogota') => Number.isFinite(Date.parse(value)) ? new Intl.DateTimeFormat('es-CO',{timeZone:zone,hour:'2-digit',minute:'2-digit',second:'2-digit',hour12:false}).format(new Date(value)) : 'Sin verificar';
export function macroCountdown(at, now) {
  const seconds=Math.max(0,Math.ceil((Date.parse(at)-now)/1000));
  if(!Number.isFinite(seconds))return 'Sin verificar';
  const days=Math.floor(seconds/86400);
  return `${days?`${days}d `:''}${String(Math.floor(seconds%86400/3600)).padStart(2,'0')}:${String(Math.floor(seconds%3600/60)).padStart(2,'0')}:${String(seconds%60).padStart(2,'0')}`;
}
export function freshMacroReport(report,now) {
  return report?.fresh===true && Number.isFinite(report.asOf) && Math.abs(now/1000-report.asOf)<=30;
}
export function macroQuote(report,now) {
  return freshMacroReport(report,now) && report.ask>0 && Number.isFinite(report.quoteTime) && Math.abs(now/1000-report.quoteTime)<=3 ? report.ask : null;
}
export async function loadMacroNews() {
  const {data,error}=await supabase.rpc('get_macro_news',{}).abortSignal(AbortSignal.timeout(20_000));
  if(error||!data||!Array.isArray(data.events)||!Array.isArray(data.reports)||!Number.isFinite(Date.parse(data.serverNow)))throw Error('No pudimos verificar el calendario macroeconómico.');
  return {...data,receivedAt:Date.now(),events:data.events.filter(e=>e&&Object.hasOwn(MACRO_LABELS,e.event_type)&&Number.isFinite(Date.parse(e.scheduled_at_utc)))};
}
