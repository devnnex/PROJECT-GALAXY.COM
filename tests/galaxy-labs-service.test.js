import { afterEach, expect, it, vi } from 'vitest';

const backend = vi.hoisted(() => ({ invoke: vi.fn(), getSession: vi.fn() }));
vi.mock('../src/services/supabase', () => ({ supabase: { functions: { invoke: backend.invoke }, auth: { getSession: backend.getSession } } }));
const { galaxyLabs, labsConnectionState, labsRemainingSeconds, canManageLabs } = await import('../src/services/galaxy-labs');
const ready = () => ({ capacity: 2, occupied: 0, available: 2, workerOnline: true, connection: null, canAdmin: false, serverNow: new Date().toISOString() });

it('explains an already VPS-managed account without mislabeling its valid MT5 number',async()=>{
 backend.getSession.mockResolvedValue({data:{session:{access_token:'fixture'}}});
 backend.invoke.mockResolvedValue({error:{context:{json:async()=>({error:'OWNER_ACCOUNT_PROTECTED'})}}});
 await expect(galaxyLabs.connect({login:'5993960',password:'fixture-secret',consent:true,accountType:'demo'})).rejects.toThrow('ya está administrada en el VPS');
 expect(backend.invoke.mock.calls[0][1].body.login).toBe('5993960');
});

it('sends one global command with its revision and retains only verified progress fields',async()=>{
 backend.getSession.mockResolvedValue({ data:{session:{access_token:'member-session'}} });
 const control={paused:true,revision:1,updatedAt:new Date().toISOString(),total:2,confirmed:1,pending:1,excluded:0,secret:'never-retain'};
 backend.invoke.mockResolvedValue({data:{...ready(),canAdmin:true,adminConnections:[],globalControl:control}});
 const result=await galaxyLabs.adminGlobalPause(true,0);
 expect(backend.invoke.mock.calls.at(-1)[1].body).toEqual({action:'admin-global-pause',paused:true,revision:0});
 expect(result.globalControl).toEqual({...control,secret:undefined});
 expect(JSON.stringify(result)).not.toContain('never-retain');
 for(const update of [{confirmed:3},{paused:'true'},{revision:-1},{pending:0}]){
  backend.invoke.mockResolvedValue({data:{...ready(),canAdmin:true,adminConnections:[],globalControl:{...control,...update}}});
  await expect(galaxyLabs.adminStatus()).rejects.toThrow();
 }
});

it('explains a broker credential rejection to the member without mislabeling other failures', () => {
  const connection = { status: 'error', desiredState: 'active', messageCode: 'AUTH_FAILED' };
  const result = labsConnectionState({ ...ready(), connection });
  expect(result.label).toBe('Credenciales de MT5 incorrectas');
  expect(result.detail).toContain('bróker rechazó');
  expect(result.detail).toContain('contraseña de trading');
  for (const messageCode of ['INITIALIZATION_FAILED', 'CONNECTION_LOST', 'WORKER_ERROR']) {
    expect(labsConnectionState({ ...ready(), connection: { ...connection, messageCode } }).label).not.toBe(result.label);
  }
});

it('retains physical slot positions while stripping unrelated identities and rejecting inconsistent maps', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'member-session' } } });
  const data = { ...ready(), occupied: 1, available: 1, slots: [{ slot: 2, status: 'active', email: 'private@example.invalid' }, { slot: 1, status: 'available' }] };
  backend.invoke.mockResolvedValue({ data });
  expect((await galaxyLabs.status()).slots).toEqual([{ slot: 1, status: 'available' }, { slot: 2, status: 'active' }]);
  backend.invoke.mockResolvedValue({ data: { ...data, workerOnline: false } });
  expect((await galaxyLabs.status()).slots[1].status).toBe('reconnecting');
  for (const slots of [[{ slot: 1, status: 'available' }, { slot: 1, status: 'active' }], [{ slot: 1, status: 'available' }, { slot: 2, status: 'available' }]]) {
    backend.invoke.mockResolvedValue({ data: { ...data, slots } });
    await expect(galaxyLabs.status()).rejects.toThrow('No pudimos');
  }
});

it('submits a credential correction for one connection with explicit consent and no identity changes', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'member-session' } } });
  backend.invoke.mockResolvedValue({ data: ready() });
  await galaxyLabs.updateCredentials('connection-a', { password: 'fixture-secret', consent: true, realConsent: true, login: 'ignored' });
  expect(backend.invoke.mock.calls[0][1].body).toEqual({ action: 'update-credentials', connectionId: 'connection-a', password: 'fixture-secret', consent: true, realConsent: true });
  await expect(galaxyLabs.updateCredentials('connection-a', { password: 'fixture-secret', consent: false })).rejects.toThrow('Autoriza');
  await expect(galaxyLabs.updateCredentials('connection-a', { password: 'ñ'.repeat(129), consent: true })).rejects.toThrow('Revisa');
  expect(backend.invoke).toHaveBeenCalledTimes(1);
});

it('accepts server capacity up to seven while preserving two-slot responses during deployment', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'member-session' } } });
  for (const [capacity, occupied, available] of [[2, 1, 1], [7, 2, 5], [7, 7, 0]]) {
    backend.invoke.mockResolvedValue({ data: { ...ready(), capacity, occupied, available } });
    expect(await galaxyLabs.status()).toMatchObject({ capacity, occupied, available });
  }
});

it('fails closed on invalid capacity, inconsistent counts, and incomplete administrator lists', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'member-session' } } });
  for (const changes of [{ capacity: 0 }, { capacity: 13, available: 13 }, { capacity: '7', available: 7 }, { capacity: 7, occupied: 2, available: 4 }, { occupied: -1, available: 3 }, { available: 1.5, occupied: .5 }]) {
    backend.invoke.mockResolvedValue({ data: { ...ready(), ...changes } });
    await expect(galaxyLabs.status()).rejects.toThrow('No pudimos');
  }
  backend.invoke.mockResolvedValue({ data: { ...ready(), capacity: 7, occupied: 2, available: 5, canAdmin: true, adminConnections: [{ id: 'only-one' }] } });
  await expect(galaxyLabs.adminStatus()).rejects.toThrow('No pudimos');
});

it('preserves validated administrator capacity and projects only public account fields', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'admin-session' } } });
  backend.invoke.mockResolvedValue({ data: { ...ready(), canAdmin: true, capacity: 7, occupied: 2, available: 5,
    adminConnections: [{ id: 'first', password: 'never-return' }, { id: 'second', encryptedPassword: 'never-return' }] } });
  const result = await galaxyLabs.adminStatus();
  expect(result).toMatchObject({ capacity: 7, occupied: 2, available: 5, adminConnections: [{ id: 'first' }, { id: 'second' }] });
  expect(JSON.stringify(result)).not.toContain('never-return');
});

it('presents resource admission as pending without asserting a live bot or overriding disconnect', () => {
  const connection = { status: 'provisioning', desiredState: 'active', messageCode: 'RESOURCE_BUSY' };
  expect(labsConnectionState({ ...ready(), connection })).toMatchObject({ key: 'provisioning', label: 'Esperando recursos del servidor', tone: 'pending' });
  expect(labsConnectionState({ ...ready(), connection: { ...connection, desiredState: 'disconnected' } }).key).toBe('disconnecting');
});

it('binds personal analytics to the current authenticated session identity', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'member-session', user: { id: 'member-a' } } } });
  backend.invoke.mockResolvedValue({ data: { canAdmin: false, canViewOwn: true, userId: 'member-a', serverNow: new Date().toISOString(), periodDays: 7, accounts: [] } });
  expect(await galaxyLabs.myAnalytics(7)).toMatchObject({ canViewOwn: true, userId: 'member-a', accounts: [] });
  expect(backend.invoke.mock.calls[0][1].body).toEqual({ action: 'my-analytics', periodDays: 7 });
  backend.invoke.mockResolvedValue({ data: { canViewOwn: true, userId: 'other-user', serverNow: new Date().toISOString(), periodDays: 7, accounts: [] } });
  await expect(galaxyLabs.myAnalytics(7)).rejects.toThrow('No pudimos');
});

it('loads analytics only through an authenticated private request with a supported period', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'private-session' } } });
  backend.invoke.mockResolvedValue({ data: { canAdmin: true, serverNow: new Date().toISOString(), periodDays: 30, accounts: [], privateKey: 'must-not-leak' } });
  const result = await galaxyLabs.adminAnalytics(30);
  expect(result).toMatchObject({ canAdmin: true, periodDays: 30, accounts: [] });
  expect(result).not.toHaveProperty('privateKey');
  expect(backend.invoke.mock.calls[0][1]).toMatchObject({ body: { action: 'admin-analytics', periodDays: 30 }, headers: { Authorization: 'Bearer private-session' } });
  await expect(galaxyLabs.adminAnalytics(365)).rejects.toThrow('Revisa');
  expect(backend.invoke).toHaveBeenCalledTimes(1);
});

it('rejects an analytics response without server authorization or a valid server clock', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'private-session' } } });
  for (const data of [{ canAdmin: false, serverNow: new Date().toISOString(), periodDays: 30, accounts: [] }, { canAdmin: true, serverNow: 'invalid', periodDays: 30, accounts: [] }]) {
    backend.invoke.mockResolvedValue({ data });
    await expect(galaxyLabs.adminAnalytics(30)).rejects.toThrow('No pudimos');
  }
});

afterEach(() => { vi.useRealTimers(); vi.resetAllMocks(); });

it('requires an authenticated session before sending credentials', async () => {
  backend.getSession.mockResolvedValue({ data: { session: null } });
  await expect(galaxyLabs.connect({ login: '12345', password: 'private-fixture', consent: true })).rejects.toThrow('Inicia sesión');
  expect(backend.invoke).not.toHaveBeenCalled();
});

it('sends only explicit account enrollment fields and does not return submitted credentials', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'session-fixture' } } });
  backend.invoke.mockResolvedValue({ data: ready() });
  expect(await galaxyLabs.connect({ login: ' 12345 ', password: 'private-fixture', consent: true, server: 'Deriv-Demo', extra: 'ignored' })).toMatchObject({ capacity: 2, occupied: 0, available: 2, canAdmin: false });
  const [name, options] = backend.invoke.mock.calls[0];
  expect(name).toBe('galaxy-labs');
  expect(options.body).toEqual({ action: 'connect', login: '12345', password: 'private-fixture', consent: true, accountType: 'demo', realConsent: false,broker:'deriv',server:'Deriv-Demo',symbol:'XAUUSD',accountPurpose:'demo' });
  expect(options.headers.Authorization).toBe('Bearer session-fixture');
});

it('never exposes a server error that echoes private credentials', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'fixture' } } });
  backend.invoke.mockResolvedValue({ error: { context: { json: async () => ({ code: 'CAPACITY_FULL', error: 'password=private-fixture' }) } } });
  await expect(galaxyLabs.connect({ login: '12345', password: 'private-fixture', consent: true })).rejects.toThrow('Todos los cupos');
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

it('bounds the whole analytics read even when authentication or the response never settles',async()=>{
 vi.useFakeTimers();
 for(const blocked of ['session','response','error-details']){
  backend.getSession.mockImplementation(()=>blocked==='session'?new Promise(()=>{}):Promise.resolve({data:{session:{access_token:'fixture'}}}));
  backend.invoke.mockImplementation(()=>blocked==='error-details'?Promise.resolve({error:{context:{json:()=>new Promise(()=>{})}}}):new Promise(()=>{}));
  const result=expect(galaxyLabs.adminAnalytics(30)).rejects.toThrow('No pudimos');
  await vi.advanceTimersByTimeAsync(10_000);await result;
  expect(vi.getTimerCount()).toBe(0);
 }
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

it('requires both the exact owner identity and server permission to display administration', () => {
  expect(canManageLabs({ email: 'elkin56ty@gmail.com' }, { canAdmin: true })).toBe(true);
  expect(canManageLabs({ email: 'elkin56ty@gmail.com' }, { canAdmin: false })).toBe(false);
  expect(canManageLabs({ email: 'elkin56ty@gmail.com' }, {})).toBe(false);
  expect(canManageLabs({ email: 'activeelkin56ty@gmail.com' }, { canAdmin: true })).toBe(false);
  expect(canManageLabs({ email: 'other@example.com' }, { canAdmin: true })).toBe(false);
});

it('requires a separate explicit real consent before transmitting live credentials', async () => {
  for (const realConsent of [undefined, false, 'true']) {
    await expect(galaxyLabs.connect({ login: '12345', password: 'private-fixture', consent: true, accountType: 'real', realConsent })).rejects.toThrow('dinero real');
  }
  await expect(galaxyLabs.connect({ login: '12345', password: 'private-fixture', consent: false, accountType: 'real', realConsent: true })).rejects.toThrow('Autoriza');
  await expect(galaxyLabs.connect({ login: '12345', password: 'private-fixture', consent: true, accountType: 'live', realConsent: true })).rejects.toThrow('Selecciona');
  expect(backend.invoke).not.toHaveBeenCalled();
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'fixture' } } });
  backend.invoke.mockResolvedValue({ data: ready() });
  await galaxyLabs.connect({ login: '12345', password: 'private-fixture', consent: true, accountType: 'real', realConsent: true, server: 'DerivSVG-Server', symbol: 'XAUUSD' });
  expect(backend.invoke.mock.calls[0][1].body).toEqual({ action: 'connect', login: '12345', password: 'private-fixture', consent: true, accountType: 'real', realConsent: true,broker:'deriv',server:'DerivSVG-Server',symbol:'XAUUSD',accountPurpose:'live' });
});

it('fails closed on denied or malformed administrator responses and strips secrets', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'fixture' } } });
  for (const data of [{ canAdmin: false, adminConnections: [] }, { canAdmin: true }, { canAdmin: true, adminConnections: [], serverNow: 'invalid' }]) {
    backend.invoke.mockResolvedValue({ data });
    await expect(galaxyLabs.adminStatus()).rejects.toThrow('No pudimos');
  }
  backend.invoke.mockResolvedValue({ data: { ...ready(), occupied: 1, available: 1, canAdmin: true, adminConnections: [{ id: 'specific-id', email: 'member@example.com', password: 'private-fixture', credentials: { secret: 'private-fixture' } }] } });
  const response = await galaxyLabs.adminStatus();
  expect(response.adminConnections).toEqual([{ id: 'specific-id', email: 'member@example.com', strategyId: 'ranges', strategyRevision: 0, activeStrategyId: null, activeStrategyRevision: null, strategySupported: false, strategyStatus: 'stale', strategySignal: null, strategyLearning: null }]);
  expect(JSON.stringify(response)).not.toContain('private-fixture');
});

it('addresses each administrator action by connection ID and validates expiry duration', async () => {
  backend.getSession.mockResolvedValue({ data: { session: { access_token: 'fixture' } } });
  backend.invoke.mockResolvedValue({ data: { ...ready(), canAdmin: true, adminConnections: [] } });
  await galaxyLabs.adminDisconnect('second-account');
  await galaxyLabs.adminSetExpiry('first-account', 3600);
  await galaxyLabs.adminSetExpiry('second-account', null);
  expect(backend.invoke.mock.calls.map((call) => call[1].body)).toEqual([
    { action: 'admin-disconnect', connectionId: 'second-account' },
    { action: 'admin-set-expiry', connectionId: 'first-account', durationSeconds: 3600 },
    { action: 'admin-set-expiry', connectionId: 'second-account', durationSeconds: null },
  ]);
  for (const duration of [0, -1, 1.5, 2592001, '60']) await expect(galaxyLabs.adminSetExpiry('first-account', duration)).rejects.toThrow('duración');
  expect(backend.invoke).toHaveBeenCalledTimes(3);
});

it('counts down using the supplied server clock and waits for fresh pause acknowledgement at zero', () => {
  const now = Date.parse('2026-12-03T12:00:00Z');
  const connection = { status: 'active', desiredState: 'active', expiresAt: '2026-12-03T12:00:03Z', lastHeartbeatAt: new Date(now).toISOString() };
  expect(labsRemainingSeconds(connection, now)).toBe(3);
  expect(labsRemainingSeconds(connection, now + 3001)).toBe(0);
  expect(labsRemainingSeconds({ expiresAt: null }, now)).toBeNull();
  expect(labsConnectionState({ ...ready(), connection }, now + 3001).key).toBe('expiry-pending');
  expect(labsConnectionState({ ...ready(), connection: { ...connection, desiredState: 'paused', status: 'provisioning' } }, now + 3001).key).toBe('expiry-pending');
  expect(labsConnectionState({ ...ready(), connection: { ...connection, desiredState: 'paused', status: 'paused' } }, now + 3001).key).toBe('paused');
  expect(labsConnectionState({ ...ready(), connection: { ...connection, desiredState: 'paused', status: 'paused', lastHeartbeatAt: new Date(now - 60000).toISOString() } }, now + 3001).key).toBe('expiry-pending');
});
