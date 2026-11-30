import { expect, it, vi } from 'vitest';
import { assistantActions, loadAssistantContext, navigationRequested } from '../supabase/functions/galaxy-assistant/context.js';
import { assistantSections } from '../supabase/functions/galaxy-assistant/knowledge.js';
const now = new Date('2026-11-30T02:30:00Z'); // Still November 29 in Bogotá.
const input = { messages: [{ role: 'user', content: 'llévame a ver la reunión de mañana' }], timeZone: 'America/Bogota' };
const event = { id: 'real-event', title: 'Sesión London', startsAt: '2026-11-30T12:00:00Z', endsAt: '2026-11-30T14:00:00Z', kind: 'MEETING', roomCode: 'PRIVATE-CODE', description: 'Do not send this to the model' };
const sections = assistantSections({ role: 'MEMBER' });

it('uses the authenticated calendar RPC and resolves tomorrow in the user timezone', async () => {
  const rpc = vi.fn(async () => ({ data: { events: [event] } }));
  const context = await loadAssistantContext({ input, rpc, now });
  expect(context).toMatchObject({ today: '2026-11-29', tomorrow: '2026-11-30', calendarState: 'ready', events: [{ id: 'real-event', date: '2026-11-30', localTime: '07:00' }] });
  expect(rpc.mock.calls[0][0]).toBe('get_calendar_events');
  expect(JSON.stringify(context)).not.toMatch(/PRIVATE-CODE|Do not send/);
});

it('does not look up the calendar for unrelated trading questions', async () => {
  const rpc = vi.fn(); const context = await loadAssistantContext({ input: { messages: [{ role: 'user', content: '¿Qué es un stop loss?' }] }, rpc, now });
  expect(rpc).not.toHaveBeenCalled(); expect(context.calendarState).toBe('not_requested');
});

it('distinguishes an empty agenda from a failed lookup and bounds its context', async () => {
  expect((await loadAssistantContext({ input, now, rpc: async () => ({ data: { events: [] } }) })).calendarState).toBe('ready');
  expect((await loadAssistantContext({ input, now, rpc: async () => ({ error: { message: 'denied' } }) })).calendarState).toBe('unavailable');
  const context = await loadAssistantContext({ input, now, rpc: async () => ({ data: { events: Array.from({ length: 80 }, (_, i) => ({ ...event, id: String(i) })) } }) });
  expect(context.events).toHaveLength(32); expect(context.truncated).toBe(true);
});

it('only opens verified meetings and authorized sections, and requires clear navigation intent', async () => {
  const context = await loadAssistantContext({ input, now, rpc: async () => ({ data: { events: [event] } }) });
  const parsed = { destinations: ['calendar'], eventIds: ['real-event', 'invented-event'], autoNavigate: true };
  const result = assistantActions(parsed, sections, context, input.messages[0].content);
  expect(result.autoAction).toMatchObject({ type: 'calendar_event', eventId: 'real-event', section: 'calendar', date: '2026-11-30' });
  expect(result.actions).toHaveLength(1);
  expect(assistantActions(parsed, sections, context, '¿A qué hora es la reunión?').autoAction).toBeNull();
  expect(assistantActions(parsed, sections.filter(({ id }) => id !== 'calendar'), context, 'llévame').actions).toEqual([]);
  expect(navigationRequested('no me lleves, solo explícame el calendario')).toBe(false);
});

it('asks the user to choose when there are multiple matching events', async () => {
  const context = await loadAssistantContext({ input, now, rpc: async () => ({ data: { events: [event, { ...event, id: 'second', title: 'New York' }] } }) });
  const result = assistantActions({ destinations: ['calendar'], eventIds: ['real-event', 'second'], autoNavigate: true }, sections, context, 'llévame a la reunión');
  expect(result.actions).toHaveLength(2); expect(result.autoAction).toBeNull();
  const history = [...input.messages, { role: 'assistant', content: '¿London o New York?' }, { role: 'user', content: 'la de London' }];
  expect(assistantActions({ destinations: ['calendar'], eventIds: ['real-event'], autoNavigate: true }, sections, context, 'la de London', history).autoAction?.eventId).toBe('real-event');
});
