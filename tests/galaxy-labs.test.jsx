import { expect, it, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { readFileSync } from 'node:fs';
vi.mock('../src/services/supabase', () => ({ supabase: {} }));
import { LabsCapacity, LabsConnectionCard, LabsConnectForm, LabsAccountPanel, LabsAdminPanel, LabsCountdown } from '../src/components/GalaxyLabs';

const ready = { capacity: 2, occupied: 0, available: 2, workerOnline: true, connection: null };
const form = (state, extra = {}) => renderToStaticMarkup(<LabsConnectForm state={state} loading={false} stale={false} busy={false} {...extra} />);
const panel = (state, extra = {}) => renderToStaticMarkup(<LabsAccountPanel state={state} loading={false} stale={false} busy={false} {...extra} />);

it('renders the server seven-slot capacity with five free places and anonymous occupancy cards', () => {
  const html = renderToStaticMarkup(<LabsCapacity state={{ ...ready, capacity: 7, occupied: 2, available: 5, slots: Array.from({ length: 7 }, (_, index) => ({ slot: index + 1, status: index < 2 ? 'pending' : 'available' })) }} />);
  expect(html).toContain('2 de 7');
  expect(html).toContain('5 cupos disponibles');
  expect(html.match(/class="gl-slot gl-server-slot occupied /g)).toHaveLength(2);
  expect(html.match(/class="gl-slot gl-server-slot available /g)).toHaveLength(5);
  expect(html).toContain('gl-slots-expanded');
  expect(html).not.toContain('Solo dos');
  expect(html).not.toContain('de 2');
});

it('shows neutral availability while loading and never renders invalid server capacity', () => {
  for (const props of [{ state: null, loading: true }, { state: { ...ready, capacity: 13, available: 13 } }, { state: { ...ready, capacity: 7, available: 6 } }, { state: { ...ready, capacity: 7, available: 7 }, stale: true }]) {
    const html = renderToStaticMarkup(<LabsCapacity {...props} />);
    expect(html).toContain('Verificando cupos');
    expect(html).not.toContain('class="gl-slot ');
    expect(html).not.toContain('de 2');
    expect(html).not.toContain('de 7');
  }
});

it('shows a full seven-account laboratory without a credential form', () => {
  const html = panel({ ...ready, capacity: 7, occupied: 7, available: 0 });
  expect(html).toContain('Laboratorio completo');
  expect(html).toContain('Todos los cupos están ocupados');
  expect(html).not.toContain('name="password"');
});

it('keeps resource-constrained provisioning pending without displaying the connected indicator', () => {
  const html = panel({ ...ready, capacity: 7, occupied: 3, available: 4, connection: { id: 'own', login: '12345', status: 'provisioning', desiredState: 'active', messageCode: 'RESOURCE_BUSY' } });
  expect(html).toContain('Esperando recursos del servidor');
  expect(html).toContain('Tu cupo sigue reservado');
  expect(html).not.toContain('Conectado: bot operativo');
});

it('shows the neon connected indicator only for a fresh verified active account', () => {
  const state = { ...ready, connection: { id: 'own', login: '12345', status: 'active', desiredState: 'active', lastHeartbeatAt: new Date().toISOString() } };
  expect(panel(state)).toContain('Conectado: bot operativo');
  expect(panel(state, { stale: true })).not.toContain('Conectado: bot operativo');
  expect(panel({ ...state, connection: { ...state.connection, status: 'provisioning' } })).not.toContain('Conectado: bot operativo');
  expect(panel({ ...state, workerOnline: false })).not.toContain('Conectado: bot operativo');
});

it('replaces enrollment with the connected account controls even when all slots are occupied', () => {
  const html = panel({ ...ready, occupied: 2, available: 0, connection: { id: 'owned', login: '12345', status: 'active', desiredState: 'active', lastHeartbeatAt: new Date().toISOString() } });
  expect(html).toContain('Desconectar cuenta 12345');
  expect(html).toContain('Bot operativo');
  expect(html).not.toContain('name="password"');
  expect(html).not.toContain('Laboratorio completo');
});

it('returns enrollment only after confirmed removal when a slot is available', () => {
  const draining = panel({ ...ready, occupied: 1, available: 1, connection: { id: 'owned', login: '12345', status: 'disconnecting', desiredState: 'disconnected' } });
  expect(draining).toContain('Desconexión en proceso');
  expect(draining).not.toContain('name="password"');
  const removed = panel({ ...ready, occupied: 1, available: 1, connection: null });
  expect(removed).toContain('Conecta tu cuenta MT5');
  expect(removed).toContain('name="password"');
});

it('shows a separate full laboratory view without credential fields after removal if capacity was taken', () => {
  const html = panel({ ...ready, occupied: 2, available: 0 });
  expect(html).toContain('Laboratorio completo');
  expect(html).toContain('Todos los cupos están ocupados');
  expect(html).toContain('Comprobar disponibilidad');
  expect(html).not.toContain('<form');
  expect(html).not.toContain('name="password"');
  expect(html).not.toContain('Desconectar cuenta');
});

it('does not assert the laboratory is full with unverified capacity', () => {
  expect(panel({ ...ready, occupied: 2, available: 0 }, { stale: true })).not.toContain('Laboratorio completo');
  expect(panel(null, { loading: true })).not.toContain('Laboratorio completo');
});

it('keeps connection enrollment disabled until capacity and the worker are verified', () => {
  for (const state of [null, { ...ready, workerOnline: false }, { ...ready, available: 0, occupied: 2 }]) {
    const html = form(state);
    expect(html).toMatch(/<button[^>]*type="submit"[^>]*disabled/);
  }
  expect(form(ready, { stale: true })).toMatch(/<button[^>]*type="submit"[^>]*disabled/);
});

it('shows an explicit demo or real selector with fixed strategy settings', () => {
  const html = form(ready);
  expect(html).toContain('Deriv-Demo'); expect(html).toContain('XAUUSD'); expect(html).toContain('M5');
  expect(html).toContain('type="password"'); expect(html).toMatch(/autocomplete="off"/i);
  expect(html).toContain('Autorizo'); expect(html).toContain('cuenta demo');
  expect(html).not.toMatch(/name="(?:server|symbol|timeframe)"/);
});

it('reports pending provisioning without claiming the bot is operational', () => {
  const html = renderToStaticMarkup(<LabsConnectionCard state={{ ...ready, connection: { id: 'id', login: '12345', status: 'provisioning', desiredState: 'active' } }} busy={false} stale={false} />);
  expect(html).toContain('Preparando tu laboratorio');
  expect(html).not.toContain('Bot operativo');
  expect(html).toContain('cuenta');
});

it('renders verified operations and preserves protective-management pause wording', () => {
  const html = renderToStaticMarkup(<LabsConnectionCard state={{ ...ready, connection: { id: 'id', login: '12345', status: 'active', desiredState: 'active', lastHeartbeatAt: new Date().toISOString() } }} busy={false} stale={false} />);
  expect(html).toContain('Bot operativo');
  expect(html).toContain('Pausar entradas');
  expect(html).toContain('stop');
});

it('does not promise entries have stopped before an asynchronous disconnect is acknowledged', () => {
  const html = renderToStaticMarkup(<LabsConnectionCard state={{ ...ready, connection: { id: 'id', login: '12345', status: 'active', desiredState: 'disconnected', lastHeartbeatAt: new Date().toISOString() } }} busy={false} stale={false} />);
  expect(html).toContain('Estamos solicitando detener nuevas entradas');
  expect(html).not.toContain('No se abrirán nuevas entradas.');
});

it('does not reveal another member identity through the two capacity slots', () => {
  const html = renderToStaticMarkup(<LabsCapacity state={{ ...ready, occupied: 1, available: 1, slots: [{ slot: 1, status: 'pending' }, { slot: 2, status: 'available' }] }} />);
  expect(html).toContain('1 de 2');
  expect(html).toContain('Cupo 01: Reservado');
  expect(html).toContain('Cupo 02: Disponible');
});

it('keeps the laboratory immediately after Black Galaxy Trade in both navigation variants', () => {
  const app = readFileSync(new URL('../src/App.jsx', import.meta.url), 'utf8');
  expect(app).toMatch(/\['black-trade', 'Black Galaxy Trade', TrendingUp\],\s*\['galaxy-labs', 'Galaxy Labs', FlaskConical\]/);
  expect(app).toContain("'galaxy-labs': 'Galaxy Labs'");
  expect(app).toMatch(/memberNavigation[^\n]*'galaxy-labs'/);
});

const admin = { capacity: 2, occupied: 2, available: 0, canAdmin: true, workerOnline: true, serverNow: '2026-12-03T12:00:00Z', adminConnections: [{ id: 'demo-one', username: 'Member One', email: 'member-one@example.com', login: '11111', accountType: 'demo', status: 'active', desiredState: 'active', lastHeartbeatAt: '2026-12-03T12:00:00Z', expiresAt: '2026-12-03T12:01:00Z' }, { id: 'real-two', username: 'Member Two', email: 'member-two@example.com', login: '22222', accountType: 'real', status: 'provisioning', desiredState: 'paused', expiresAt: '2026-12-03T11:59:00Z' }] };
const adminView = (user, state, extra = {}) => renderToStaticMarkup(<LabsAdminPanel user={user} state={state} adminState={admin} now={Date.parse(admin.serverNow)} stale={false} busy={false} {...extra} />);

it('hides connected member identities from everyone without server-verified owner access', () => {
  expect(adminView({ email: 'member@example.com' }, { canAdmin: true })).toBe('');
  expect(adminView({ email: 'activeelkin56ty@gmail.com' }, { canAdmin: true })).toBe('');
  expect(adminView({ email: 'elkin56ty@gmail.com' }, { canAdmin: false })).toBe('');
  expect(adminView({ email: 'elkin56ty@gmail.com' }, {})).toBe('');
});

it('shows distinct member identities, modes, statuses and account-specific admin controls', () => {
  const html = adminView({ email: 'elkin56ty@gmail.com' }, { canAdmin: true });
  expect(html).toContain('Member One'); expect(html).toContain('member-one@example.com');
  expect(html).toContain('Member Two'); expect(html).toContain('member-two@example.com');
  expect(html).toContain('DEMO'); expect(html).toContain('REAL'); expect(html).toContain('DerivSVG-Server');
  expect(html).toContain('Desconectar 11111'); expect(html).toContain('Desconectar 22222');
  expect(html).toMatch(/id="gl-expiry-demo-one-[^"]+"/); expect(html).toMatch(/id="gl-expiry-real-two-[^"]+"/);
  expect(html).toContain('00:01:00'); expect(html).toContain('00:00:00');
  expect(html).toContain('pausa pendiente'); expect(html).not.toContain('Pausa confirmada');
  expect(html).toContain('max="43200"'); expect(html).toContain('Quitar límite');
});

it('shows the administrator seven accounts against the validated server capacity', () => {
  const adminConnections = Array.from({ length: 7 }, (_, index) => ({ ...admin.adminConnections[0], id: `member-${index}`, login: String(10001 + index), username: `Member ${index}` }));
  const html = adminView({ email: 'elkin56ty@gmail.com' }, { canAdmin: true }, { adminState: { ...admin, capacity: 7, occupied: 7, available: 0, adminConnections } });
  expect(html).toContain('7 / 7');
  expect(html.match(/class="gl-admin-account(?: [^"]*)?"/g)).toHaveLength(7);
  expect(html).not.toContain('/ 2');
});

it('fails closed when the administrator list is stale or unverified', () => {
  for (const extra of [{ stale: true }, { adminState: null }, { adminState: { ...admin, canAdmin: false } }]) {
    const html = adminView({ email: 'elkin56ty@gmail.com' }, { canAdmin: true }, extra);
    expect(html).toContain('No pudimos verificar');
    expect(html).not.toContain('member-one@example.com');
    expect(html).not.toContain('gl-admin-duration');
  }
});

it('renders an expired live account as pending and preserves protective management until acknowledgement', () => {
  const html = renderToStaticMarkup(<LabsConnectionCard state={{ ...ready, connection: admin.adminConnections[1] }} now={Date.parse(admin.serverNow)} busy={false} stale={false} />);
  expect(html).toContain('Tiempo terminado · pausa pendiente');
  expect(html).toContain('Cuenta real MT5'); expect(html).toContain('DerivSVG-Server');
  expect(html).toContain('00:00:00'); expect(html).toContain('stop');
  expect(html).not.toContain('Bot operativo'); expect(html).not.toContain('Reanudar entradas');
  expect(html).not.toContain('DEMO ACTIVA');
});

it('keeps demo selected by default without giving real-money consent on behalf of any user', () => {
  const html = form(ready);
  expect(html).toContain('name="accountType"');
  expect(html).toContain('value="demo" selected=""');
  expect(html).toContain('value="real"');
  expect(html).not.toContain('checked=""');
});

it('formats long countdowns and unlimited connections without treating them as expired', () => {
  const now = Date.parse(admin.serverNow);
  expect(renderToStaticMarkup(<LabsCountdown connection={{ expiresAt: new Date(now + 90061000).toISOString() }} now={now} />)).toContain('1d 01:01:01');
  expect(renderToStaticMarkup(<LabsCountdown connection={{ expiresAt: null }} now={now} />)).toContain('Sin límite de tiempo');
});
