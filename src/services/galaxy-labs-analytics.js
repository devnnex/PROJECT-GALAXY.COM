const INVALID_ANALYTICS = 'No pudimos verificar los datos de Analytics. Actualiza para volver a intentarlo.';
const PERIODS = new Set([0, 7, 30, 90]);
const MAX_AMOUNT = 1e15;
const amounts = ['netProfit', 'grossProfit', 'grossLoss', 'commission', 'swap', 'fees'];
const counts = ['closedTrades', 'winningTrades', 'losingTrades', 'breakevenTrades'];
const finite = (value) => typeof value === 'number' && Number.isFinite(value) && Math.abs(value) <= MAX_AMOUNT;
const count = (value) => Number.isSafeInteger(value) && value >= 0 && value <= 1e9;
const dateTime = (value) => typeof value === 'string' && Number.isFinite(Date.parse(value));
const text = (value, maximum = 160) => typeof value === 'string' ? value.slice(0, maximum) : '';
const fail = () => { throw new Error(INVALID_ANALYTICS); };
const dateKey = (value) => {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T00:00:00Z`);
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value;
};

function normalizedFinancial(row) {
  if (!row || !amounts.every((key) => finite(row[key])) || !counts.every((key) => count(row[key])) || row.grossProfit < 0 || row.grossLoss < 0
    || row.winningTrades + row.losingTrades + row.breakevenTrades !== row.closedTrades) return fail();
  return Object.fromEntries([...amounts, ...counts].map((key) => [key, row[key]]));
}

function normalizedMetrics(row) {
  if (row === null) return null;
  if (!row || ![1, 2].includes(row.schemaVersion) || !Number.isSafeInteger(row.asOf) || !Number.isSafeInteger(row.since) || row.since < 0 || row.asOf < row.since
    || !/^[A-Z][A-Z0-9]{2,7}$/.test(row.currency) || !Number.isInteger(row.currencyDigits) || row.currencyDigits < 0 || row.currencyDigits > 8
    || row.dayBasis !== 'broker' || !Number.isInteger(row.serverUtcOffsetSeconds) || Math.abs(row.serverUtcOffsetSeconds) > 86400
    || !['balance', 'equity', 'floatingBot'].every((key) => finite(row[key])) || !count(row.excludedMixedPositions)) return fail();
  return { schemaVersion: row.schemaVersion, asOf: row.asOf, since: row.since, currency: row.currency, currencyDigits: row.currencyDigits, dayBasis: 'broker',
    serverUtcOffsetSeconds: row.serverUtcOffsetSeconds, balance: row.balance, equity: row.equity, floatingBot: row.floatingBot,
    excludedMixedPositions: row.excludedMixedPositions, ...normalizedFinancial(row) };
}

/** Accept only the owner-only analytics contract; never retain arbitrary fields or credentials. */
export function normalizeLabsAnalytics(data, { scope = 'admin' } = {}) {
  const own = scope === 'member';
  if (!data || (own ? data.canViewOwn !== true || typeof data.userId !== 'string' || !data.userId : data.canAdmin !== true) || !dateTime(data.serverNow) || !PERIODS.has(data.periodDays) || !Array.isArray(data.accounts) || data.accounts.length > 1000) return fail();
  const identities = new Set();
  const accounts = data.accounts.map((row) => {
    if (!row || typeof row.connectionId !== 'string' || !row.connectionId || row.connectionId.length > 64 || identities.has(row.connectionId)
      || typeof row.login !== 'string' || !/^[1-9][0-9]{0,17}$/.test(row.login) || !['demo', 'real'].includes(row.accountType) || !dateTime(row.createdAt)
      || row.disconnectedAt != null && !dateTime(row.disconnectedAt) || row.lastSeenAt != null && !dateTime(row.lastSeenAt)
      || !Array.isArray(row.daily) || row.daily.length > 40000 || !Array.isArray(row.activity) || row.activity.length > 500
      || !Array.isArray(row.events) || row.events.length > 200 || !finite(row.activeSeconds) || row.activeSeconds < 0 || !finite(row.pausedSeconds) || row.pausedSeconds < 0
      || row.unobservedSeconds != null && (!finite(row.unobservedSeconds) || row.unobservedSeconds < 0)) return fail();
    identities.add(row.connectionId);
    if (own && row.userId !== data.userId) return fail();
    const dates = new Set();
    const daily = row.daily.map((day) => {
      if (!dateKey(day?.date) || dates.has(day.date)) return fail();
      dates.add(day.date);
      return { date: day.date, ...normalizedFinancial(day) };
    }).sort((a, b) => a.date.localeCompare(b.date));
    const activity = row.activity.map((interval) => {
      if (!['active', 'paused'].includes(interval?.state) || !dateTime(interval.from) || !dateTime(interval.to) || Date.parse(interval.to) < Date.parse(interval.from)) return fail();
      return { state: interval.state, from: interval.from, to: interval.to };
    });
    const events = row.events.map((event) => {
      if (!dateTime(event?.at) || typeof event.kind !== 'string') return fail();
      return { at: event.at, kind: text(event.kind, 48), state: text(event.state, 48) };
    }).sort((a, b) => Date.parse(b.at) - Date.parse(a.at));
    return { connectionId: text(row.connectionId, 64), userId: text(row.userId, 64), name: text(row.name), username: text(row.username), email: text(row.email, 254),
      login: row.login, accountType: row.accountType, server: row.accountType === 'real' ? 'DerivSVG-Server' : 'Deriv-Demo', createdAt: row.createdAt,
      disconnectedAt: row.disconnectedAt || null, status: text(row.status, 32), lastSeenAt: row.lastSeenAt || null, metrics: normalizedMetrics(row.metrics), daily, activity, events,
      activeSeconds: row.activeSeconds, pausedSeconds: row.pausedSeconds, unobservedSeconds: row.unobservedSeconds ?? null,
      activityTruncated: row.activityTruncated === true, eventsTruncated: row.eventsTruncated === true };
  });
  return { canAdmin: !own, ...(own ? { canViewOwn: true, userId: data.userId } : {}), serverNow: data.serverNow, periodDays: data.periodDays, accounts, receivedAt: Date.now() };
}

export function analyticsMoney(value, currency = 'USD', digits = 2) {
  if (!finite(value)) return '—';
  const code = /^[A-Z][A-Z0-9]{2,7}$/.test(currency) ? currency : '';
  const precision = Number.isInteger(digits) ? Math.max(0, Math.min(8, digits)) : 2;
  return `${new Intl.NumberFormat('es-CO', { minimumFractionDigits: precision, maximumFractionDigits: precision }).format(Object.is(value, -0) ? 0 : value)}${code ? ` ${code}` : ''}`;
}

export function analyticsDuration(seconds) {
  if (!finite(seconds) || seconds < 0) return '—';
  const minutes = Math.floor(seconds / 60), hours = Math.floor(minutes / 60), days = Math.floor(hours / 24);
  if (days) return `${days}d ${hours % 24}h`;
  if (hours) return `${hours}h ${minutes % 60}m`;
  if (minutes) return `${minutes}m`;
  return `${Math.floor(seconds)}s`;
}

export function analyticsDate(value, { clock = false } = {}) {
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) return '—';
  return new Intl.DateTimeFormat('es-CO', { day: '2-digit', month: 'short', ...(clock ? { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' } : {}), timeZone: 'UTC' }).format(date);
}

export function analyticsSummary(account, periodDays = 0) {
  if (!account?.metrics) return null;
  const summary = periodDays === 0 ? Object.fromEntries([...amounts, ...counts].map((key) => [key, account.metrics[key]]))
    : account.daily.reduce((totals, day) => { for (const key of [...amounts, ...counts]) totals[key] += day[key]; return totals; }, Object.fromEntries([...amounts, ...counts].map((key) => [key, 0])));
  let cumulative = 0, peak = 0, maximumDailyDrawdown = 0;
  for (const day of account.daily) { cumulative += day.netProfit; peak = Math.max(peak, cumulative); maximumDailyDrawdown = Math.max(maximumDailyDrawdown, peak - cumulative); }
  return { ...summary, winRate: summary.closedTrades ? summary.winningTrades / summary.closedTrades * 100 : null,
    profitFactor: summary.grossLoss > 0 ? summary.grossProfit / summary.grossLoss : null,
    maximumDailyDrawdown };
}

/** All calendar cells use UTC observation intervals, independent of the broker financial day. */
export function analyticsCalendar(activity, serverNow, periodDays = 0) {
  const now = Date.parse(serverNow);
  if (!Number.isFinite(now)) return [];
  const today = Math.floor(now / 86400000) * 86400000;
  const length = Math.min(42, periodDays || 42);
  const start = today - (length - 1) * 86400000;
  const days = Array.from({ length }, (_, index) => ({ date: new Date(start + index * 86400000).toISOString().slice(0, 10), activeSeconds: 0, pausedSeconds: 0 }));
  for (const interval of activity || []) {
    if (!['active', 'paused'].includes(interval?.state)) continue;
    let from = Math.max(start, Date.parse(interval.from)), to = Math.min(now, Date.parse(interval.to));
    if (!Number.isFinite(from) || !Number.isFinite(to) || to <= from) continue;
    while (from < to) {
      const index = Math.floor((from - start) / 86400000), end = Math.min(to, start + (index + 1) * 86400000);
      if (days[index]) days[index][`${interval.state}Seconds`] += (end - from) / 1000;
      from = end;
    }
  }
  return days;
}

export function analyticsCurve(daily, width = 640, height = 190) {
  if (!daily?.length) return { points: [], line: '', area: '', baseline: height / 2 };
  let total = 0;
  const values = [{ date: daily[0].date, value: 0, opening: true }, ...daily.map((day) => ({ date: day.date, value: total += day.netProfit }))];
  const minimum = Math.min(0, ...values.map((point) => point.value)), maximum = Math.max(0, ...values.map((point) => point.value));
  const span = maximum - minimum || 1, top = 14, bottom = height - 14;
  const y = (value) => bottom - (value - minimum) / span * (bottom - top);
  const points = values.map((point, index) => ({ ...point, x: 10 + index / (values.length - 1) * (width - 20), y: maximum === minimum ? height / 2 : y(point.value) }));
  const baseline = maximum === minimum ? height / 2 : y(0);
  const line = points.map((point, index) => `${index ? 'L' : 'M'}${point.x.toFixed(2)},${point.y.toFixed(2)}`).join(' ');
  const area = `${line} L${points.at(-1).x.toFixed(2)},${baseline.toFixed(2)} L${points[0].x.toFixed(2)},${baseline.toFixed(2)} Z`;
  return { points, line, area, baseline };
}
