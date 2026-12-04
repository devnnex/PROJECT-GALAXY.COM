import { describe, expect, it, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
vi.mock('../src/services/supabase', () => ({ supabase: {} }));
import { LabsCapacity, LabsSlotDetails } from '../src/components/GalaxyLabs';

const now = Date.parse('2026-12-04T16:00:00Z');
const user = { id: 'owner', email: 'Elkin56TY@GMAIL.COM' };
const connection = (slot, updates = {}) => ({ id: `account-${slot}`, slot, name: slot === 3 ? 'Alice Galaxy' : 'Bob Galaxy', username: `member${slot}`, email: `member${slot}@example.invalid`,
  login: String(1234500 + slot), accountType: 'demo', server: 'Deriv-Demo', status: 'active', desiredState: 'active', expiresAt: null,
  lastHeartbeatAt: new Date(now).toISOString(), ...updates });
const state = { capacity: 7, occupied: 2, available: 5, workerOnline: true, canAdmin: true, serverNow: new Date(now).toISOString(), connection: null,
  slots: Array.from({ length: 7 }, (_, i) => ({ slot: i + 1, status: i === 2 ? 'active' : i === 5 ? 'error' : 'available' })) };
const adminState = { ...state, adminConnections: [connection(3), connection(6, { status: 'error', lastHeartbeatAt: null, messageCode: 'INITIALIZATION_FAILED' })] };
const capacity = (props = {}) => renderToStaticMarkup(<LabsCapacity user={user} state={state} adminState={adminState} now={now} {...props} />);
const details = (props = {}) => renderToStaticMarkup(<LabsSlotDetails user={user} state={state} adminState={adminState} connectionId="account-3" now={now} {...props} />);
const slotTag = (html, slot) => html.match(new RegExp(`<[^>]+data-slot="${slot}"[^>]*>`))?.[0] || '';

describe('truthful slot status and robot visual', () => {
  it('uses the real sparse slot numbers instead of marking the first occupied count', () => {
    const html = capacity();
    expect(slotTag(html, 1)).toContain('state-available');
    expect(slotTag(html, 2)).toContain('state-available');
    expect(slotTag(html, 3)).toContain('state-active');
    expect(slotTag(html, 6)).toContain('state-error');
    expect(slotTag(html, 3)).toContain('<button');
    expect(slotTag(html, 6)).toContain('<button');
    expect(html).toContain('5 cupos disponibles');
    expect(html.match(/gl-slot-bot is-powered/g)).toHaveLength(1);
    expect(html.match(/gl-slot-schedule/g)).toHaveLength(7);
    expect(html).toContain('lucide-bot');
    expect(html).toContain('lucide-cog');
  });

  it('does not display active glow for stale, offline, expired or unconfirmed work', () => {
    for (const props of [
      { state: { ...state, workerOnline: false } },
      { state: { ...state, serverNow: new Date(now - 31_000).toISOString() } },
      { adminState: { ...adminState, adminConnections: [connection(3, { lastHeartbeatAt: new Date(now - 31_000).toISOString() }), adminState.adminConnections[1]] } },
      { adminState: { ...adminState, adminConnections: [connection(3, { expiresAt: new Date(now - 1000).toISOString() }), adminState.adminConnections[1]] } },
      { state: { ...state, slots: state.slots.map((slot) => slot.slot === 3 ? { ...slot, status: 'provisioning' } : slot) } },
      { stale: true },
    ]) expect(capacity(props)).not.toContain('gl-slot-bot is-powered');
  });

  it('keeps legacy or inconsistent position metadata neutral without inventing a clickable identity', () => {
    for (const slots of [undefined, state.slots.slice(1), state.slots.map((slot) => ({ ...slot, slot: 1 })), state.slots.map((slot) => ({ ...slot, status: 'available' }))]) {
      const html = capacity({ state: { ...state, slots } });
      expect(html).not.toContain('<button');
      expect(html).not.toContain('gl-slot-bot is-powered');
      expect(html).toContain('Sin verificar');
    }
  });

  it('keeps member views anonymous and only allows current Elkin snapshots to open details', () => {
    for (const props of [{ user: { id: 'member', email: 'member@example.invalid' } }, { user: { email: 'elkin56ty@gmail.com.evil' } }, { adminStale: true }, { adminState: { ...adminState, canAdmin: false } }]) {
      const html = capacity(props);
      expect(html).not.toContain('<button');
      expect(html).not.toContain('member3@example.invalid');
      expect(html).not.toContain('Alice Galaxy');
    }
    expect(slotTag(capacity({ busy: true }), 3)).toContain('disabled');
    expect(slotTag(capacity({ now: now + 31_000 }), 3)).not.toContain('<button');
  });
});

describe('private occupied-slot details', () => {
  it('shows the selected current identity, account mode and scoped actions only', () => {
    const html = details();
    expect(html).toContain('role="dialog"');
    expect(html).toContain('aria-modal="true"');
    expect(html).toContain('CUPO 03');
    expect(html).toContain('Alice Galaxy');
    expect(html).toContain('member3@example.invalid');
    expect(html).toContain('1234503');
    expect(html).toContain('Deriv-Demo');
    expect(html).toContain('Asignar tiempo desde ahora');
    expect(html).toContain('Desconectar 1234503');
    expect(html).not.toContain('Bob Galaxy');
    expect(html).not.toContain('1234506');
    const privateRow = { ...adminState.adminConnections[0], password: 'secret-never-render', encryptedPassword: 'secret-never-render' };
    expect(details({ adminState: { ...adminState, adminConnections: [privateRow, adminState.adminConnections[1]] } })).not.toContain('secret-never-render');
  });

  it('does not retain private details after permission loss, replacement or removal', () => {
    for (const props of [
      { user: { email: 'member@example.invalid' } }, { state: { ...state, canAdmin: false } },
      { stale: true }, { adminState: { ...adminState, canAdmin: false } },
      { connectionId: 'removed-id' },
      { adminState: { ...adminState, adminConnections: [{ ...adminState.adminConnections[0], id: 'replacement' }, adminState.adminConnections[1]] } },
      { adminState: { ...adminState, adminConnections: [connection(3), connection(3, { id: 'ambiguous' })] } },
    ]) expect(details(props)).toBe('');
  });
});
