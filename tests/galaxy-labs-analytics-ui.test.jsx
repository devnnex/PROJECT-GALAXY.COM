import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import GalaxyLabsAnalytics from '../src/components/GalaxyLabsAnalytics';

const user = { email: 'Elkin56TY@GMAIL.COM' };
const financial = { netProfit: 90, grossProfit: 120, grossLoss: 20, commission: -8, swap: -1, fees: -1, closedTrades: 3, winningTrades: 2, losingTrades: 1, breakevenTrades: 0 };
const metrics = { ...financial, schemaVersion: 1, asOf: Date.parse('2026-12-03T11:59:40Z') / 1000, since: Date.parse('2026-12-01T00:00:00Z') / 1000,
  currency: 'USD', currencyDigits: 2, dayBasis: 'broker', serverUtcOffsetSeconds: 7200, balance: 2000, equity: 1995, floatingBot: -5, excludedMixedPositions: 0 };
const account = { connectionId: 'a', login: '1234567', accountType: 'demo', name: 'Fixture Member', username: 'fixture', email: 'fixture@example.invalid', createdAt: '2026-12-01T00:00:00Z',
  disconnectedAt: null, status: 'active', metrics, daily: [{ date: '2026-12-02', ...financial }], activity: [{ state: 'active', from: '2026-12-02T00:00:00Z', to: '2026-12-02T02:00:00Z' }],
  activeSeconds: 7200, pausedSeconds: 0, unobservedSeconds: 300, events: [{ at: '2026-12-02T00:00:00Z', kind: 'verified', state: 'active' }], activityTruncated: false, eventsTruncated: false };
const data = { canAdmin: true, serverNow: '2026-12-03T12:00:00Z', periodDays: 30, accounts: [account] };
const view = (props = {}) => renderToStaticMarkup(<GalaxyLabsAnalytics user={user} data={data} {...props} />);

describe('private Galaxy Labs Analytics', () => {
  it('shows the fresh balance opposite the name and identifies account-wide manual results', () => {
    const html = view({ data: { ...data, accounts: [{ ...account, metrics: { ...metrics, schemaVersion: 2 } }] } });
    expect(html).toContain('gla-account-balance is-current');
    expect(html).toContain('Saldo actual');
    expect(html).toContain('2.000,00 USD');
    expect(html).toContain('Cuenta completa · bot y operaciones manuales');
    expect(html).toContain('Resultado flotante de la cuenta');
    expect(html).not.toContain('cálculo anterior, solo del bot');
    const stale = view({ error: 'offline' });
    expect(stale).toContain('Último saldo');
    expect(stale).not.toContain('gla-account-balance is-current');
    const cached=view({data:{...data,receivedAt:Date.now()-120_000}});
    expect(cached).toContain('Último saldo');
    expect(cached).not.toContain('gla-account-balance is-current');
    const waiting = view({ data: { ...data, accounts: [{ ...account, metrics: null, daily: [] }] } });
    expect(waiting).not.toContain('2.000,00 USD');
    expect(waiting).not.toContain('gla-account-balance is-current');
  });

  it('shows a member their personal analysis only when the server and every row match their identity', () => {
    const member = { id: 'member-a', email: 'member@example.invalid' };
    const own = { ...data, canAdmin: false, canViewOwn: true, userId: member.id, accounts: [{ ...account, userId: member.id }] };
    const render = (response = own) => view({ user: member, scope: 'member', data: response });
    expect(render()).toContain('Tu bot, <span>en perspectiva.');
    expect(render()).toContain('90,00 USD');
    expect(render()).not.toContain('Analytics privado · Elkin');
    expect(render({ ...own, userId: 'other-user' })).toBe('');
    expect(render({ ...own, accounts: [{ ...account, userId: 'other-user' }] })).toBe('');
    expect(render({ ...own, canViewOwn: false })).toBe('');
  });
  it('requires both the exact owner email and server authorization', () => {
    expect(view({ user: { email: 'another@example.invalid' } })).toBe('');
    expect(view({ user: { email: 'elkin56ty@gmail.com.evil' } })).toBe('');
    expect(view({ data: { ...data, canAdmin: false } })).toBe('');
    expect(view()).toContain('fixture@example.invalid');
  });

  it('shows attributable net metrics, professional labels and separate account context', () => {
    const html = view();
    expect(html).toContain('90,00 USD');
    expect(html).toContain('Ganancia neta realizada');
    expect(html).toContain('Factor de beneficio bruto');
    expect(html).toContain('6.00×');
    expect(html).toContain('66.7%');
    expect(html).toContain('Caída máxima diaria realizada');
    expect(html).toContain('no es drawdown intradía de equity');
    expect(html).toContain('Balance de la cuenta completa');
    expect(html).toContain('Equity de la cuenta completa');
    expect(html).toContain('Resultado flotante del bot');
    expect(html).toContain('días del bróker');
    expect(html).toContain('Calendario UTC');
    expect(html).not.toContain('NaN');
    expect(html).not.toContain('Infinity');
  });

  it('shows loading, unavailable and empty states without invented balances', () => {
    expect(view({ data: null, loading: true })).toContain('Consultando Analytics privado');
    expect(view({ data: null, error: 'failed' })).toContain('No pudimos verificar Analytics');
    expect(view({ data: { ...data, accounts: [] } })).toContain('Cada conexión contará su historia');
    const waiting = view({ data: { ...data, accounts: [{ ...account, metrics: null, daily: [] }] } });
    expect(waiting).toContain('Primera lectura de MT5 pendiente');
    expect(waiting).not.toContain('0,00 USD');
    expect(waiting).not.toContain('gla-main-kpi');
  });

  it('distinguishes a stale historical connection, ambiguities and partial calendars', () => {
    const html = view({ data: { ...data, accounts: [{ ...account, disconnectedAt: '2026-12-03T11:00:00Z', metrics: { ...metrics, excludedMixedPositions: 2 }, activityTruncated: true, eventsTruncated: true }] } });
    expect(html).toContain('Conexión finalizada');
    expect(html).toContain('Última lectura');
    const options = html.match(/<option[^>]*>(.*?)<\/option>/g);
    expect(options).toHaveLength(1);
    expect(options[0]).toContain('>Fixture Member</option>');
    expect(options[0]).not.toMatch(/Demo|1234567|Alta|Finalizada|fixture@example/);
    expect(html).toContain('2 posiciones con actividad mezclada');
    expect(html).toContain('Calendario parcial');
    expect(html).toContain('200 eventos más recientes');
    expect(html).not.toContain('Lectura reciente');
  });

  it('keeps a failed refresh explicit while retaining the dated previous data', () => {
    const html = view({ error: 'failed' });
    expect(html).toContain('No pudimos actualizar la información');
    expect(html).toContain('Lectura anterior');
    expect(html).toContain('90,00 USD');
  });

  it('selects a connected account before archived history and groups both explicitly',()=>{
    const archived={...account,connectionId:'archived',name:'Archived Member',disconnectedAt:'2026-12-02T00:00:00Z',metrics:null,daily:[]};
    const html=view({data:{...data,accounts:[archived,account]}});
    expect(html).toContain('2.000,00 USD');
    expect(html).toContain('Cuentas conectadas');
    expect(html).toContain('Conexiones anteriores');
    expect(html).not.toContain('Primera lectura de MT5 pendiente');
  });

  it('ends the empty state for an archived connection instead of waiting forever for MT5',()=>{
    const html=view({data:{...data,accounts:[{...account,disconnectedAt:'2026-12-02T00:00:00Z',metrics:null,daily:[]}]}});
    expect(html).toContain('Conexión finalizada sin estadísticas');
    expect(html).not.toContain('Primera lectura de MT5 pendiente');
    expect(html).not.toContain('0,00 USD');
  });
});
