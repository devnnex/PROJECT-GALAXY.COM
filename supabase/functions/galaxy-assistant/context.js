const DEFAULT_TIME_ZONE = 'America/Bogota';
export function assistantTimeZone(value) {
  try { return new Intl.DateTimeFormat('en', { timeZone: value || DEFAULT_TIME_ZONE }).resolvedOptions().timeZone; }
  catch { return DEFAULT_TIME_ZONE; }
}

export function dateInZone(value, timeZone) {
  const parts = new Intl.DateTimeFormat('en', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date(value));
  const part = (type) => parts.find((item) => item.type === type).value;
  return `${part('year')}-${part('month')}-${part('day')}`;
}

export function navigationRequested(query, history = []) {
  if (/\b(?:no (?:me )?(?:lleves|abras|muestres)|solo (?:explica|quiero saber)|do not (?:open|navigate))\b/i.test(query)) return false;
  if (/\b(?:ll[eé]vame|llevarme|abre|abrir|[aá]breme|mu[eé]strame|mostrarme|ir a|quiero (?:ver|entrar)|go to|take me|open|show me)\b/i.test(query)) return true;
  return query.length < 120 && /^(?:la |el |esa|ese|primera|segunda|tercera|s[ií]\b|yes\b|the |first|second|\d{1,2}(?::\d{2})?\b)/i.test(query.trim()) && history.filter(({ role }) => role === 'user').slice(0, -1).slice(-2).some(({ content }) => navigationRequested(content));
}

export async function loadAssistantContext({ input, rpc, now = new Date() }) {
  const timeZone = assistantTimeZone(input.timeZone);
  const today = dateInZone(now, timeZone);
  const tomorrow = new Date(`${today}T12:00:00Z`); tomorrow.setUTCDate(tomorrow.getUTCDate() + 1);
  let context = { now: new Date(now).toISOString(), timeZone, today, tomorrow: tomorrow.toISOString().slice(0, 10), calendarState: 'not_requested', events: [] };
  const recent = input.messages.filter(({ role }) => role === 'user').slice(-3).map(({ content }) => content).join(' ');
  if (/noticia|macro|\bnfp\b|\bcpi\b|\bppi\b|fomc|inflaci[oó]n|payroll|buy.?stop|news|publication|publicaci[oó]n/i.test(recent)) {
    context.macroNews = { state: 'unavailable', timeZone: 'America/Bogota' };
    if (rpc) try {
      const result = await rpc('get_macro_news', {});
      if (result.error || !Array.isArray(result.data?.events) || !Array.isArray(result.data?.reports)) throw Error('UNAVAILABLE');
      const current = new Date(now).getTime();
      const events = result.data.events.filter(e => Number.isFinite(Date.parse(e.scheduled_at_utc)))
        .sort((a,b) => Date.parse(a.scheduled_at_utc)-Date.parse(b.scheduled_at_utc));
      context.macroNews = { state: 'ready', timeZone: 'America/Bogota', strategy: result.data.strategy,
        events: events.filter(e => Date.parse(e.scheduled_at_utc) >= current - 86400000).slice(0, 10),
        reports: result.data.reports.map(r => ({ ...r, fresh: r.fresh === true && Math.abs(current/1000-r.asOf) <= 30,
          quoteFresh: r.fresh === true && Math.abs(current/1000-r.asOf) <= 30 && Math.abs(current/1000-r.quoteTime) <= 3 })) };
    } catch { /* Explicit unavailable state prevents invented economic/EA data. */ }
  }
  if (!/reuni[oó]n|reuniones|calendario|agenda|sesi[oó]n|evento|ma[nñ]ana|meeting|tomorrow|schedule|calendar|pr[oó]xima|esta tarde/i.test(recent)) return context;
  if (!rpc) return { ...context, calendarState: 'unavailable' };
  const from = new Date(new Date(now).getTime() - 7 * 86400000);
  const to = new Date(from.getTime() + 62 * 86400000);
  try {
    // Use the caller's JWT and existing RPC permissions; never read with service_role.
    const result = await rpc('get_calendar_events', { p_from: from.toISOString(), p_to: to.toISOString() });
    if (result.error || !Array.isArray(result.data?.events)) throw new Error('CALENDAR_UNAVAILABLE');
    const valid = result.data.events.filter((event) => typeof event.id === 'string' && typeof event.title === 'string' && Number.isFinite(Date.parse(event.startsAt)) && Number.isFinite(Date.parse(event.endsAt)));
    // Keep the nearest upcoming sessions first while preserving a small recent history.
    const upcoming = valid.filter((event) => Date.parse(event.endsAt) > new Date(now).getTime());
    const past = valid.filter((event) => Date.parse(event.endsAt) <= new Date(now).getTime());
    upcoming.sort((a, b) => Date.parse(a.startsAt) - Date.parse(b.startsAt));
    past.sort((a, b) => Date.parse(b.startsAt) - Date.parse(a.startsAt));
    const selected = [...upcoming.slice(0, 32), ...past.slice(0, 4)];
    return { ...context, calendarState: 'ready', from: from.toISOString(), to: to.toISOString(), truncated: selected.length < valid.length,
      events: selected.map((event) => ({ id: event.id, title: event.title.replace(/[\r\n]/g, ' ').slice(0, 140), kind: event.kind === 'MEETING' ? 'MEETING' : 'EVENT', startsAt: event.startsAt, endsAt: event.endsAt, date: dateInZone(event.startsAt, timeZone), localTime: new Intl.DateTimeFormat('es-CO', { timeZone, hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date(event.startsAt)) })),
    };
  } catch { return { ...context, calendarState: 'unavailable' }; }
}

export function assistantActions(parsed, sections, context, query, history = []) {
  const events = context.events || [];
  const eventIds = [...new Set(Array.isArray(parsed.eventIds) ? parsed.eventIds : [])];
  const eventActions = sections.some(({ id }) => id === 'calendar') ? eventIds.map((id) => events.find((event) => event.id === id)).filter(Boolean).slice(0, 3).map((event) => ({ type: 'calendar_event', section: 'calendar', eventId: event.id, date: event.date, label: `${event.title} · ${event.date} ${event.localTime}` })) : [];
  const sectionActions = parsed.destinations.filter((id) => sections.some((section) => section.id === id) && (!eventActions.length || id !== 'calendar')).map((id) => ({ type: 'navigate', section: id, label: sections.find((section) => section.id === id).label }));
  const actions = [...eventActions, ...sectionActions].slice(0, 3);
  // Only explicit navigation can move the user, and multiple matching meetings need a choice.
  const autoAction = parsed.autoNavigate === true && navigationRequested(query, history) && (eventActions.length === 1 || (!eventActions.length && actions.length === 1)) ? actions[0] : null;
  return { actions, autoAction };
}
