import { expect, it, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { readFileSync } from 'node:fs';
vi.mock('../src/services/supabase', () => ({ supabase: {} }));
import { LabsCapacity, LabsConnectionCard, LabsConnectForm, LabsAccountPanel } from '../src/components/GalaxyLabs';

const ready = { capacity: 2, occupied: 0, available: 2, workerOnline: true, connection: null };
const form = (state, extra = {}) => renderToStaticMarkup(<LabsConnectForm state={state} loading={false} stale={false} busy={false} {...extra} />);
const panel = (state, extra = {}) => renderToStaticMarkup(<LabsAccountPanel state={state} loading={false} stale={false} busy={false} {...extra} />);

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
  expect(removed).toContain('Conecta tu cuenta demo');
  expect(removed).toContain('name="password"');
});

it('shows a separate full laboratory view without credential fields after removal if capacity was taken', () => {
  const html = panel({ ...ready, occupied: 2, available: 0 });
  expect(html).toContain('Laboratorio completo');
  expect(html).toContain('Los dos cupos están ocupados');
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

it('shows fixed demo settings and explicit consent without accepting live server overrides', () => {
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
  const html = renderToStaticMarkup(<LabsCapacity state={{ ...ready, occupied: 1, available: 1 }} />);
  expect(html).toContain('1 de 2');
  expect(html).toContain('Cupo ocupado');
  expect(html).toContain('Cupo disponible');
});

it('keeps the laboratory immediately after Black Galaxy Trade in both navigation variants', () => {
  const app = readFileSync(new URL('../src/App.jsx', import.meta.url), 'utf8');
  expect(app).toMatch(/\['black-trade', 'Black Galaxy Trade', TrendingUp\],\s*\['galaxy-labs', 'Galaxy Labs', FlaskConical\]/);
  expect(app).toContain("'galaxy-labs': 'Galaxy Labs'");
  expect(app).toMatch(/memberNavigation[^\n]*'galaxy-labs'/);
});
