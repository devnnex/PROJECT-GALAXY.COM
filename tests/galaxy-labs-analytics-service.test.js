import { describe, expect, it } from 'vitest';
import { analyticsCalendar, analyticsCurve, analyticsDuration, analyticsMoney, analyticsSummary, normalizeLabsAnalytics } from '../src/services/galaxy-labs-analytics';

const financial = (updates = {}) => ({ netProfit: 90, grossProfit: 120, grossLoss: 20, commission: -8, swap: -1, fees: -1,
  closedTrades: 3, winningTrades: 2, losingTrades: 1, breakevenTrades: 0, ...updates });
const metrics = (updates = {}) => ({ schemaVersion: 1, asOf: 1796300000, since: 1796200000, currency: 'USD', currencyDigits: 2, dayBasis: 'broker', serverUtcOffsetSeconds: 7200,
  balance: 2000, equity: 1995, floatingBot: -5, excludedMixedPositions: 0, ...financial(), ...updates });
const account = (updates = {}) => ({ connectionId: 'connection-a', userId: 'member-a', login: '1234567', accountType: 'demo', server: 'Deriv-Demo', createdAt: '2026-12-01T00:00:00Z', disconnectedAt: null,
  status: 'active', lastSeenAt: '2026-12-03T12:00:00Z', name: 'Fixture Member', username: 'member', email: 'member@example.invalid', metrics: metrics(), daily: [{ date: '2026-12-02', ...financial() }], activity: [], events: [],
  activeSeconds: 7200, pausedSeconds: 1800, unobservedSeconds: 600, ...updates });
const response = (updates = {}) => ({ canAdmin: true, serverNow: '2026-12-03T12:00:00Z', periodDays: 30, accounts: [account()], ...updates });

describe('private analytics transport normalization', () => {
  it('preserves the account-wide calculation version for manual-inclusive results', () => {
    const result = normalizeLabsAnalytics(response({ accounts: [account({ metrics: metrics({ schemaVersion: 2 }) })] }));
    expect(result.accounts[0].metrics.schemaVersion).toBe(2);
    expect(result.accounts[0].metrics.balance).toBe(2000);
    expect(() => normalizeLabsAnalytics(response({ accounts: [account({ metrics: metrics({ schemaVersion: 3 }) })] }))).toThrow();
  });
  it('accepts an own-data response separately and rejects mixed ownership or administrative access', () => {
    const own = response({ canAdmin: false, canViewOwn: true, userId: 'member-a' });
    expect(normalizeLabsAnalytics(own, { scope: 'member' })).toMatchObject({ canAdmin: false, canViewOwn: true, userId: 'member-a' });
    expect(() => normalizeLabsAnalytics(own)).toThrow();
    expect(() => normalizeLabsAnalytics(response(), { scope: 'member' })).toThrow();
    expect(() => normalizeLabsAnalytics({ ...own, accounts: [account({ userId: 'member-b' })] }, { scope: 'member' })).toThrow();
  });
  it('projects every level and drops credentials or arbitrary backend data', () => {
    const row = account({ password: 'never-retain', encryptedPassword: 'never-retain', metrics: metrics({ secret: 'never-retain' }),
      daily: [{ date: '2026-12-02', ...financial(), password: 'never-retain' }], events: [{ at: '2026-12-03T11:00:00Z', kind: 'requested_pause', state: 'paused', password: 'never-retain' }] });
    const result = normalizeLabsAnalytics(response({ accounts: [row], token: 'never-retain' }));
    expect(result.accounts[0]).toMatchObject({ connectionId: 'connection-a', metrics: { netProfit: 90, currency: 'USD' } });
    expect(Number.isFinite(result.receivedAt)).toBe(true);
    expect(JSON.stringify(result)).not.toContain('never-retain');
    expect(result.accounts[0].events).toEqual([{ at: '2026-12-03T11:00:00Z', kind: 'requested_pause', state: 'paused' }]);
  });

  it('requires an explicitly authorized response and known period', () => {
    for (const patch of [{ canAdmin: false }, { canAdmin: undefined }, { periodDays: 14 }, { serverNow: 'bad' }, { accounts: null }]) {
      expect(() => normalizeLabsAnalytics(response(patch))).toThrow('No pudimos verificar');
    }
  });

  it('accepts a connection with no first metrics without inventing zero results', () => {
    const result = normalizeLabsAnalytics(response({ accounts: [account({ metrics: null, daily: [] })] }));
    expect(result.accounts[0].metrics).toBeNull();
    expect(analyticsSummary(result.accounts[0], 30)).toBeNull();
  });

  it('rejects nonfinite or inconsistent metrics and ambiguous financial days', () => {
    for (const patch of [{ grossLoss: -1 }, { netProfit: Infinity }, { winningTrades: 20 }, { currency: '<script>' }, { since: 1796400000 }]) {
      expect(() => normalizeLabsAnalytics(response({ accounts: [account({ metrics: metrics(patch) })] }))).toThrow('No pudimos verificar');
    }
    for (const date of ['2026-13-01', '2026-02-30', 'not-a-date']) {
      expect(() => normalizeLabsAnalytics(response({ accounts: [account({ daily: [{ date, ...financial() }] })] }))).toThrow('No pudimos verificar');
    }
  });

  it('does not accept duplicate connections, duplicate days or numeric account ids', () => {
    expect(() => normalizeLabsAnalytics(response({ accounts: [account(), account()] }))).toThrow();
    expect(() => normalizeLabsAnalytics(response({ accounts: [account({ login: 1234567 })] }))).toThrow();
    expect(() => normalizeLabsAnalytics(response({ accounts: [account({ daily: [{ date: '2026-12-02', ...financial() }, { date: '2026-12-02', ...financial() }] })] }))).toThrow();
  });
});

describe('analytics financial calculations', () => {
  it('uses lifetime metrics for Todo and filtered daily values for finite periods', () => {
    const row = account({ metrics: metrics({ netProfit: 900 }), daily: [{ date: '2026-12-02', ...financial() }, { date: '2026-12-03', ...financial({ netProfit: -30, grossProfit: 0, grossLoss: 20 }) }] });
    expect(analyticsSummary(row, 0).netProfit).toBe(900);
    const range = analyticsSummary(row, 7);
    expect(range.netProfit).toBe(60);
    expect(range.closedTrades).toBe(6);
    expect(range.winRate).toBeCloseTo(4 / 6 * 100);
    expect(range.profitFactor).toBe(3);
    expect(range.maximumDailyDrawdown).toBe(30);
    expect(range).not.toHaveProperty('averageTrade');
  });

  it('measures drawdown from realized daily peaks with an opening zero baseline', () => {
    const daily = [100, -50, 20, -100].map((netProfit, i) => ({ date: `2026-12-0${i + 1}`, ...financial({ netProfit }) }));
    expect(analyticsSummary(account({ daily }), 30).maximumDailyDrawdown).toBe(130);
    const curve = analyticsCurve(daily);
    expect(curve.points.map((point) => point.value)).toEqual([0, 100, 50, 70, -30]);
    expect(curve.points[0].opening).toBe(true);
    expect(curve.points.every((point) => Number.isFinite(point.x) && Number.isFinite(point.y))).toBe(true);
    expect(curve.area).toMatch(/ Z$/);
  });

  it('keeps no-trade rates undefined and zero curves finite', () => {
    const empty = financial({ netProfit: 0, grossProfit: 0, grossLoss: 0, commission: 0, swap: 0, fees: 0, closedTrades: 0, winningTrades: 0, losingTrades: 0 });
    const summary = analyticsSummary(account({ metrics: metrics(empty), daily: [{ date: '2026-12-02', ...empty }] }), 0);
    expect(summary.winRate).toBeNull();
    expect(summary.profitFactor).toBeNull();
    expect(analyticsCurve([{ date: '2026-12-02', netProfit: 0 }]).points.every((point) => point.y === 95)).toBe(true);
    expect(analyticsCurve([]).points).toEqual([]);
  });

  it('formats each currency independently and never renders NaN or negative zero', () => {
    expect(analyticsMoney(1234.5, 'USD', 2)).toBe('1.234,50 USD');
    expect(analyticsMoney(1234.5, 'COP', 0)).toBe('1.235 COP');
    expect(analyticsMoney(-0, 'USD', 2)).toBe('0,00 USD');
    expect(analyticsMoney(NaN)).toBe('—');
    expect(analyticsMoney(null)).toBe('—');
    expect(analyticsDuration(97200)).toBe('1d 3h');
    expect(analyticsDuration(3660)).toBe('1h 1m');
    expect(analyticsDuration(null)).toBe('—');
  });
});

describe('observed UTC activity calendar', () => {
  it('splits confirmations across midnight and keeps unobserved days unknown', () => {
    const days = analyticsCalendar([{ state: 'active', from: '2026-12-01T23:00:00Z', to: '2026-12-02T01:00:00Z' }, { state: 'paused', from: '2026-12-02T02:00:00Z', to: '2026-12-02T02:30:00Z' }], '2026-12-03T12:00:00Z', 7);
    expect(days).toHaveLength(7);
    expect(days.find((day) => day.date === '2026-12-01')).toMatchObject({ activeSeconds: 3600, pausedSeconds: 0 });
    expect(days.find((day) => day.date === '2026-12-02')).toMatchObject({ activeSeconds: 3600, pausedSeconds: 1800 });
    expect(days.at(-1)).toEqual({ date: '2026-12-03', activeSeconds: 0, pausedSeconds: 0 });
  });

  it('caps the calendar at 42 days, clamps ongoing observations and ignores bad intervals', () => {
    const days = analyticsCalendar([{ state: 'active', from: '2026-12-03T11:00:00Z', to: '2026-12-04T12:00:00Z' }, { state: 'offline', from: 'bad', to: 'bad' }], '2026-12-03T12:00:00Z', 0);
    expect(days).toHaveLength(42);
    expect(days.at(-1).activeSeconds).toBe(3600);
    expect(analyticsCalendar([], 'bad')).toEqual([]);
  });
});
