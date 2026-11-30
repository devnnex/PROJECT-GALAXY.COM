import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { beforeAll, beforeEach, afterAll, expect, it } from 'vitest';

const member = '00000000-0000-4000-8000-000000000001', other = '00000000-0000-4000-8000-000000000002';
let db; const q = (sql, args = []) => db.query(sql, args);
const consume = async (user = member, limit = 45) => (await q('select consume_assistant_quota($1,$2) as result', [user, limit])).rows[0].result;
beforeAll(async () => {
  db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create role service_role; create schema auth;
    create table public.profiles(id uuid primary key,status text,is_guest boolean default false);
    insert into profiles(id,status) values('${member}','ACTIVE'),('${other}','ACTIVE');`);
  await db.exec(readFileSync(new URL('../supabase/migrations/20261129090000_galaxy_assistant.sql', import.meta.url), 'utf8'));
}, 20000);
beforeEach(async () => { await db.exec("reset role;truncate assistant_usage;update profiles set status='ACTIVE',is_guest=false"); });
afterAll(async () => { await db?.close(); });

it('stores only counters and applies the per-account minute cap', async () => {
  for (let i = 0; i < 4; i++) expect((await consume()).allowed).toBe(true);
  const blocked = await consume(); expect(blocked.allowed).toBe(false); expect(blocked.retryAfter).toBeGreaterThan(0);
  expect((await q('select key,day_count from assistant_usage order by key')).rows).toEqual([{ key: member, day_count: 4 }, { key: 'global', day_count: 4 }]);
  expect((await consume(other)).allowed).toBe(true);
});

it('keeps global limits across different users and resets expired daily buckets', async () => {
  expect((await consume(member, 1)).allowed).toBe(true); expect((await consume(other, 1)).allowed).toBe(false);
  await db.exec("update assistant_usage set day=day-1,minute_start=minute_start-interval '1 day'");
  expect((await consume(other, 1)).allowed).toBe(true);
});

it('enforces the daily account cap after minute counters expire', async () => {
  await consume(); await db.exec(`update assistant_usage set day_count=15,minute_start=minute_start-interval '1 minute' where key='${member}'`);
  expect((await consume()).allowed).toBe(false);
});

it('denies counters and quota RPC access to public clients', async () => {
  for (const role of ['anon', 'authenticated']) {
    await db.exec(`set role ${role}`); await expect(consume()).rejects.toThrow(); await expect(q('select * from assistant_usage')).rejects.toThrow(); await db.exec('reset role');
  }
  await db.exec('set role service_role'); expect((await consume()).allowed).toBe(true);
});

it('checks the active profile again and refuses invalid global limits', async () => {
  await db.exec(`update profiles set status='SUSPENDED' where id='${member}'`); await expect(consume()).rejects.toThrow('Active account required');
  await db.exec(`update profiles set status='ACTIVE',is_guest=true where id='${member}'`); await expect(consume()).rejects.toThrow('Active account required');
  await expect(consume(other, 0)).rejects.toThrow('Invalid limit'); await expect(consume(other, 901)).rejects.toThrow('Invalid limit');
});
