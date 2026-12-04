import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { beforeAll, beforeEach, afterAll, expect, it } from 'vitest';

const users = Array.from({ length: 10 }, (_, index) => `00000000-0000-4000-8000-${String(index + 1).padStart(12, '0')}`);
const admin = '00000000-0000-4000-8000-000000000099';
const file = '20261204010000_galaxy_labs_capacity.sql';
const migration = readFileSync(new URL('../supabase/migrations/' + file, import.meta.url), 'utf8');
let db;
const q = (sql, args = []) => db.query(sql, args);
const value = async (sql, args = []) => (await q(sql, args)).rows[0].result;
const who = (id) => q("select set_config('test.user',$1,false)", [id]);
const capacity = (count) => value('select set_galaxy_labs_capacity($1) result', [count]);
const state = () => value('select get_galaxy_labs() result');
const poll = () => value('select claim_galaxy_lab_jobs() result');
const reserve = (index, type = 'demo', login = String(100001 + index)) => value('select reserve_galaxy_lab($1,$2,$3,$4) result', [users[index], login, 'A'.repeat(512), type]);
const proof = (job, extra = {}) => ({ login: job.login, server: job.server, mode: job.accountType === 'real' ? 2 : 0, symbol: 'XAUUSD', period: 5,
  commandVersion: job.version, positions: 0, orders: 0, initialized: true, connected: true, terminalTradeAllowed: true, mqlTradeAllowed: true,
  accountTradeAllowed: true, accountExpertAllowed: true, entryEnabled: job.desiredState === 'active', ...extra });
const report = (job, status = 'active', code = status.toUpperCase(), heartbeat = proof(job), removed = false) => value(
  'select report_galaxy_lab($1,$2,$3,$4,$5,$6,$7) result', [job.id, job.version, job.leaseToken, status, code, heartbeat, removed]);

beforeAll(async () => {
  db = new PGlite();
  await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
    create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.user',true),'')::uuid$$;
    create table auth.users(id uuid primary key,email text);
    create table profiles(id uuid primary key,status text,is_guest boolean default false,name text default 'Fixture Member',username text default 'member');
    insert into profiles(id,status) values ${[...users, admin].map((id) => `('${id}','ACTIVE')`).join(',')};
    insert into auth.users(id,email) values ${users.map((id, index) => `('${id}','member${index}@example.invalid')`).join(',')},('${admin}','elkin56ty@gmail.com');
    create function require_registered_member() returns uuid language plpgsql security definer as $$begin
      if not exists(select 1 from profiles where id=auth.uid() and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED';end if;return auth.uid();end;$$;
    create table notifications(id uuid primary key default gen_random_uuid(),user_id uuid not null references profiles(id),actor_id uuid,type text,title text,body text,resource_type text,resource_id uuid);
    create table push_subscriptions(id uuid primary key default gen_random_uuid(),user_id uuid references profiles(id));
    create table push_delivery_jobs(id uuid primary key default gen_random_uuid(),notification_id uuid references notifications(id) on delete cascade,subscription_id uuid references push_subscriptions(id),unique(notification_id,subscription_id));
    insert into push_subscriptions(user_id) values('${admin}');
    create function dispatch_pending_push() returns void language sql as $$select$$;
    create function queue_notification_push() returns trigger language plpgsql as $$begin return new;end;$$;
    create trigger notification_web_push after insert on notifications for each row execute function queue_notification_push();`);
  for (const name of ['20261203010000_galaxy_labs.sql', '20261203020000_galaxy_labs_admin_real.sql', '20261203030000_galaxy_labs_analytics.sql', '20261203040000_galaxy_labs_member_analytics.sql']) {
    await db.exec(readFileSync(new URL('../supabase/migrations/' + name, import.meta.url), 'utf8'));
  }
  await db.exec(migration); await db.exec(migration);
  await db.exec("insert into galaxy_labs_protected_accounts(login) values('700001'),('700002')");
}, 30000);
beforeEach(async () => {
  await db.exec(`reset role;truncate galaxy_labs_connections,galaxy_labs_attempts;truncate galaxy_labs_analytics_accounts cascade;truncate notifications cascade;
    update galaxy_labs_runtime set capacity=2;update profiles set status='ACTIVE',is_guest=false;`);
  await who(users[0]); await poll();
});
afterAll(async () => db?.close());

it('keeps admission at two until an explicit operator activation', async () => {
  expect(await state()).toMatchObject({ capacity: 2, occupied: 0, available: 2 });
  await reserve(0); await reserve(1);
  await expect(reserve(2)).rejects.toThrow('CAPACITY_FULL');
  expect(await capacity(7)).toEqual({ capacity: 7, occupied: 2 });
  expect(await state()).toMatchObject({ capacity: 7, occupied: 2, available: 5 });
});

it('allocates all seven unique slots atomically and rejects the next account', async () => {
  await capacity(7);
  const reservations = await Promise.all(users.slice(0, 7).map((_, index) => reserve(index, index % 2 ? 'real' : 'demo')));
  expect(reservations.map((row) => row.slot).sort()).toEqual([1, 2, 3, 4, 5, 6, 7]);
  await expect(reserve(7)).rejects.toThrow('CAPACITY_FULL');
  const result = await poll();
  expect(result.capacity).toBe(7); expect(result.jobs).toHaveLength(7);
  expect(result.jobs.every((job) => job.createdAt && job.leaseToken)).toBe(true);
  const last = result.jobs.find((job) => job.slot === 7);
  expect(await report(last)).toEqual({ accepted: true });
  expect(await state()).toMatchObject({ capacity: 7, occupied: 7, available: 0 });
  await who(admin);
  expect(await value('select get_galaxy_labs_admin() result')).toMatchObject({ capacity: 7, occupied: 7, available: 0 });
});

it('preserves live real identity, command versions, timers and leases while capacity is expanded or reapplied', async () => {
  const row = await reserve(0, 'real'); await who(admin);
  await value('select admin_set_galaxy_lab_expiry($1,3600) result', [row.id]);
  const job = (await poll()).jobs[0]; expect(await report(job)).toEqual({ accepted: true });
  const before = (await q('select row_to_json(c) row from galaxy_labs_connections c where id=$1', [row.id])).rows[0].row;
  await capacity(7); await db.exec(migration); await db.exec(migration);
  const after = (await q('select row_to_json(c) row from galaxy_labs_connections c where id=$1', [row.id])).rows[0].row;
  expect(after).toEqual(before);
  expect((await state()).capacity).toBe(7);
  expect(await report(job)).toEqual({ accepted: true });
});

it('refuses shrinking below any occupied slot, including a sparse slot map', async () => {
  await capacity(7);
  for (let index = 0; index < 7; index++) await reserve(index);
  await expect(capacity(6)).rejects.toThrow('CAPACITY_IN_USE');
  await q('delete from galaxy_labs_connections where slot<7');
  await expect(capacity(2)).rejects.toThrow('CAPACITY_IN_USE');
  await expect(q('update galaxy_labs_runtime set capacity=2 where id')).rejects.toThrow('CAPACITY_IN_USE');
  expect((await state()).capacity).toBe(7);
});

it('guards both the configured admission limit and absolute physical range against direct writes', async () => {
  const first = await reserve(0);
  await expect(q('update galaxy_labs_connections set slot=3 where id=$1', [first.id])).rejects.toThrow('CAPACITY_FULL');
  await capacity(7);
  await q('update galaxy_labs_connections set slot=7 where id=$1', [first.id]);
  await expect(q('update galaxy_labs_connections set slot=8 where id=$1', [first.id])).rejects.toThrow('CAPACITY_FULL');
  for (const count of [0, 1, 8, 100, null]) await expect(capacity(count)).rejects.toThrow('INVALID_CAPACITY');
});

it('keeps configuration private and preserves protected operator accounts and account uniqueness', async () => {
  await capacity(7); await reserve(0);
  await expect(reserve(0, 'demo', '100009')).rejects.toThrow('CONNECTION_EXISTS');
  await expect(reserve(1, 'demo', '100001')).rejects.toThrow('ACCOUNT_ALREADY_CONNECTED');
  for (const login of ['700001', '700002']) await expect(reserve(1, 'real', login)).rejects.toThrow('INVALID_LOGIN');
  await who(admin); await db.exec('set role authenticated');
  await expect(capacity(2)).rejects.toThrow(/permission denied/);
  await expect(q('select capacity from galaxy_labs_runtime')).rejects.toThrow(/permission denied/);
  await db.exec('reset role;set role anon');
  await expect(value('select galaxy_labs_capacity() result')).rejects.toThrow(/permission denied/);
});

it('uses configured capacity in the first verified notification without announcing a reservation', async () => {
  await capacity(7); await reserve(0); await reserve(1);
  expect((await q('select count(*) n from notifications')).rows[0].n).toBe(0);
  const job = (await poll()).jobs[0];
  expect(await report(job)).toEqual({ accepted: true }); expect(await report(job)).toEqual({ accepted: true });
  const notices = (await q('select user_id,body from notifications')).rows;
  expect(notices).toHaveLength(1); expect(notices[0].user_id).toBe(admin);
  expect(notices[0].body).toContain('Cupos disponibles: 5 de 7.');
  expect((await q('select count(*) n from push_delivery_jobs')).rows[0].n).toBe(1);
});

it('reports resource queueing without admitting success and never frees capacity on pause or requested removal', async () => {
  await capacity(7);
  for (let index = 0; index < 7; index++) await reserve(index);
  const job = (await poll()).jobs.find((row) => row.slot === 7);
  expect(await report(job, 'provisioning', 'RESOURCE_BUSY', null)).toEqual({ accepted: true });
  await who(users[6]); expect((await state()).connection).toMatchObject({ status: 'provisioning', messageCode: 'RESOURCE_BUSY' });
  await value("select request_galaxy_lab_action($1,'disconnect') result", [job.id]);
  expect((await state()).available).toBe(0); await expect(reserve(7)).rejects.toThrow('CAPACITY_FULL');
  const removal = (await poll()).jobs.find((row) => row.id === job.id);
  expect(await report(removal, 'disconnected', 'REMOVAL_PENDING', proof(removal, { entryEnabled: false }), true)).toEqual({ accepted: true });
  expect((await state()).available).toBe(1); expect((await reserve(7)).slot).toBe(7);
});

it('keeps the standalone capacity migration exactly synchronized with the schema appendix', () => {
  const schema = readFileSync(new URL('../supabase/schema.sql', import.meta.url), 'utf8').replaceAll('\r\n', '\n');
  const marker = '-- Galaxy Labs configurable capacity and seven-slot admission (2026-12-04).';
  const appended = schema.slice(schema.indexOf(marker) + marker.length).split('-- Galaxy Labs slot state and account drill-down')[0].trim().replace(/^begin;\s*/, '').replace(/\s*commit;$/, '');
  expect(appended).toBe(migration.trim());
});
