import { afterEach, expect, it, vi } from 'vitest';

const backend = vi.hoisted(() => ({ invoke: vi.fn(), getSession: vi.fn() }));
vi.mock('../src/services/supabase', () => ({ supabase: { functions: { invoke: backend.invoke }, auth: { getSession: backend.getSession } } }));
const { galaxyLabs, labsConnectionState } = await import('../src/services/galaxy-labs');
const ready = () => ({ capacity: 2, occupied: 0, available: 2, workerOnline: true, connection: null });

afterEach(() => { vi.useRealTimers(); vi.resetAllMocks(); });

it('requires an authenticated session before sending credentials', async () => {
  backend.getSession.mockResolvedValue({ data: { session: null } });
  await expect(galaxyLabs.connect({ login: '12345', password: 'private-fixture', consent: true })).rejects.toThrow('Inicia sesión');
  expect(backend.invoke).not.toHaveBeenCalled();
});

it('sends only demo account enrollment fields and does not return submitted credentials', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'session-fixture' } } });
  backend.invoke.mockResolvedValue({ data: ready() });
  expect(await galaxyLabs.connect({ login: ' 12345 ', password: 'private-fixture', consent: true, server: 'live', extra: 'ignored' })).toEqual(ready());
  const [name, options] = backend.invoke.mock.calls[0];
  expect(name).toBe('galaxy-labs');
  expect(options.body).toEqual({ action: 'connect', login: '12345', password: 'private-fixture', consent: true });
  expect(options.headers.Authorization).toBe('Bearer session-fixture');
});

it('never exposes a server error that echoes private credentials', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'fixture' } } });
  backend.invoke.mockResolvedValue({ error: { context: { json: async () => ({ code: 'CAPACITY_FULL', error: 'password=private-fixture' }) } } });
  await expect(galaxyLabs.connect({ login: '12345', password: 'private-fixture', consent: true })).rejects.toThrow('dos cupos');
  backend.invoke.mockResolvedValue({ data: { error: 'password=private-fixture' } });
  await expect(galaxyLabs.status()).rejects.toThrow('No pudimos');
});

it('cancels a stalled request and clears its timeout', async () => {
  vi.useFakeTimers();
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'fixture' } } });
  backend.invoke.mockImplementation((_name, { signal }) => new Promise((resolve) => signal.addEventListener('abort', () => resolve({ error: new Error('aborted') }))));
  const result = expect(galaxyLabs.status()).rejects.toThrow('No pudimos');
  await vi.advanceTimersByTimeAsync(20_000);
  await result;
  expect(vi.getTimerCount()).toBe(0);
});

it('never presents a queued or stale connection as active', () => {
  const now = Date.now();
  const connection = { status: 'active', desiredState: 'active', lastHeartbeatAt: new Date(now).toISOString() };
  expect(labsConnectionState({ ...ready(), connection }, now).key).toBe('active');
  expect(labsConnectionState({ ...ready(), connection: { ...connection, status: 'provisioning' } }, now).key).toBe('provisioning');
  expect(labsConnectionState({ ...ready(), connection: { ...connection, lastHeartbeatAt: new Date(now - 180_000).toISOString() } }, now).key).toBe('reconnecting');
  expect(labsConnectionState({ ...ready(), connection: { ...connection, lastHeartbeatAt: new Date(now - 31_000).toISOString() } }, now).key).toBe('reconnecting');
  expect(labsConnectionState({ ...ready(), workerOnline: false, connection }, now).key).toBe('reconnecting');
  expect(labsConnectionState({ ...ready(), connection: { ...connection, lastHeartbeatAt: new Date(now + 180_000).toISOString() } }, now).key).toBe('reconnecting');
});

it('maps the backend contract errors without rendering arbitrary returned messages', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'fixture' } } });
  for (const [code, wording] of [['AUTH_REQUIRED', 'Inicia sesión'], ['INVALID_PASSWORD', 'contraseña'],
    ['ACCOUNT_ALREADY_CONNECTED', 'vinculada'], ['CONNECTION_EXISTS', 'Ya tienes'], ['RATE_LIMITED', 'Espera']]) {
    backend.invoke.mockResolvedValue({ data: { error: code, code } });
    await expect(galaxyLabs.status()).rejects.toThrow(wording);
  }
});

it('rejects a login exceeding the backend account limit without transmitting its password', async () => {
  await expect(galaxyLabs.connect({ login: '1234567890123456789', password: 'private-fixture', consent: true })).rejects.toThrow('Revisa');
  expect(backend.invoke).not.toHaveBeenCalled();
});
