import { expect, it } from 'vitest';
import { monthlySessionDates } from '../src/services/calendar-scheduling';

it('previews weekdays and Saturdays using local dates, including leap years', () => {
  const now = new Date('2028-01-01T00:00:00');
  const weekdays = monthlySessionDates('2028-02', 'MONTH_WEEKDAYS', now, '10:00');
  expect(weekdays).toHaveLength(21);
  expect(weekdays.at(-1)).toBe('2028-02-29');
  expect(monthlySessionDates('2028-02', 'MONTH_SATURDAYS', now)).toEqual(['2028-02-05', '2028-02-12', '2028-02-19', '2028-02-26']);
});
it('excludes past sessions, retains a later session today and rejects malformed months', () => {
  const now = new Date('2028-02-12T10:00:00');
  expect(monthlySessionDates('2028-02', 'MONTH_SATURDAYS', now, '11:00')[0]).toBe('2028-02-12');
  expect(monthlySessionDates('2028-02', 'MONTH_SATURDAYS', now, '09:00')[0]).toBe('2028-02-19');
  for (const month of ['', '2028-13', '2028-00', 'garbage']) expect(monthlySessionDates(month, 'MONTH_WEEKDAYS', now)).toEqual([]);
  expect(monthlySessionDates('2028-02', 'NONE', now)).toEqual([]);
});
