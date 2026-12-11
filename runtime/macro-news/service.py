#!/usr/bin/python3
"""Outbound calendar sync and authenticated, scoped trade-control file delivery."""
from datetime import datetime, timezone, timedelta
from pathlib import Path
import concurrent.futures
import csv
from collections import deque
import hashlib
import json
import math
import os
import pwd
import re
import sqlite3
import subprocess
import threading
import tempfile
import time
import urllib.request
from news_calendar import BLS_ICS, FAMILIES, bls_schedule, fed_schedule, ical_events, iso

UTC = timezone.utc
ROOT = Path('/var/lib/galaxy-macro-news')
LABS_STATE_ROOT = Path('/var/lib/galaxy-labs')
OWNER_UPGRADE_SOURCE = Path('/var/lib/galaxy-macro-build/MacroNewsEA.ex5')
OWNER_UPGRADE_TARGET = Path('/srv/apps/mt5/demo/terminal/MQL5/Experts/Devnex/XAUUSD_Ruptura_Rangos_M1_M5.ex5')


def direct_download(url):
    request = urllib.request.Request(url, headers={'User-Agent': 'GalaxyMacroCalendar/1.0 (official release schedule sync)'})
    with urllib.request.urlopen(request, timeout=15) as response:
        if response.geturl().split('/')[2] != url.split('/')[2]:
            raise ValueError('UNEXPECTED_REDIRECT')
        data = response.read(2_000_001)
        if len(data) > 2_000_000:
            raise ValueError('OVERSIZED_SCHEDULE')
        return data.decode('utf-8-sig')


def download(url):
    try:
        return direct_download(url)
    except (OSError, ValueError):
        # Some government edges reject this VPS network. The authenticated Edge
        # relay still fetches the SAME official resource; it is not a data vendor.
        sources = {BLS_ICS:'ics', **{f'https://www.bls.gov/schedule/news_release/{item[1]}.htm': family for family,item in FAMILIES.items()}}
        endpoint=os.environ.get('GALAXY_MACRO_ENDPOINT','')
        if url not in sources or not endpoint:
            raise
        request=urllib.request.Request(endpoint,method='POST',
            data=json.dumps({'action':'official-source','source':sources[url]}).encode(),
            headers={'Content-Type':'application/json','x-galaxy-labs-worker':os.environ.get('GALAXY_LABS_WORKER_TOKEN',''),
                     'apikey':os.environ.get('SUPABASE_ANON_KEY','')})
        with urllib.request.urlopen(request,timeout=20) as response:
            result=json.loads(response.read(3_000_000))
        if result.get('sourceUrl')!=url or not isinstance(result.get('body'),str) or abs(time.time()-datetime.fromisoformat(result['fetchedAt'].replace('Z','+00:00')).timestamp())>60:
            raise ValueError('INVALID_OFFICIAL_RELAY')
        return result['body']


class Store:
    def __init__(self, path):
        self.db = sqlite3.connect(path)
        self.db.execute('pragma journal_mode=WAL')
        self.db.executescript('''
        create table if not exists events(id text primary key, family text not null, payload text not null);
        create table if not exists audit(seq integer primary key, at text not null, event_id text, action text not null, detail text);
        create table if not exists meta(key text primary key,value text);
        ''')

    def events(self):
        return [json.loads(row[0]) for row in self.db.execute('select payload from events')]

    def record(self, events, families, now):
        incoming = {e['event_id']: e for e in events}
        with self.db:
            for old in self.events():
                # Only a successfully parsed family's authoritative table can
                # invalidate its old upcoming releases. HTTP failure cannot cancel.
                if old['event_type'] in families and old['event_id'] not in incoming and old['scheduled_at_utc'] >= iso(now):
                    old.update(verification_status='CANCELLED', trading_allowed=False, execution_status='CANCELLED', last_verified_at=iso(now))
                    incoming[old['event_id']] = old
            for key, event in incoming.items():
                previous = self.db.execute('select payload from events where id=?', (key,)).fetchone()
                old = json.loads(previous[0]) if previous else None
                action = 'DETECTED' if old is None else 'RESCHEDULED' if old['scheduled_at_utc'] != event['scheduled_at_utc'] else 'VERIFIED'
                if event['verification_status'] in ('CANCELLED', 'DISPUTED'):
                    action = event['verification_status']
                if old and (old['scheduled_at_utc'] != event['scheduled_at_utc'] or old['verification_status'] != event['verification_status']):
                    event['audit_log'] = (old.get('audit_log', []) + [{'at': iso(now), 'action': action, 'previousTime': old['scheduled_at_utc']}])[-20:]
                elif old:
                    event['audit_log'] = old.get('audit_log', [])
                self.db.execute('insert into events values(?,?,?) on conflict(id) do update set family=excluded.family,payload=excluded.payload',
                                (key, event['event_type'], json.dumps(event, separators=(',', ':'))))
                if action != 'VERIFIED' or old is None:
                    self.db.execute('insert into audit(at,event_id,action,detail) values(?,?,?,?)', (iso(now), key, action, event['source_url']))


def synchronize(store, now, fetcher=download):
    urls = {'ics': BLS_ICS, **{family: f'https://www.bls.gov/schedule/news_release/{item[1]}.htm' for family, item in FAMILIES.items()}}
    # Current and next month; never invent a time from a two-day FOMC meeting.
    for date in (now.replace(day=1), (now.replace(day=1) + timedelta(days=32)).replace(day=1)):
        urls[f'fed:{date.year}:{date.month}'] = f'https://www.federalreserve.gov/newsevents/{date.year}-{date.strftime("%B").lower()}.htm'
    bodies, errors = {}, []
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        pending = {pool.submit(fetcher, url): key for key, url in urls.items()}
        for future in concurrent.futures.as_completed(pending):
            try:
                bodies[pending[future]] = future.result()
            except Exception:
                key=pending[future]
                # The Fed often has not published the next month's page yet.
                # That optional absence must not turn daily BLS sync into a poll loop.
                if not key.startswith('fed:') or key==f'fed:{now.year}:{now.month}':
                    errors.append(key)
    events, good = [], []
    try:
        ical = ical_events(bodies['ics'])
    except (KeyError, ValueError):
        ical = None
        errors.append('ics')
    if ical:
        for family in FAMILIES:
            try:
                events += bls_schedule(bodies[family], family, now, ical)
                good.append(family)
            except (KeyError, ValueError, OverflowError):
                errors.append(family)
    for key, body in bodies.items():
        if key.startswith('fed:'):
            _, year, month = key.split(':')
            try:
                events += fed_schedule(body, int(year), int(month), now)
            except (ValueError, OverflowError):
                errors.append(key)
    store.record(events, good, now)
    with store.db:
        store.db.execute('insert into meta values(?,?) on conflict(key) do update set value=excluded.value', ('lastAttempt', str(int(now.timestamp()))))
        store.db.execute('insert into meta values(?,?) on conflict(key) do update set value=excluded.value', ('errors', json.dumps(sorted(set(errors)))))
    return errors


def next_sync_delay(events, now):
    future = [(datetime.fromisoformat(e['scheduled_at_utc'].replace('Z', '+00:00')) - now).total_seconds()
              for e in events if e['event_type'] in FAMILIES and e['trading_allowed']]
    nearest = min((n for n in future if n > 0), default=float('inf'))
    if nearest <= 360:
        return 120  # Includes five-minute preflight; no web calls inside EA.
    if nearest <= 3900:
        return 300
    if nearest <= 86400:
        return min(3600, max(120, nearest - 3900))
    return min(86400, max(120, nearest - 86400))


def atomic(path, data, user=None):
    path = Path(path)
    if path.is_symlink() or not path.parent.is_dir():
        raise ValueError('UNSAFE_TARGET')
    fd, temporary_name = tempfile.mkstemp(prefix='.'+path.name+'.', suffix='.macro-tmp', dir=path.parent)
    temporary = Path(temporary_name)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as output:
            output.write(data)
            output.flush()
            os.fsync(output.fileno())
        if user:
            identity = pwd.getpwnam(user)
            os.chown(temporary, identity.pw_uid, identity.pw_gid)
        os.replace(temporary, path)
    finally:
        if temporary.exists():
            temporary.unlink()


def ntp_ok():
    try:
        result = subprocess.run(['timedatectl', 'show', '-p', 'NTPSynchronized', '--value'], capture_output=True, text=True, timeout=2)
        return result.returncode == 0 and result.stdout.strip() == 'yes'
    except (OSError, subprocess.TimeoutExpired):
        return False


def terminal_targets():
    targets = [(f'owner-{kind}', Path(f'/srv/apps/mt5/{kind}/terminal/MQL5/Files'), f'mt5-{kind}') for kind in ('demo', 'real')]
    targets += [(f'slot-{slot}', Path(f'/srv/apps/galaxy-labs/slot-{slot}/terminal/MQL5/Files'), f'galaxy-lab-{slot}') for slot in range(1, 13)]
    return targets


def feed(events, now, synchronized, emergency=False):
    lines = [f'1,{int(now.timestamp())},{int(synchronized)},3600,{int(emergency)}']
    for event in sorted(events, key=lambda e: e['scheduled_at_utc']):
        if event['event_type'] not in FAMILIES:
            continue
        when = datetime.fromisoformat(event['scheduled_at_utc'].replace('Z', '+00:00'))
        if not -86400 < (when - now).total_seconds() < 62 * 86400:
            continue
        verified = int(datetime.fromisoformat(event['last_verified_at'].replace('Z', '+00:00')).timestamp())
        key = hashlib.sha256(event['event_id'].encode()).hexdigest()[:16]
        lines.append(f'{key},{event["event_type"]},{int(when.timestamp())},{verified},{int(event["trading_allowed"])}')
    return '\n'.join(lines) + '\n'


def read_reports(now, include_audit=True):
    reports = []
    for target, folder, _ in terminal_targets():
        path = folder / 'macro-news-status.json'
        try:
            if path.is_symlink() or path.stat().st_size > 16384 or now.timestamp() - path.stat().st_mtime > 20:
                continue
            report = json.loads(path.read_text())
            if not isinstance(report, dict) or report.get('schema') != 1:
                continue
            connection_id = None
            if target.startswith('slot-'):
                state = json.loads((LABS_STATE_ROOT / (target + '.json')).read_text())
                heartbeat = json.loads((folder / 'galaxy-labs-heartbeat.json').read_text())
                if (state.get('removed') or str(report.get('login')) != state.get('login') or
                    str(heartbeat.get('login')) != state.get('login') or
                    heartbeat.get('commandVersion') != state.get('version')):
                    continue
                connection_id = state.get('id')
            if connection_id:
                if heartbeat.get('server')!=state.get('server','Deriv-Demo') or heartbeat.get('symbol')!=state.get('symbol','XAUUSD'):
                    continue
                report['server']=heartbeat['server'];report['symbol']=heartbeat['symbol']
            # Never expose broker login, credentials, directories or controller leases.
            identity = hashlib.sha256(f"{report.get('mode')}:{report.get('login')}".encode()).hexdigest()
            report = {key: report.get(key) for key in ('asOf', 'mode', 'state', 'reason', 'brokerOffset', 'ask', 'bid', 'quoteTime', 'entry', 'ticket', 'eventKey', 'releaseUtc', 'traditionalBlocked', 'simulation', 'retcode', 'policy', 'account', 'capitalProtection', 'tradeControl','server','symbol')}
            report['identityKey'] = identity
            report['target'] = target
            report['connectionId'] = connection_id
            audit_path = folder / 'macro-news-audit.csv'
            report['audit'] = []
            if include_audit and audit_path.is_file() and not audit_path.is_symlink() and audit_path.stat().st_size < 20_000_000:
                with audit_path.open(encoding='utf-8-sig') as source:
                    for row in deque(csv.reader(source), maxlen=20):
                        if len(row) == 13 and row[0].isdigit():
                            if connection_id and int(row[0]) < datetime.fromisoformat(state['createdAt'].replace('Z','+00:00')).timestamp():
                                continue
                            report['audit'].append(dict(at=int(row[0]), eventKey=row[1], releaseUtc=int(row[2]),
                                state=row[3], reason=row[4], bid=float(row[5]), ask=float(row[6]), spread=float(row[7]),
                                quoteTime=int(row[8]), entry=float(row[9]), ticket=row[10], retcode=int(row[11]), brokerOffset=int(row[12])))
            reports.append(report)
        except (OSError, ValueError):
            continue
    return reports


def publish(store, now, reports):
    endpoint = os.environ.get('GALAXY_MACRO_ENDPOINT', '')
    token = os.environ.get('GALAXY_LABS_WORKER_TOKEN', '')
    if not endpoint or not token:
        return
    events = [e for e in store.events() if iso(now - timedelta(days=7)) < e['scheduled_at_utc'] < iso(now + timedelta(days=400))]
    payload = {'action': 'sync', 'asOf': iso(now), 'events': events, 'reports': reports}
    headers = {'Content-Type': 'application/json', 'x-galaxy-labs-worker': token}
    if os.environ.get('SUPABASE_ANON_KEY'):
        headers['apikey'] = os.environ['SUPABASE_ANON_KEY']
    request = urllib.request.Request(endpoint, data=json.dumps(payload).encode(), headers=headers, method='POST')
    with urllib.request.urlopen(request, timeout=10) as response:
        if response.status != 200:
            raise ValueError('PUBLISH_FAILED')
        result = json.loads(response.read(131073))
    deliver_trade_controls(result.get('controls', []), datetime.now(UTC))


def deliver_trade_controls(controls, now):
    if not isinstance(controls, list) or len(controls) > 14:
        raise ValueError('INVALID_CONTROLS')
    targets = {target: (folder, user) for target, folder, user in terminal_targets()}
    for control in controls:
        if not isinstance(control, dict):
            continue
        target, scope = control.get('target'), control.get('scope')
        if target not in targets or not isinstance(scope, str) or not re.fullmatch(r'[a-z0-9-]{1,64}', scope):
            continue
        folder, user = targets[target]
        try:
            path = folder / 'macro-news-status.json'
            if path.is_symlink() or path.stat().st_size > 16384 or not -2 <= now.timestamp() - path.stat().st_mtime <= 20:
                continue
            current = json.loads(path.read_text())
            login, mode = current.get('login'), current.get('mode')
            if not isinstance(login, str) or not re.fullmatch(r'[1-9][0-9]{0,17}', login) or type(mode) is not int or mode not in (0, 2):
                continue
            if target in ('owner-demo', 'owner-real') and mode != (0 if target == 'owner-demo' else 2):
                continue
            identity = hashlib.sha256(f'{mode}:{login}'.encode()).hexdigest()
            if control.get('identityKey') != identity:
                continue
            if target.startswith('slot-'):
                state = json.loads((LABS_STATE_ROOT / (target + '.json')).read_text())
                if state.get('removed') or state.get('id') != control.get('connectionId') or state.get('id') != scope or state.get('login') != login or ((current.get('tradeControl') or {}).get('version')==3 and (current.get('server')!=state.get('server') or current.get('symbol')!=state.get('symbol','XAUUSD'))):
                    continue
            elif scope != target:
                continue
            revision, hold, paused = control.get('revision'), control.get('holdBreakEven'), control.get('autoPaused', False)
            if type(revision) is not int or not 0 <= revision <= 9007199254740991 or type(hold) is not bool or type(paused) is not bool:
                continue
            request, position, ticket, expiry, action, cap = 'none', '0', '0', 0, 'CLOSE_PROFIT', 0
            command = control.get('command')
            if command is not None:
                action = command.get('action', 'CLOSE_PROFIT')
                if (command.get('identityKey') != identity or not re.fullmatch(r'[a-f0-9-]{36}', command.get('id', ''))
                        or action not in ('CLOSE_PROFIT','BUY','SELL','CLOSE','MODIFY','BE_ONE')
                        or type(command.get('expiresAt')) is not int or not now.timestamp() <= command['expiresAt'] <= now.timestamp() + 60):
                    continue
                request, expiry = command['id'], command['expiresAt']
                if action in ('CLOSE_PROFIT','CLOSE','MODIFY','BE_ONE'):
                    if not re.fullmatch(r'[1-9][0-9]{0,19}', command.get('positionId', '')) or not re.fullmatch(r'[1-9][0-9]{0,19}', command.get('ticket', '')):
                        continue
                    position, ticket = command['positionId'], command['ticket']
                else:
                    cap = command.get('lotCap')
                    if type(cap) not in (int, float) or not 0 < cap <= 1000000 or (current.get('tradeControl') or {}).get('version') not in (2,3):
                        continue
            version = (current.get('tradeControl') or {}).get('version',1)
            content = f'{version},{int(now.timestamp())},{login},{scope},{revision},{int(hold)},{request},{position},{ticket},{expiry}'
            if version in (2,3):
                content += f',{action},{cap:.8f},{int(paused)},{mode}'
            if version == 3:
                server,symbol=current.get('server'),current.get('symbol')
                if not isinstance(server,str) or not re.fullmatch(r'[A-Za-z][A-Za-z0-9 ._-]{2,79}',server) or not isinstance(symbol,str) or not re.fullmatch(r'(?:XAUUSD|GOLD)[A-Za-z0-9._-]{0,12}',symbol,re.I):continue
                distances=[]
                for key in ('slDistance','tpDistance','trailingDistance'):
                    number=command.get(key) if command else None
                    number=-1 if number is None else number
                    if type(number) not in (int,float) or not math.isfinite(number) or number < -1 or number > 10000:raise ValueError('INVALID_DISTANCE')
                    distances.append(number)
                content+=f',{server},{symbol},'+','.join(f'{number:.8f}' for number in distances)
            content += '\n'
            atomic(folder / 'galaxy-trade-control.csv', content, user)
        except (OSError, ValueError, KeyError, TypeError):
            continue


def maintain_owner_upgrade(now):
    """A root-created marker pauses only owner-demo entries; native evidence gates replacement."""
    marker = ROOT / 'owner-demo-upgrade.json'
    if not marker.exists():
        return
    try:
        plan = json.loads(marker.read_text())
        source, target = OWNER_UPGRADE_SOURCE, OWNER_UPGRADE_TARGET
        folder = target.parents[2] / 'Files'
        if not re.fullmatch(r'[a-f0-9]{64}', plan.get('sha256', '')) or hashlib.sha256(source.read_bytes()).hexdigest() != plan['sha256']:
            return
        if plan.get('phase') != 'flat-authorized':
            probe_path, status_path = folder / 'galaxy-runtime-probe.json', folder / 'macro-news-status.json'
            if any(p.is_symlink() or not -2 <= now.timestamp()-p.stat().st_mtime <= 4 for p in (probe_path, status_path)):
                return
            probe, status = json.loads(probe_path.read_text()), json.loads(status_path.read_text())
            if (probe.get('schema') != 1 or probe.get('connected') is not True or probe.get('login') != status.get('login')
                    or status.get('mode') != 0 or status.get('traditionalBlocked') is not True
                    or type(probe.get('positions')) is not int or probe['positions'] != 0
                    or type(probe.get('orders')) is not int or probe['orders'] != 0):
                return
            plan['phase'] = 'flat-authorized'
            atomic(marker, json.dumps(plan), 'root')
        subprocess.run(['systemctl','stop','mt5-terminal@demo.service'], check=True, timeout=30)
        stat = target.stat()
        temporary = target.with_name(target.name+'.upgrade-tmp')
        temporary.write_bytes(source.read_bytes());os.chown(temporary,stat.st_uid,stat.st_gid);os.chmod(temporary,stat.st_mode)
        os.replace(temporary,target)
        # Release only the upgrade pause; preserve a separately requested emergency stop.
        feed_path = folder / 'macro-news-calendar.csv'
        lines = feed_path.read_text().splitlines();header=lines[0].split(',')
        header[4] = str(int((ROOT/'EMERGENCY_STOP').exists()));header[1]=str(int(now.timestamp()))
        atomic(feed_path, ','.join(header)+'\n'+'\n'.join(lines[1:])+'\n', 'mt5-demo')
        subprocess.run(['systemctl','start','mt5-terminal@demo.service'], check=True, timeout=30)
        marker.unlink()
        print('Owner demo binary updated after native flat/entry-disabled confirmation.', flush=True)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        print('Owner binary upgrade awaiting safe retry.', flush=True)


def trade_control_cycle():
    """One bounded bulk exchange; independent of official-calendar download latency."""
    endpoint, token = os.environ.get('GALAXY_MACRO_ENDPOINT', ''), os.environ.get('GALAXY_LABS_WORKER_TOKEN', '')
    if not endpoint or not token:
        return False
    now = datetime.now(UTC)
    payload = {'action': 'trade-sync', 'asOf': iso(now), 'events': [], 'reports': read_reports(now, include_audit=False)}
    request = urllib.request.Request(endpoint, data=json.dumps(payload).encode(), method='POST', headers={
        'Content-Type': 'application/json', 'x-galaxy-labs-worker': token, 'apikey': os.environ.get('SUPABASE_ANON_KEY', '')})
    with urllib.request.urlopen(request, timeout=5) as response:
        if response.status != 200:
            raise ValueError('CONTROL_UNAVAILABLE')
        result = json.loads(response.read(131073))
    deliver_trade_controls(result.get('controls', []), datetime.now(UTC))
    return result.get('hot') is True


def trade_control_loop():
    while True:
        started = time.monotonic()
        try:
            hot = trade_control_cycle()
        except Exception:
            hot = False  # No resend: a command's durable EA claim is the execution authority.
        time.sleep(max(.1, (.35 if hot else 3) - (time.monotonic() - started)))


def main():
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    store = Store(ROOT / 'calendar.sqlite3')
    threading.Thread(target=trade_control_loop, name='galaxy-trade-control', daemon=True).start()
    next_sync = next_publish = next_ntp = 0
    synchronized = False
    while True:
        now = datetime.now(UTC)
        if time.monotonic() >= next_sync:
            errors = synchronize(store, now)
            next_sync = time.monotonic() + (120 if errors else next_sync_delay(store.events(), now))
        if time.monotonic() >= next_ntp:
            synchronized = ntp_ok()
            next_ntp = time.monotonic() + 30
        emergency = (ROOT / 'EMERGENCY_STOP').exists()
        content = feed(store.events(), now, synchronized, emergency)
        for _, folder, user in terminal_targets():
            if folder.is_dir():
                try:
                    target_content = content
                    if user == 'mt5-demo' and (ROOT/'owner-demo-upgrade.json').exists():
                        lines = content.splitlines();header = lines[0].split(',');header[4]='1'
                        target_content = ','.join(header)+'\n'+'\n'.join(lines[1:])+'\n'
                    atomic(folder / 'macro-news-calendar.csv', target_content, user)
                except (OSError, ValueError, KeyError):
                    print('Local calendar target unavailable', flush=True)
        maintain_owner_upgrade(now)
        if time.monotonic() >= next_publish:
            try:
                publish(store, now, read_reports(now))
            except Exception:
                print('Macro publication unavailable; private local calendar retained', flush=True)
            next_publish = time.monotonic() + 15
        time.sleep(2)


if __name__ == '__main__':
    main()
