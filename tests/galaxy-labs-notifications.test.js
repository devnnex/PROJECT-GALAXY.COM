import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { expect, it, vi } from 'vitest';

const notice = { id: 'labs-ready', type: 'GALAXY_LABS_CONNECTED', userId: 'elkin-profile', title: 'Galaxy Labs · Cuenta conectada', body: 'Cuenta demo verificada · 1 cupo disponible' };
function setup(windows = []) {
  const listeners = {}, openWindow = vi.fn(), showNotification = vi.fn(async () => {});
  const scope = 'https://example.com/PROJECT-GALAXY.COM/dist/';
  const self = { registration: { scope, showNotification }, location: { origin: 'https://example.com' },
    addEventListener: (type, handler) => { listeners[type] = handler; }, clients: { matchAll: async () => windows, openWindow } };
  runInNewContext(readFileSync(new URL('../public/sw.js', import.meta.url), 'utf8'), { self, URL, Date, Request });
  return { listeners, openWindow, showNotification };
}

it('opens a Labs push in Galaxy Labs and binds the intended recipient on a cold start', async () => {
  const { listeners, openWindow } = setup();
  let pending;
  listeners.notificationclick({ notification: { data: notice, close: vi.fn() }, waitUntil: (value) => { pending = value; } });
  await pending;
  const url = new URL(openWindow.mock.calls[0][0]);
  expect(url.searchParams.get('section')).toBe('galaxy-labs');
  expect(url.searchParams.get('recipient')).toBe('elkin-profile');
});

it('forwards a warm Labs click to the existing app without opening another window', async () => {
  const focus = vi.fn(async () => {}), postMessage = vi.fn();
  const { listeners, openWindow } = setup([{ url: 'https://example.com/PROJECT-GALAXY.COM/dist/index.html', focus, postMessage }]);
  let pending;
  listeners.notificationclick({ notification: { data: notice, close: vi.fn() }, waitUntil: (value) => { pending = value; } });
  await pending;
  expect(focus).toHaveBeenCalledOnce();
  expect(openWindow).not.toHaveBeenCalled();
  expect(postMessage).toHaveBeenCalledWith(expect.objectContaining({ type: 'GALAXY_NOTIFICATION_OPEN', notice: expect.objectContaining({ type: 'GALAXY_LABS_CONNECTED', userId: 'elkin-profile' }) }));
});

it('shows the Galaxy connection notice with an explicit Labs action', async () => {
  const { listeners, showNotification } = setup();
  let pending;
  listeners.push({ data: { json: () => notice }, waitUntil: (value) => { pending = value; } });
  await pending;
  expect(showNotification).toHaveBeenCalledWith(notice.title, expect.objectContaining({ body: notice.body, tag: 'galaxy-labs-ready',
    actions: [{ action: 'open', title: 'Ver Galaxy Labs' }, { action: 'dismiss', title: 'Cerrar' }] }));
});
