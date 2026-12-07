import vm from 'node:vm';
import { readFileSync } from 'node:fs';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const source = readFileSync(new URL('../public/pwa-launch.js', import.meta.url), 'utf8');
class Element extends EventTarget {
  constructor() {
    super(); this.isConnected = true; this.error = null; this.attributes = new Map();
    const classes = new Set(); this.classList = { add: value => classes.add(value), remove: value => classes.delete(value), contains: value => classes.has(value) };
    this.pause = vi.fn(); this.load = vi.fn(); this.focus = vi.fn();
  }
  setAttribute(name, value) { this.attributes.set(name, value); }
  getAttribute(name) { return this.attributes.get(name); }
  removeAttribute(name) { this.attributes.delete(name); }
}
function harness({ standalone = true, ready = false, rejected = 0, wide = false, decoding = null } = {}) {
  let current, dialog = false;
  const attempts = [];
  const createOverlay = () => {
    const overlay = new Element(); overlay.elements = { video: new Element(), '.pwa-motion': new Element(), '.pwa-status': new Element() };
    let called = 0; const video = overlay.elements.video;
    video.play = vi.fn(async () => { attempts.push({ muted: video.muted, src: video.src }); if (called++ < rejected) throw new Error('NotAllowedError'); });
    overlay.querySelector = selector => overlay.elements[selector];
    overlay.cloneNode = () => { const clone = createOverlay(); clone.isConnected = false; return clone; };
    overlay.remove = () => { overlay.isConnected = false; if (current === overlay) current = null; };
    return overlay;
  };
  current = createOverlay();
  const window = new EventTarget(); window.innerWidth = wide ? 7680 : 390; window.devicePixelRatio = 1;
  window.matchMedia = query => ({ matches: query.includes('standalone') && standalone }); window.__GALAXY_APP_READY__ = ready;
  const document = new EventTarget(); document.currentScript = { src: 'https://galaxy.test/dist/pwa-launch.js?build=release-8k' };
  document.activeElement = new Element(); document.visibilityState = 'visible'; document.documentElement = new Element();
  document.body = { appendChild: overlay => { current = overlay; current.isConnected = true; } };
  document.getElementById = () => current; document.querySelector = () => dialog ? {} : null;
  const navigator = { standalone, ...(decoding ? { mediaCapabilities: { decodingInfo: decoding } } : {}) };
  vm.runInNewContext(source, { window, document, navigator, URL, Date, setTimeout, clearTimeout });
  return { window, document, attempts, overlay: () => current, video: () => current?.elements.video, motion: () => current?.elements['.pwa-motion'], mode: () => current?.getAttribute('data-mode'), ready: () => window.dispatchEvent(new Event('galaxy:app-ready')), setDialog: value => { dialog = value; } };
}
const flush = () => vi.advanceTimersByTimeAsync(0);
beforeEach(() => vi.useFakeTimers()); afterEach(() => vi.useRealTimers());

it('plays the complete presentation with embedded audio even when the backend is already ready', async () => {
  const h = harness({ ready: true }); await flush();
  expect(h.attempts).toEqual([{ muted: false, src: 'https://galaxy.test/dist/galaxy-launch.mp4?build=release-8k' }]);
  h.video().dispatchEvent(new Event('playing')); await vi.advanceTimersByTimeAsync(7500);
  expect(h.overlay()).not.toBeNull(); expect(h.mode()).toBe('video');
  h.video().dispatchEvent(new Event('ended')); await vi.advanceTimersByTimeAsync(400); expect(h.overlay()).toBeNull();
});
it('releases a played presentation when the browser never emits ended',async()=>{
 const h=harness({ready:true});await flush();h.video().dispatchEvent(new Event('playing'));
 await vi.advanceTimersByTimeAsync(9300);expect(h.overlay()).toBeNull();
});
it('never traps navigation when both the media and readiness signals fail',async()=>{
 const h=harness();await flush();h.video().dispatchEvent(new Event('playing'));
 await vi.advanceTimersByTimeAsync(21000);expect(h.overlay()).toBeNull();
 expect(h.document.documentElement.classList.contains('pwa-launching')).toBe(false);
});
it('waits for backend readiness after the complete video and does not synthesize a separate chime', async () => {
  const h = harness(); await flush(); h.video().dispatchEvent(new Event('playing')); h.video().dispatchEvent(new Event('ended'));
  await vi.advanceTimersByTimeAsync(17000); expect(h.overlay()).not.toBeNull();
  expect(h.overlay().elements['.pwa-status'].textContent).toContain('Conectando');
  h.ready(); await vi.advanceTimersByTimeAsync(400); expect(h.overlay()).toBeNull();
  expect(source).not.toContain('AudioContext');
});
it('automatically retries muted when sound is prohibited, with no user action', async () => {
  const h = harness({ ready: true, rejected: 1 }); await flush();
  expect(h.attempts.map(attempt => attempt.muted)).toEqual([false, true]);
  h.video().dispatchEvent(new Event('playing')); expect(h.mode()).toBe('video');
  h.video().dispatchEvent(new Event('ended')); await vi.advanceTimersByTimeAsync(400); expect(h.overlay()).toBeNull();
});
it('automatically presents the scalable animation when every media play call is rejected', async () => {
  const h = harness({ ready: true, rejected: 2 }); await flush();
  expect(h.mode()).toBe('vector-loading'); expect(h.motion().src).toBe('https://galaxy.test/dist/galaxy-launch-motion.svg?build=release-8k');
  h.motion().dispatchEvent(new Event('load')); expect(h.mode()).toBe('vector');
  await vi.advanceTimersByTimeAsync(7500); expect(h.overlay()).not.toBeNull();
  await vi.advanceTimersByTimeAsync(500); expect(h.overlay()).toBeNull();
});
it('falls back to the built-in animated robot when external animation media is unavailable', async () => {
  const h = harness({ ready: true, rejected: 2 }); await flush(); h.motion().dispatchEvent(new Event('error'));
  expect(h.mode()).toBe('inline'); await vi.advanceTimersByTimeAsync(7500); expect(h.overlay()).not.toBeNull();
  await vi.advanceTimersByTimeAsync(500); expect(h.overlay()).toBeNull();
});
it('starts an automatic vector presentation after a stalled load and ignores late media playback', async () => {
  const h = harness({ ready: true }); await vi.advanceTimersByTimeAsync(4100);
  expect(h.mode()).toBe('vector-loading'); h.video().dispatchEvent(new Event('playing')); expect(h.mode()).toBe('vector-loading');
  await vi.advanceTimersByTimeAsync(2600); expect(h.mode()).toBe('inline');
  await vi.advanceTimersByTimeAsync(8000); expect(h.overlay()).toBeNull();
});
it('selects the real 8K master only for a large screen with smooth supported decoding', async () => {
  const decoding = vi.fn(async () => ({ supported: true, smooth: true }));
  const h = harness({ wide: true, decoding }); await flush();
  expect(decoding.mock.calls[0][0].video).toMatchObject({ width: 7680, height: 4320 });
  expect(h.video().src).toContain('galaxy-launch-8k.mp4');
  h.video().dispatchEvent(new Event('error')); await flush(); expect(h.video().src).toContain('/galaxy-launch.mp4?');
  h.video().dispatchEvent(new Event('error')); expect(h.mode()).toBe('vector-loading');
});
it('keeps a compatible rendition when a device cannot smoothly decode 8K', async () => {
  const h = harness({ wide: true, decoding: async () => ({ supported: true, smooth: false }) }); await flush();
  expect(h.video().src).toContain('/galaxy-launch.mp4?');
});
it('replays after bfcache restoration but never interrupts an active meeting', async () => {
  const h = harness({ ready: true }); await flush(); h.video().dispatchEvent(new Event('playing')); h.video().dispatchEvent(new Event('ended')); await vi.advanceTimersByTimeAsync(400);
  const restore = () => { const event = new Event('pageshow'); Object.defineProperty(event, 'persisted', { value: true }); h.window.dispatchEvent(event); };
  h.window.__GALAXY_MEETING_ACTIVE__ = true; restore(); expect(h.overlay()).toBeNull();
  h.window.__GALAXY_MEETING_ACTIVE__ = false; restore(); await flush(); expect(h.overlay()).not.toBeNull();
});
it('does not display the installed-app presentation in a normal browser tab', () => {
  expect(harness({ standalone: false }).overlay()).toBeNull();
});
it('does not render playback, continue, sound or native media controls', async () => {
  const html = readFileSync(new URL('../app.html', import.meta.url), 'utf8');
  const intro = html.slice(html.indexOf('<div id="pwa-launch"'), html.indexOf('<script src="%BASE_URL%pwa-launch.js'));
  expect(intro).not.toMatch(/<button|\bcontrols\b|pwa-replay|pwa-skip|pwa-sound/);
  const h = harness(); await flush(); expect(h.video().controls).toBe(false); expect(h.video().disablePictureInPicture).toBe(true);
});
