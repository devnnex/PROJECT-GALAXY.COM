"""Official schedules only. No forecasts, quotes or inferred release dates."""
from datetime import datetime, timezone, timedelta
from zoneinfo import ZoneInfo
from html import unescape
import hashlib
import re

UTC = timezone.utc
NY = ZoneInfo('America/New_York')
BOGOTA = ZoneInfo('America/Bogota')
BLS_ICS = 'https://www.bls.gov/schedule/news_release/bls.ics'
FAMILIES = {
    'US_NFP': ('Employment Situation', 'empsit'),
    'US_CPI': ('Consumer Price Index', 'cpi'),
    'US_PPI': ('Producer Price Index', 'ppi'),
}
MONTHS = {name: i + 1 for i, name in enumerate(
    ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'])}


def text(value):
    return ' '.join(unescape(re.sub(r'<[^>]+>', ' ', value)).split())


def iso(value):
    return value.astimezone(UTC).isoformat().replace('+00:00', 'Z')


def local_instant(value, zone=NY):
    """Reject nonexistent/ambiguous local wall times rather than guess fold."""
    alternatives = {value.replace(tzinfo=zone, fold=fold).astimezone(UTC) for fold in (0, 1)
                    if value.replace(tzinfo=zone, fold=fold).astimezone(UTC).astimezone(zone).replace(tzinfo=None) == value}
    if len(alternatives) != 1:
        raise ValueError('UNCERTAIN_LOCAL_TIME')
    return alternatives.pop()


def ical_events(source):
    if 'BEGIN:VCALENDAR' not in source or 'END:VCALENDAR' not in source:
        raise ValueError('INVALID_ICALENDAR')
    unfolded = re.sub(r'\r?\n[ \t]', '', source)
    events = []
    for block in re.findall(r'BEGIN:VEVENT\s*(.*?)END:VEVENT', unfolded, re.S):
        fields = {}
        for line in block.splitlines():
            key, separator, value = line.partition(':')
            if separator:
                fields[key] = value.strip()
        dates = [(k, v) for k, v in fields.items() if k.split(';')[0] == 'DTSTART']
        if len(dates) != 1 or 'RRULE' in fields:
            raise ValueError('UNSUPPORTED_EVENT_TIME')
        key, value = dates[0]
        if value.endswith('Z'):
            when = datetime.strptime(value, '%Y%m%dT%H%M%SZ').replace(tzinfo=UTC)
        else:
            if not re.search(r'TZID=(?:US-Eastern|America/New_York)(?:;|$)', key):
                raise ValueError('UNSUPPORTED_TIMEZONE')
            when = local_instant(datetime.strptime(value, '%Y%m%dT%H%M%S'))
        title = re.sub(r'\\([,;\\])', r'\1', fields.get('SUMMARY', '')).replace(r'\n', ' ')
        if not fields.get('UID') or not title:
            raise ValueError('MISSING_EVENT_IDENTITY')
        events.append({'uid': fields['UID'], 'name': title, 'when': when,
                       'cancelled': fields.get('STATUS') == 'CANCELLED'})
    if not events:
        raise ValueError('EMPTY_ICALENDAR')
    return events


def bls_schedule(source, family, verified_at, ical):
    name, slug = FAMILIES[family]
    table = re.search(r'<table\b[^>]*class=["\'][^"\']*\brelease-list\b[^"\']*["\'][^>]*>(.*?)</table>', source, re.S | re.I)
    if not table:
        raise ValueError('SCHEDULE_FORMAT_CHANGED')
    matches = [item for item in ical if item['name'] == name]
    coverage = (min((e['when'] for e in ical)), max((e['when'] for e in ical)))
    events = []
    for row in re.findall(r'<tr\b[^>]*>(.*?)</tr>', table[1], re.S | re.I):
        cells = [text(c) for c in re.findall(r'<td\b[^>]*>(.*?)</td>', row, re.S | re.I)]
        if not cells:
            continue
        if len(cells) != 3:
            raise ValueError('SCHEDULE_FORMAT_CHANGED')
        ref, date, clock = cells
        ref_match = re.fullmatch(r'([A-Za-z]+) (\d{4})', ref)
        date_match = re.fullmatch(r'([A-Za-z]+)\.? (\d{1,2}), (\d{4})', date)
        clock_match = re.fullmatch(r'(\d{1,2}):(\d{2}) (AM|PM)', clock)
        if not ref_match or not date_match or not clock_match:
            raise ValueError('UNVERIFIED_SCHEDULE_ROW')
        month = MONTHS[date_match[1][:3].lower()]
        hour = int(clock_match[1]) % 12 + (12 if clock_match[3] == 'PM' else 0)
        when = local_instant(datetime(int(date_match[3]), month, int(date_match[2]), hour, int(clock_match[2])))
        reference = f'{ref_match[2]}-{MONTHS[ref_match[1][:3].lower()]:02}'
        corresponding = [e for e in matches if e['when'] == when]
        # Do not require an ICS entry beyond its published coverage. The dated,
        # official per-release table is itself primary evidence, not an estimate.
        disagrees = coverage[0] <= when <= coverage[1] and not corresponding
        cancelled = any(e['cancelled'] for e in corresponding)
        status = 'CANCELLED' if cancelled else 'DISPUTED' if disagrees else 'VERIFIED'
        event_id = f'{family}:{reference}'
        events.append(event_record(event_id, family, name, when, verified_at,
            f'https://www.bls.gov/schedule/news_release/{slug}.htm', reference, status,
            corresponding[0]['uid'] if corresponding else None))
    if not events:
        raise ValueError('EMPTY_SCHEDULE')
    return events


def event_record(event_id, family, name, when, verified_at, url, reference=None,
                 status='VERIFIED', source_uid=None):
    new_york = when.astimezone(NY)
    allowed = family in FAMILIES and status == 'VERIFIED'
    return dict(event_id=event_id, event_group_id=event_id, event_type=family,
        event_name=name, country='US', currency='USD', reference_period=reference,
        source_name='BLS' if family in FAMILIES else 'Federal Reserve', source_url=url,
        source_uid=source_uid, source_timezone='America/New_York',
        scheduled_at_utc=iso(when), scheduled_at_new_york=new_york.isoformat(),
        scheduled_at_bogota=when.astimezone(BOGOTA).isoformat(), scheduled_at_broker=None,
        execution_at_utc=iso(when - timedelta(seconds=60)) if allowed else None,
        execution_at_bogota=(when - timedelta(seconds=60)).astimezone(BOGOTA).isoformat() if allowed else None,
        daylight_saving_active=bool(new_york.dst()), verification_status=status,
        last_verified_at=iso(verified_at), trading_allowed=allowed,
        trading_strategy='News Breakout Long Only' if allowed else None,
        execution_status='VERIFIED' if allowed else 'BLOCKED', previous_value=None,
        forecast_value=None, actual_value=None, revised_previous_value=None,
        order_ticket=None, audit_log=[])


def fed_schedule(source, year, month, verified_at):
    """Parse only explicit timed FOMC rows, never infer 14:00 from meeting dates."""
    section = re.search(r'<h4\b[^>]*>\s*FOMC Meetings\s*</h4>(.*?)(?:<h4\b|</main>)', source, re.S | re.I)
    if not section:
        return []  # A month without an FOMC section is not an entry signal.
    events = []
    for block in re.split(r'<div\b[^>]*class=["\'][^"\']*panel-body[^"\']*["\'][^>]*>', section[1])[1:]:
        columns = re.findall(r'<div\b[^>]*class=["\']col-xs-(2|7|3)["\'][^>]*>(.*?)(?=<div\b[^>]*class=|$)', block, re.S)
        values = {key: text(value) for key, value in columns}
        title, time, day = values.get('7', ''), values.get('2', ''), values.get('3', '')
        time_match = re.fullmatch(r'(\d{1,2}):(\d{2}) ([ap])\.m\.', time)
        day_match = re.match(r'^(\d{1,2})\b', day)
        if not title.startswith('FOMC') or not time_match or not day_match:
            continue
        hour = int(time_match[1]) % 12 + (12 if time_match[3] == 'p' else 0)
        when = local_instant(datetime(year, month, int(day_match[1]), hour, int(time_match[2])))
        family = 'US_FOMC_MINUTES' if title.startswith('FOMC Minutes') else 'US_FOMC'
        label = title.split('Meeting of')[0].split('Two-day')[0].strip()
        key = hashlib.sha256(f'{label}:{iso(when)}'.encode()).hexdigest()[:16]
        events.append(event_record(f'FED:{key}', family, label, when, verified_at,
            f'https://www.federalreserve.gov/newsevents/{year}-{when.strftime("%B").lower()}.htm'))
    return events
