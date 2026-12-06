export const isMonthlySchedule = (recurrence) => ['MONTH_WEEKDAYS', 'MONTH_SATURDAYS'].includes(recurrence);

// Local calendar dates, deliberately independent from the browser's UTC offset.
export function monthlySessionDates(month, recurrence, now = new Date(), time = '00:00') {
  if (!/^\d{4}-\d{2}$/.test(month) || !isMonthlySchedule(recurrence)) return [];
  const [year, number] = month.split('-').map(Number);
  if (number < 1 || number > 12) return [];
  const dates = [];
  for (let day = 1; day <= new Date(year, number, 0).getDate(); day++) {
    const key = `${month}-${String(day).padStart(2, '0')}`;
    const date = new Date(`${key}T${time}`);
    const weekday = date.getDay();
    if (date.getTime() >= now.getTime() && (recurrence === 'MONTH_SATURDAYS' ? weekday === 6 : weekday >= 1 && weekday <= 5)) dates.push(key);
  }
  return dates;
}
