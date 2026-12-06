import { useEffect, useMemo, useRef, useState } from 'react';
import { CalendarDays, Check, ChevronLeft, ChevronRight, Clock3, Globe2, Info, Plus, Repeat2, Trash2, Video, X } from 'lucide-react';
import { api } from '../services/api';
import { isMonthlySchedule, monthlySessionDates } from '../services/calendar-scheduling';
import { lockAppScroll } from '../services/lock-app-scroll';

const WEEKDAYS = ['LUN', 'MAR', 'MIÉ', 'JUE', 'VIE', 'SÁB', 'DOM'];
const MONTHS = ['Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio', 'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre'];
const pad = (value) => String(value).padStart(2, '0');
const localInputValue = (date) => `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
const dateKey = (date) => `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
const validLocalDate = (value) => { const date = new Date(value); return Number.isFinite(date.getTime()) ? date : null; };
const defaultRepeatUntil = (startsAt) => { const date = validLocalDate(startsAt); if (!date) return ''; date.setDate(date.getDate() + 28); return dateKey(date); };

function firstGridDay(month) {
  const value = new Date(month.getFullYear(), month.getMonth(), 1);
  value.setDate(value.getDate() - ((value.getDay() + 6) % 7));
  value.setHours(0, 0, 0, 0);
  return value;
}

function calendarDays(month) {
  const first = firstGridDay(month); const lastOfMonth = new Date(month.getFullYear(), month.getMonth() + 1, 0);
  const rows = Math.ceil((((new Date(month.getFullYear(), month.getMonth(), 1).getDay() + 6) % 7) + lastOfMonth.getDate()) / 7);
  return Array.from({ length: Math.max(35, rows * 7) }, (_, index) => {
    const day = new Date(first); day.setDate(first.getDate() + index); return day;
  });
}

function eventState(event, now) {
  if (event.status === 'FINISHED' || new Date(event.endsAt).getTime() <= now) return 'FINISHED';
  if (new Date(event.startsAt).getTime() <= now) return 'LIVE';
  return 'UPCOMING';
}

function dateLabel(value, options) { return new Intl.DateTimeFormat('es-CO', { ...(options.hour ? { hourCycle: 'h23' } : {}), ...options }).format(new Date(value)); }

function useCalendarDialog(dialog, onClose, disabled = false) {
  const current = useRef({ onClose, disabled }); current.current = { onClose, disabled };
  useEffect(() => {
    const previous = document.activeElement, release = lockAppScroll();
    const focusable = () => [...dialog.current.querySelectorAll('button:not(:disabled), input:not(:disabled), select:not(:disabled), textarea:not(:disabled)')];
    (dialog.current.querySelector('form input') || focusable()[0])?.focus();
    const keydown = (event) => {
      if (event.key === 'Escape') { event.preventDefault(); if (!current.current.disabled) current.current.onClose(); }
      if (event.key === 'Tab') {
        const nodes = focusable(), first = nodes[0], last = nodes[nodes.length - 1];
        if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
        else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
      }
    };
    document.addEventListener('keydown', keydown);
    return () => { release(); document.removeEventListener('keydown', keydown); previous?.focus(); };
  }, []);
}

export function CreateEventModal({ onClose, onCreated, toast, initialMonth }) {
  const defaultStart = new Date(Date.now() + 60 * 60 * 1000); defaultStart.setMinutes(0, 0, 0);
  const defaultEnd = new Date(defaultStart.getTime() + 90 * 60 * 1000);
  const [form, setForm] = useState({ title: '', description: '', kind: 'MEETING', startsAt: localInputValue(defaultStart), endsAt: localInputValue(defaultEnd), recurrence: 'NONE', repeatUntil: '', month: initialMonth || dateKey(defaultStart).slice(0, 7) });
  const [busy, setBusy] = useState(false);
  const dialog = useRef(null);
  const monthly = isMonthlySchedule(form.recurrence);
  const sessionDates = monthlySessionDates(form.month, form.recurrence, new Date(), form.startsAt.slice(11));
  useCalendarDialog(dialog, onClose, busy);
  const update = (key, value) => setForm((current) => {
    if (key === 'startsAt') {
      const previousStart = validLocalDate(current.startsAt); const previousEnd = validLocalDate(current.endsAt); const nextStart = validLocalDate(value);
      const duration = previousStart && previousEnd && previousEnd > previousStart ? previousEnd.getTime() - previousStart.getTime() : 90 * 60 * 1000;
      const next = { ...current, startsAt: value, ...(nextStart ? { endsAt: localInputValue(new Date(nextStart.getTime() + duration)) } : {}) };
      if (nextStart && current.recurrence === 'WEEKLY' && (!current.repeatUntil || current.repeatUntil < dateKey(nextStart))) next.repeatUntil = defaultRepeatUntil(value);
      return next;
    }
    if (key === 'recurrence') return { ...current, recurrence: value, repeatUntil: value === 'WEEKLY' ? (current.repeatUntil || defaultRepeatUntil(current.startsAt)) : '' };
    return { ...current, [key]: value };
  });
  const submit = async (event) => {
    event.preventDefault();
    if (busy) return;
    const title = form.title.trim(); const description = form.description.trim(); const startsAt = validLocalDate(form.startsAt); const endsAt = validLocalDate(form.endsAt);
    if (!title) { toast('Escribe un nombre para la reunión.', 'error'); return; }
    if (!startsAt || !endsAt) { toast('Selecciona una fecha y hora válidas.', 'error'); return; }
    if (endsAt <= startsAt) { toast('La hora final debe ser posterior a la hora de inicio.', 'error'); return; }
    if (!monthly && startsAt.getTime() < Date.now() - 5 * 60_000) { toast('La fecha de inicio ya pasó. Selecciona una fecha próxima.', 'error'); return; }
    if (monthly && !sessionDates.length) { toast('No quedan sesiones futuras para ese mes y horario.', 'error'); return; }
    if (form.recurrence === 'WEEKLY' && (!form.repeatUntil || form.repeatUntil < dateKey(startsAt))) { toast('Selecciona hasta qué fecha se repetirá la reunión.', 'error'); return; }
    setBusy(true);
    try {
      const result = await api.createCalendarEvent({
        title, description, kind: form.kind,
        startsAt: startsAt.toISOString(), endsAt: endsAt.toISOString(),
        recurrence: form.recurrence, repeatUntil: form.recurrence === 'WEEKLY' ? form.repeatUntil : null,
        month: monthly ? `${form.month}-01` : null, timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      });
      toast(result.created === 1 ? 'Evento agregado al calendario.' : `${result.created} sesiones agregadas al calendario.`);
      onCreated(); onClose();
    } catch (error) { toast(error.message, 'error'); } finally { setBusy(false); }
  };
  return <div className="modal-backdrop calendar-modal-backdrop" onMouseDown={() => !busy && onClose()}><section ref={dialog} className="calendar-create-modal glass" role="dialog" aria-modal="true" aria-labelledby="calendar-create-title" onMouseDown={(event) => event.stopPropagation()}>
    <header><div><p className="eyebrow">PROGRAMACIÓN</p><h2 id="calendar-create-title">Nuevo evento</h2></div><label className="calendar-month-picker">Mes de la agenda<input aria-label="Mes para aplicar la programación" type="month" required={monthly} value={form.month} onChange={(event) => update('month', event.target.value)} /></label><button className="icon-button" disabled={busy} type="button" aria-label="Cerrar" onClick={onClose}><X /></button></header>
    <form onSubmit={submit}>
      <label>Título<input required maxLength="140" value={form.title} onChange={(event) => update('title', event.target.value)} placeholder="Sesión de análisis XAUUSD" /></label>
      <label>Descripción<textarea maxLength="800" rows="3" value={form.description} onChange={(event) => update('description', event.target.value)} placeholder="Contexto o indicaciones para los asistentes" /></label>
      <div className="calendar-form-row">
        <label>Tipo<select value={form.kind} onChange={(event) => update('kind', event.target.value)}><option value="MEETING">Reunión</option><option value="EVENT">Evento informativo</option></select></label>
        <label>Repetición<select value={form.recurrence} onChange={(event) => update('recurrence', event.target.value)}><option value="NONE">No se repite</option><option value="WEEKLY">Cada semana</option><option value="MONTH_WEEKDAYS">Aplicar al mes · lunes a viernes</option><option value="MONTH_SATURDAYS">Aplicar al mes · solo sábados</option></select></label>
      </div>
      <div className="calendar-form-row">
        <label>{monthly ? 'Hora de inicio' : 'Inicio'}<input required type={monthly ? 'time' : 'datetime-local'} value={monthly ? form.startsAt.slice(11) : form.startsAt} onChange={(event) => update('startsAt', monthly ? `${form.startsAt.slice(0, 11)}${event.target.value}` : event.target.value)} /></label>
        <label>{monthly ? 'Hora final' : 'Final'}<input required type={monthly ? 'time' : 'datetime-local'} value={monthly ? form.endsAt.slice(11) : form.endsAt} onChange={(event) => update('endsAt', monthly ? `${form.endsAt.slice(0, 11)}${event.target.value}` : event.target.value)} /></label>
      </div>
      {form.recurrence === 'WEEKLY' && <label>Repetir hasta<input required type="date" min={form.startsAt.slice(0, 10)} value={form.repeatUntil} onChange={(event) => update('repeatUntil', event.target.value)} /></label>}
      {monthly && <div className="calendar-schedule-preview" role="status"><Repeat2 /><span><strong>{sessionDates.length} sesiones · {form.recurrence === 'MONTH_SATURDAYS' ? 'solo sábados' : 'lunes a viernes'}</strong><small>Se aplicará el horario de inicio y final a cada fecha futura del mes elegido, en tu zona horaria. No se programan fechas pasadas.</small></span></div>}
      <div className="calendar-auto-access"><Check /><span><strong>Ingreso automático durante la sesión</strong><small>Las reuniones del calendario no solicitan invitación ni aprobación. Las reuniones manuales no cambian.</small></span></div>
      <footer><button className="secondary-button" disabled={busy} type="button" onClick={onClose}>Cancelar</button><button className="primary-button" disabled={busy || (monthly && !sessionDates.length)}><CalendarDays /> {busy ? 'Programando…' : 'Agregar al calendario'}</button></footer>
    </form>
  </section></div>;
}

function EventDetail({ event, now, canDelete, deleting, onClose, onJoin, onDelete }) {
  const dialog = useRef(null);
  useCalendarDialog(dialog, onClose, deleting);
  if (!event) return null;
  const state = eventState(event, now); const isMeeting = event.kind === 'MEETING';
  return <div className="modal-backdrop calendar-modal-backdrop" onMouseDown={() => !deleting && onClose()}><section ref={dialog} className="calendar-event-detail glass" role="dialog" aria-modal="true" aria-labelledby="calendar-event-title" onMouseDown={(click) => click.stopPropagation()}>
    <header><span className={`calendar-detail-icon ${state.toLowerCase()}`}>{isMeeting ? <Video /> : <Info />}</span><button className="icon-button" type="button" aria-label="Cerrar" onClick={onClose}><X /></button></header>
    <p className="eyebrow">{state === 'LIVE' ? 'EN VIVO AHORA' : state === 'FINISHED' ? 'FINALIZADO' : isMeeting ? 'PRÓXIMA REUNIÓN' : 'PRÓXIMO EVENTO'}</p>
    <h2 id="calendar-event-title">{event.title}</h2>
    {event.description && <p className="calendar-detail-description">{event.description}</p>}
    <div className="calendar-detail-meta"><span><CalendarDays /> {dateLabel(event.startsAt, { weekday: 'long', day: 'numeric', month: 'long' })}</span><span><Clock3 /> {dateLabel(event.startsAt, { hour: '2-digit', minute: '2-digit' })} – {dateLabel(event.endsAt, { hour: '2-digit', minute: '2-digit' })}</span>{event.recurring && <span><Repeat2 /> Sesión de una serie</span>}</div>
    {isMeeting && <div className={`calendar-access-note ${state.toLowerCase()}`}>{state === 'LIVE' ? 'La sala está habilitada. Entrarás directamente, sin sala de espera.' : state === 'UPCOMING' ? `La sala se habilita ${dateLabel(event.startsAt, { weekday: 'long', hour: '2-digit', minute: '2-digit' })}.` : 'La franja programada para esta reunión ya terminó.'}</div>}
    <footer>{canDelete && isMeeting && <button className="calendar-delete-button" type="button" disabled={deleting} onClick={() => onDelete(event)}><Trash2 /> {deleting ? 'Eliminando…' : 'Eliminar reunión'}</button>}<button className="secondary-button" type="button" disabled={deleting} onClick={onClose}>Cerrar</button>{isMeeting && <button className="primary-button" type="button" disabled={deleting || state !== 'LIVE'} onClick={() => onJoin(event)}><Video /> {state === 'LIVE' ? 'Unirse a la reunión' : state === 'UPCOMING' ? 'Aún no disponible' : 'Reunión finalizada'}</button>}</footer>
  </section></div>;
}

export default function CalendarPage({ toast, onJoin, focusRequest }) {
  const focusDate = focusRequest?.date && /^\d{4}-\d{2}-\d{2}$/.test(focusRequest.date) ? new Date(`${focusRequest.date}T12:00:00`) : null;
  const [month, setMonth] = useState(() => { const now = focusDate || new Date(); return new Date(now.getFullYear(), now.getMonth(), 1); });
  const [activeDay, setActiveDay] = useState(() => dateKey(focusDate || new Date()));
  const loadVersion = useRef(0), handledFocus = useRef(null), loadedFocus = useRef(null), lastFocus = useRef(focusRequest?.id);
  const [events, setEvents] = useState([]); const [canManage, setCanManage] = useState(false); const [canDelete, setCanDelete] = useState(false); const [loading, setLoading] = useState(true); const [deletingId, setDeletingId] = useState(null); const [createOpen, setCreateOpen] = useState(false); const [selected, setSelected] = useState(null); const [clock, setClock] = useState(Date.now()); const [serverOffset, setServerOffset] = useState(0);
  const days = useMemo(() => calendarDays(month), [month]);
  const range = useMemo(() => { const last = days[days.length - 1]; return { from: days[0].toISOString(), to: new Date(last.getFullYear(), last.getMonth(), last.getDate() + 1).toISOString() }; }, [days]);
  const load = async () => {
    const version = ++loadVersion.current;
    const focusId = focusRequest?.id;
    setLoading(true);
    try { const result = await api.getCalendarEvents(range); if (version !== loadVersion.current) return; loadedFocus.current = focusId; const serverTime = new Date(result.serverNow || Date.now()).getTime(); setEvents(result.events || []); setCanManage(Boolean(result.canManage)); setCanDelete(Boolean(result.canDelete)); setServerOffset(serverTime - Date.now()); setClock(serverTime); }
    catch (error) { if (version === loadVersion.current) toast(error.message, 'error'); } finally { if (version === loadVersion.current) setLoading(false); }
  };
  useEffect(() => { load(); return () => { loadVersion.current += 1; }; }, [range.from, range.to]);
  useEffect(() => {
    setSelected(null);
    if (focusDate) {
      setActiveDay(dateKey(focusDate));
      const sameMonth = month.getFullYear() === focusDate.getFullYear() && month.getMonth() === focusDate.getMonth();
      if (!sameMonth) setMonth(new Date(focusDate.getFullYear(), focusDate.getMonth(), 1));
      else if (lastFocus.current !== focusRequest.id) load();
    }
    lastFocus.current = focusRequest?.id;
  }, [focusRequest?.id]);
  useEffect(() => {
    if (!focusDate || loading || loadedFocus.current !== focusRequest.id || handledFocus.current === focusRequest.id || month.getMonth() !== focusDate.getMonth() || month.getFullYear() !== focusDate.getFullYear()) return;
    const event = events.find((item) => item.id === focusRequest.eventId);
    if (event) { setSelected(event); handledFocus.current = focusRequest.id; }
  }, [focusRequest?.id, loading, events, month]);
  useEffect(() => { const timer = setInterval(() => setClock(Date.now() + serverOffset), 5_000); return () => clearInterval(timer); }, [serverOffset]);
  const byDay = useMemo(() => events.reduce((map, item) => { const key = dateKey(new Date(item.startsAt)); if (!map[key]) map[key] = []; map[key].push(item); return map; }, {}), [events]);
  const upcoming = useMemo(() => events.filter((event) => new Date(event.endsAt).getTime() > clock).sort((a, b) => new Date(a.startsAt) - new Date(b.startsAt)).slice(0, 8), [events, clock]);
  const selectDay = (day) => { setActiveDay(dateKey(day)); if (day.getMonth() !== month.getMonth() || day.getFullYear() !== month.getFullYear()) setMonth(new Date(day.getFullYear(), day.getMonth(), 1)); };
  const moveMonth = (amount) => { const next = new Date(month.getFullYear(), month.getMonth() + amount, 1); setMonth(next); setActiveDay(dateKey(next)); };
  const moveWeek = (amount) => { const next = new Date(`${activeDay}T12:00:00`); next.setDate(next.getDate() + amount * 7); selectDay(next); };
  const today = () => selectDay(new Date());
  const week = useMemo(() => { const first = new Date(`${activeDay}T12:00:00`); first.setDate(first.getDate() - ((first.getDay() + 6) % 7)); return Array.from({ length: 7 }, (_, index) => { const day = new Date(first); day.setDate(day.getDate() + index); return day; }); }, [activeDay]);
  const dayEvents = [...(byDay[activeDay] || [])].sort((a, b) => new Date(a.startsAt) - new Date(b.startsAt));
  const timezone = Intl.DateTimeFormat().resolvedOptions().timeZone?.split('/').pop().replaceAll('_', ' ') || 'Local';
  const join = (event) => { setSelected(null); onJoin({ roomCode: event.roomCode, id: `calendar-${event.id}-${Date.now()}` }); };
  const removeMeeting = async (event) => {
    if (!canDelete || deletingId || !window.confirm(`¿Eliminar definitivamente "${event.title}" del calendario?`)) return;
    setDeletingId(event.id);
    try { await api.deleteCalendarMeeting(event.id); setSelected(null); await load(); toast('Reunión eliminada del calendario.'); }
    catch (error) { toast(error.message, 'error'); } finally { setDeletingId(null); }
  };
  return <div className="calendar-page">
    <header className="calendar-page-head"><div><p className="eyebrow">AGENDA DE LA COMUNIDAD</p><h1>{MONTHS[month.getMonth()]} de {month.getFullYear()}</h1><p>Consulta las sesiones programadas y entra directamente cuando estén en vivo.</p></div>{canManage && <button className="primary-button compact" onClick={() => setCreateOpen(true)}><Plus /> Nuevo evento</button>}</header>
    <div className="calendar-toolbar"><span role="status">{loading ? 'Actualizando calendario…' : 'Tu agenda, en tu zona horaria'}</span><div><button className="icon-button" aria-label="Mes anterior" onClick={() => moveMonth(-1)}><ChevronLeft /></button><button className="calendar-today" onClick={today}>Hoy</button><button className="icon-button" aria-label="Mes siguiente" onClick={() => moveMonth(1)}><ChevronRight /></button></div></div>
    <div className="calendar-layout">
      <section className="calendar-board surface">
        <div className="calendar-month-title"><button className="icon-button" aria-label="Mes anterior" onClick={() => moveMonth(-1)}><ChevronLeft /></button><strong>{MONTHS[month.getMonth()]} de {month.getFullYear()}</strong><button className="icon-button" aria-label="Mes siguiente" onClick={() => moveMonth(1)}><ChevronRight /></button></div>
        <div className="calendar-weekdays">{WEEKDAYS.map((day) => <span key={day}>{day}</span>)}</div>
        <div className="calendar-grid">{days.map((day) => { const key = dateKey(day), items = byDay[key] || []; return <button type="button" className={`calendar-date ${day.getMonth() !== month.getMonth() ? 'outside' : ''} ${key === activeDay ? 'selected' : ''}`} key={key} onClick={() => selectDay(day)} aria-pressed={key === activeDay} aria-current={key === dateKey(new Date()) ? 'date' : undefined} aria-label={`${dateLabel(day, { day: 'numeric', month: 'long' })}, ${items.length} eventos`}><span>{day.getDate()}</span><span className="calendar-date-dots">{items.slice(0, 3).map((event) => <i className={eventState(event, clock).toLowerCase()} key={event.id} />)}</span></button>; })}</div>
        <p className="calendar-legend"><i /> Hay eventos</p>
      </section>
      <div className="calendar-week-strip" aria-label="Fechas de la semana"><button className="icon-button" aria-label="Semana anterior" onClick={() => moveWeek(-1)}><ChevronLeft /></button><div>{week.map((day, index) => { const key = dateKey(day); return <button key={key} className={key === activeDay ? 'selected' : ''} onClick={() => selectDay(day)} aria-pressed={key === activeDay} aria-current={key === dateKey(new Date()) ? 'date' : undefined} aria-label={dateLabel(day, { weekday: 'long', day: 'numeric', month: 'long' })}><small>{['L', 'M', 'X', 'J', 'V', 'S', 'D'][index]}</small><strong>{day.getDate()}</strong><span className="calendar-date-dots">{(byDay[key] || []).slice(0, 2).map((event) => <i key={event.id} className={eventState(event, clock).toLowerCase()} />)}</span></button>; })}</div><button className="icon-button" aria-label="Semana siguiente" onClick={() => moveWeek(1)}><ChevronRight /></button></div>
      <section className="calendar-agenda" aria-label="Agenda del día"><header><h2>{dateLabel(`${activeDay}T12:00:00`, { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })}</h2><p><Globe2 /> Horas en tu zona: {timezone}</p></header><div className="calendar-day-events">{dayEvents.length ? dayEvents.map((event) => { const state = eventState(event, clock); return <article className={`calendar-session ${state.toLowerCase()}`} key={event.id}><div className="calendar-session-time"><strong>{dateLabel(event.startsAt, { hour: '2-digit', minute: '2-digit' })}</strong><span>– {dateLabel(event.endsAt, { hour: '2-digit', minute: '2-digit' })}</span></div><div className="calendar-session-copy"><div className="calendar-session-tags"><span>{state === 'LIVE' ? 'EN VIVO' : state === 'FINISHED' ? 'FINALIZADO' : event.kind === 'MEETING' ? 'REUNIÓN' : 'EVENTO'}</span>{event.recurring && <span><Repeat2 /> Se repite</span>}</div><h3>{event.title}</h3><p>{event.description || (event.kind === 'MEETING' ? 'Ingreso automático durante la franja programada.' : 'Evento de la comunidad.')}</p></div><div className="calendar-session-actions"><button className="secondary-button" onClick={() => setSelected(event)}>Ver detalles <ChevronRight /></button>{state === 'LIVE' && event.kind === 'MEETING' && <button className="primary-button" onClick={() => join(event)}><Video /> Unirse ahora</button>}</div></article>; }) : <div className="calendar-day-empty"><CalendarDays /><span>{loading ? 'Consultando sesiones…' : 'No hay sesiones para este día.'}</span></div>}</div></section>
      <aside className="calendar-upcoming"><div className="calendar-upcoming-title"><h2>Próximos eventos</h2><span>{upcoming.length}</span></div>{upcoming.length ? upcoming.map((event) => { const state = eventState(event, clock); return <article className={state.toLowerCase()} key={event.id} onClick={() => setSelected(event)}><div className="calendar-upcoming-state"><span>{state === 'LIVE' ? 'AHORA' : dateLabel(event.startsAt, { day: 'numeric', month: 'short' }).toUpperCase()}</span><i>{state === 'LIVE' ? 'LIVE' : event.kind === 'MEETING' ? 'REUNIÓN' : 'EVENTO'}</i></div><h3>{event.title}</h3><p><Clock3 /> {dateLabel(event.startsAt, { hour: '2-digit', minute: '2-digit' })} – {dateLabel(event.endsAt, { hour: '2-digit', minute: '2-digit' })}</p><small>{event.description || (event.kind === 'MEETING' ? 'Ingreso automático durante la franja programada.' : 'Evento de la comunidad.')}</small>{state === 'LIVE' && event.kind === 'MEETING' && <button className="primary-button" onClick={(click) => { click.stopPropagation(); join(event); }}><Video /> Unirse ahora</button>}</article>; }) : <div className="calendar-empty"><CalendarDays /><strong>Agenda despejada</strong><p>No hay eventos próximos en este mes.</p></div>}</aside>
    </div>
    {createOpen && <CreateEventModal toast={toast} initialMonth={dateKey(month).slice(0, 7)} onClose={() => setCreateOpen(false)} onCreated={load} />}
    {selected && <EventDetail event={selected} now={clock} canDelete={canDelete} deleting={deletingId === selected.id} onClose={() => setSelected(null)} onJoin={join} onDelete={removeMeeting} />}
  </div>;
}
