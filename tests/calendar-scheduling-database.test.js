import { readFileSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { beforeAll, afterAll, beforeEach, expect, it } from 'vitest';

let db;
const owner = '00000000-0000-4000-8000-000000000001';
const year = new Date().getUTCFullYear() + 1;
const create = async (recurrence = 'NONE', extra = {}) => {
  const options = { title: 'Análisis XAUUSD', description: 'Contexto', starts: `${year}-01-01T15:00:00Z`, ends: `${year}-01-01T16:30:00Z`, kind: 'MEETING', recurrence, until: null, month: null, timezone: 'America/Bogota', ...extra };
  return (await db.query('select public.create_calendar_event($1,$2,$3,$4,$5,$6,$7,$8,$9) result', Object.values(options))).rows[0].result;
};
const rows = async () => (await db.query('select * from public.calendar_events order by starts_at')).rows;
beforeAll(async () => {
  db = new PGlite({ extensions: { pgcrypto } });
  await db.exec(`create extension pgcrypto; create schema auth; create role anon; create role authenticated;
    create function public.require_admin() returns uuid language plpgsql as $$begin
      if current_setting('test.user_id')<>'${owner}' then raise exception 'Forbidden'; end if; return '${owner}'::uuid; end$$;
    create table public.meetings(id uuid primary key default gen_random_uuid(),host_id uuid not null,room_code text unique check(room_code ~ '^[A-F0-9]{4}-[A-F0-9]{4}$'), title text,waiting_room boolean,status text,starts_at timestamptz,scheduled_ends_at timestamptz);
    create table public.meeting_participants(meeting_id uuid references public.meetings,user_id uuid,role text,status text,joined_at timestamptz);
    create table public.calendar_events(id uuid default gen_random_uuid(),meeting_id uuid unique references public.meetings,created_by uuid,title text,description text,kind text,starts_at timestamptz,ends_at timestamptz check(ends_at>starts_at),series_id uuid not null default gen_random_uuid(),recurrence_rule text not null default 'NONE' check(recurrence_rule in ('NONE','WEEKLY')),check((kind='MEETING' and meeting_id is not null) or (kind='EVENT' and meeting_id is null)));
  `);
  await db.exec(readFileSync(new URL('../supabase/migrations/20261206010000_calendar_month_scheduling.sql', import.meta.url), 'utf8'));
}, 30000);
beforeEach(async () => { await db.exec(`truncate public.meeting_participants,public.calendar_events,public.meetings; set test.user_id='${owner}';`); });
afterAll(async () => { await db?.close(); });

it('repairs the legacy NOT NULL column and creates exactly one non-repeating meeting', async () => {
  expect(await create()).toEqual({ created: 1 });
  const [event] = await rows();
  expect(event.series_id).toBeNull();
  expect(event.starts_at.toISOString()).toBe(`${year}-01-01T15:00:00.000Z`);
  const [meeting] = (await db.query('select * from public.meetings')).rows;
  expect(meeting.waiting_room).toBe(false);
  expect(meeting.scheduled_ends_at.toISOString()).toBe(`${year}-01-01T16:30:00.000Z`);
  expect((await db.query('select * from public.meeting_participants')).rows).toHaveLength(1);
});
it('preserves original named calls using seven arguments and informational events without rooms', async () => {
  await db.query("select public.create_calendar_event(p_title=>'Evento único',p_description=>'',p_starts_at=>$1,p_ends_at=>$2,p_kind=>'EVENT',p_recurrence=>'NONE',p_repeat_until=>null)", [`${year}-01-01T15:00:00Z`, `${year}-01-01T16:00:00Z`]);
  expect(await rows()).toHaveLength(1);
  expect((await rows())[0].meeting_id).toBeNull();
  expect((await db.query('select * from public.meetings')).rows).toHaveLength(0);
});
it('keeps weekly repetition bounded and creates independent rooms in one shared series', async () => {
  expect(await create('WEEKLY', { until: `${year}-01-29` })).toEqual({ created: 5 });
  const events = await rows();
  expect(new Set(events.map(row => row.series_id)).size).toBe(1);
  expect(new Set(events.map(row => row.meeting_id)).size).toBe(5);
});
it.each(['MONTH_WEEKDAYS', 'MONTH_SATURDAYS'])('applies %s only to the selected month, keeping time and duration', async recurrence => {
  const expected = [];
  for (let day = 1; day <= 31; day++) { const weekday = new Date(Date.UTC(year, 0, day)).getUTCDay(); if (recurrence === 'MONTH_SATURDAYS' ? weekday === 6 : weekday >= 1 && weekday <= 5) expected.push(day); }
  expect(await create(recurrence, { month: `${year}-01-01` })).toEqual({ created: expected.length });
  const events = await rows();
  expect(events.map(row => row.starts_at.getUTCDate())).toEqual(expected);
  expect(events.every(row => row.starts_at.getUTCHours() === 15 && row.ends_at - row.starts_at === 90 * 60_000)).toBe(true);
  expect(new Set(events.map(row => row.series_id)).size).toBe(1);
});
it('keeps the local hour through daylight saving time in a monthly batch', async () => {
  await create('MONTH_WEEKDAYS', { starts: `${year}-03-01T15:00:00Z`, ends: `${year}-03-01T16:30:00Z`, month: `${year}-03-01`, timezone: 'America/New_York' });
  const times = (await db.query("select extract(hour from starts_at at time zone 'America/New_York')::int local_hour from public.calendar_events")).rows;
  expect(times.every(row => row.local_hour === 10)).toBe(true);
  expect(new Set((await rows()).map(row => row.starts_at.getUTCHours())).size).toBe(2);
});
it('skips past occurrences when scheduling the current month', async () => {
  const now = new Date();
  const month = `${now.getUTCFullYear()}-${String(now.getUTCMonth() + 1).padStart(2, '0')}-01`;
  try {
    await create('MONTH_WEEKDAYS', { month, timezone: 'UTC' });
    expect((await rows()).every(row => row.starts_at.getTime() >= now.getTime())).toBe(true);
  } catch (error) { expect(error.message).toContain('No quedan sesiones futuras'); expect(await rows()).toHaveLength(0); }
});
it('rejects invalid schedules and non-admin calls without partial inserts', async () => {
  for (const extra of [{ ends: `${year}-01-01T14:00:00Z` }, { starts: null }, { timezone: 'Invalid/Zone' }, { recurrence: null }, { recurrence: 'WEEKLY' }, { recurrence: 'MONTH_WEEKDAYS', month: '2020-01-01' }, { starts: '2020-01-01T15:00:00Z' }]) {
    await expect(create('NONE', extra)).rejects.toThrow();
    expect(await rows()).toHaveLength(0);
  }
  await db.exec("set test.user_id='member'"); await expect(create()).rejects.toThrow('Forbidden');
  expect(await rows()).toHaveLength(0);
});
