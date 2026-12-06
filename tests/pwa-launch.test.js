import vm from 'node:vm';
import { readFileSync } from 'node:fs';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const source = readFileSync(new URL('../public/pwa-launch.js', import.meta.url), 'utf8');
class Element extends EventTarget {
  constructor(kind = 'button') {
    super(); this.kind = kind; this.hidden = false; this.isConnected = true; this.error = null;
    const classes = new Set(); this.classList = { add: value => classes.add(value), remove: value => classes.delete(value), contains: value => classes.has(value) };
    this.play = vi.fn(async () => {}); this.pause = vi.fn(); this.load = vi.fn(); this.focus = vi.fn(); this.setAttribute = vi.fn();
  }
  click() { this.dispatchEvent(new Event('click')); }
}
function harness({ standalone = true, ready = false, reduced = false, blocked = false, brokenAudio = false } = {}) {
  let current, dialog = false;
  const createOverlay = () => {
    const overlay = new Element('overlay');
    overlay.elements = Object.fromEntries(['video', '.pwa-sound', '.pwa-replay', '.pwa-skip', '.pwa-status'].map(selector => [selector, new Element(selector)]));
    overlay.elements['.pwa-replay'].hidden = true; overlay.elements['.pwa-skip'].hidden = true;
    if (blocked) overlay.elements.video.play.mockRejectedValueOnce(new Error('NotAllowedError'));
    overlay.querySelector = selector => overlay.elements[selector];
    overlay.cloneNode = () => { const clone = createOverlay(); clone.isConnected = false; return clone; };
    overlay.remove = () => { overlay.isConnected = false; if (current === overlay) current = null; };
    return overlay;
  };
  current = createOverlay();
  const window = new EventTarget();
  window.matchMedia = query => ({ matches: query.includes('standalone') ? standalone : query.includes('reduced-motion') ? reduced : false });
  window.__GALAXY_APP_READY__ = ready;
  if (brokenAudio) window.AudioContext = class { constructor() { throw new Error('Audio unavailable'); } };
  const document = new EventTarget();
  document.currentScript = { src: 'https://galaxy.test/dist/pwa-launch.js' };
  document.activeElement = new Element(); document.visibilityState = 'visible';
  document.documentElement = new Element(); document.body = { appendChild: overlay => { current = overlay; current.isConnected = true; } };
  document.getElementById = () => current;
  document.querySelector = () => dialog ? {} : null;
  vm.runInNewContext(source, { window, document, navigator: { standalone }, URL, Date, setTimeout, clearTimeout });
  return { window, document, overlay: () => current, video: () => current?.elements.video, setDialog: value => { dialog = value; }, ready: () => window.dispatchEvent(new Event('galaxy:app-ready')) };
}
beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

it('plays the entire video even when the backend is already ready', async () => {
  const h = harness({ ready: true });
  expect(h.video().play).toHaveBeenCalledOnce();
  h.video().dispatchEvent(new Event('playing'));
  await vi.advanceTimersByTimeAsync(11000);
  expect(h.overlay()).not.toBeNull();
  h.video().dispatchEvent(new Event('ended'));
  await vi.advanceTimersByTimeAsync(400);
  expect(h.overlay()).toBeNull();
});
it('waits for both video completion and backend readiness, in either order', async () => {
  const h = harness();
  h.video().dispatchEvent(new Event('ended'));
  await vi.advanceTimersByTimeAsync(17000);
  expect(h.overlay()).not.toBeNull();
  expect(h.overlay().elements['.pwa-status'].textContent).toContain('Conectando');
  h.ready(); await vi.advanceTimersByTimeAsync(400);
  expect(h.overlay()).toBeNull();
  const fast = harness(); fast.ready(); await vi.advanceTimersByTimeAsync(11000);
  expect(fast.overlay()).not.toBeNull();
});
it('offers a retry instead of silently dismissing a blocked autoplay', async () => {
  const h = harness({ ready: true, blocked: true });
  await vi.advanceTimersByTimeAsync(1);
  expect(h.overlay()).not.toBeNull();
  expect(h.overlay().elements['.pwa-replay'].hidden).toBe(false);
  h.overlay().elements['.pwa-replay'].click();
  h.video().dispatchEvent(new Event('playing'));
  expect(h.video().play).toHaveBeenCalledTimes(2);
  expect(h.overlay().elements['.pwa-replay'].hidden).toBe(true);
  h.video().dispatchEvent(new Event('ended')); await vi.advanceTimersByTimeAsync(400);
  expect(h.overlay()).toBeNull();
});
it('does not use a media load timeout as automatic completion', async () => {
  const h = harness({ ready: true });
  await vi.advanceTimersByTimeAsync(21000);
  expect(h.overlay()).not.toBeNull(); expect(h.overlay().elements['.pwa-replay'].hidden).toBe(false);
  h.video().dispatchEvent(new Event('playing')); await vi.advanceTimersByTimeAsync(11000);
  expect(h.overlay()).not.toBeNull();
});
it('keeps media failure recoverable and lets the user explicitly continue', async () => {
  const h = harness({ ready: true });
  h.video().dispatchEvent(new Event('error'));
  expect(h.overlay().elements['.pwa-replay'].hidden).toBe(false);
  expect(h.overlay()).not.toBeNull();
  h.overlay().elements['.pwa-skip'].click(); await vi.advanceTimersByTimeAsync(400);
  expect(h.overlay()).toBeNull();
});
it('shows the presentation with a reduced-motion opt out and tolerates unavailable audio', async () => {
  const h = harness({ ready: true, reduced: true, brokenAudio: true });
  expect(h.video().play).toHaveBeenCalledOnce();
  expect(h.overlay().elements['.pwa-sound'].hidden).toBe(true);
  expect(h.overlay().elements['.pwa-skip'].hidden).toBe(false);
  await vi.advanceTimersByTimeAsync(10000); expect(h.overlay()).not.toBeNull();
});
it('replays when restored from bfcache, while preserving an active meeting', async () => {
  const h = harness({ ready: true });
  h.video().dispatchEvent(new Event('ended')); await vi.advanceTimersByTimeAsync(400);
  const restore = () => { const event = new Event('pageshow'); Object.defineProperty(event, 'persisted', { value: true }); h.window.dispatchEvent(event); };
  h.window.__GALAXY_MEETING_ACTIVE__ = true; restore(); expect(h.overlay()).toBeNull();
  h.window.__GALAXY_MEETING_ACTIVE__ = false; restore(); expect(h.overlay()).not.toBeNull();
  expect(h.video().play).toHaveBeenCalledOnce();
});
it('replays after a long return to the PWA but not during a short app switch or a dialog', async () => {
  const h = harness({ ready: true }); h.video().dispatchEvent(new Event('ended')); await vi.advanceTimersByTimeAsync(400);
  const visibility = state => { h.document.visibilityState = state; h.document.dispatchEvent(new Event('visibilitychange')); };
  visibility('hidden'); await vi.advanceTimersByTimeAsync(1000); visibility('visible'); expect(h.overlay()).toBeNull();
  visibility('hidden'); await vi.advanceTimersByTimeAsync(61000); h.setDialog(true); visibility('visible'); expect(h.overlay()).toBeNull();
  h.setDialog(false); visibility('hidden'); await vi.advanceTimersByTimeAsync(61000); visibility('visible'); expect(h.overlay()).not.toBeNull();
});
it('does not show the installed-app intro in a normal browser tab', () => {
  expect(harness({ standalone: false }).overlay()).toBeNull();
});
