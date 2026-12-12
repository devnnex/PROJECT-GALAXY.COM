#!/usr/bin/python3
"""Isolated account runtime controller. No inbound listener or credential logging."""
import base64
import configparser
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone, timedelta
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
import uuid
from strategy_transport import strategy_settings,build_control,model_wire,sanitize_events
from worker_batch import BatchingAPI

ACCOUNT_TYPES = {'demo':('Deriv-Demo',0),'real':('DerivSVG-Server',2)}
MAX_SLOTS = 12
OWNER_LOGINS = set(filter(None,os.environ.get('GALAXY_LABS_PROTECTED_LOGINS','').split(',')))
try:
    PROTECTED_CONNECTIONS = json.loads(os.environ.get('GALAXY_LABS_PROTECTED_CONNECTIONS','{}'))
except ValueError:
    PROTECTED_CONNECTIONS = {}
FLAGS = ('initialized','connected','terminalTradeAllowed','mqlTradeAllowed',
         'accountTradeAllowed','accountExpertAllowed')
HEARTBEAT_FIELDS = FLAGS+('login','server','mode','symbol','period','entryEnabled',
                         'commandVersion','positions','orders','lotControlVersion','lotSize','lotSizeValid','volumeMin','volumeMax','volumeStep',
                         'riskPolicyVersion','realUsdRiskPolicy','accountCurrency','realCapitalReady',
                         'realMinimumCapital','realReferenceLot','realReferenceMoveUSD',
                         'strategyControlVersion','activeStrategyId','activeStrategyRevision','strategyStatus','strategySignal','strategyLearning')
ANALYTICS_MONEY = ('netProfit','grossProfit','grossLoss','commission','swap','fees')
ANALYTICS_COUNTS = ('closedTrades','winningTrades','losingTrades','breakevenTrades')


class Rejected(Exception):
    """Only public message codes may leave the runtime controller."""


def analytics_since(job):
    value=job.get('createdAt')
    if not isinstance(value,str) or not re.fullmatch(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|\+00:00)',value):
        raise Rejected('WORKER_ERROR')
    try:
        result=int(datetime.fromisoformat(value.replace('Z','+00:00')).timestamp())
        if result<=0: raise ValueError()
        return result
    except (ValueError,OverflowError,OSError):
        raise Rejected('WORKER_ERROR') from None


def expiration(job):
    value=job.get('expiresAt')
    if 'expiresAt' not in job: raise Rejected('WORKER_ERROR')
    if value is None: return None
    if not isinstance(value,str) or not re.fullmatch(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|\+00:00)',value):
        raise Rejected('WORKER_ERROR')
    try:
        parsed=datetime.fromisoformat(value.replace('Z','+00:00'))
        return parsed.timestamp()
    except (ValueError,OverflowError,OSError):
        raise Rejected('WORKER_ERROR') from None


def validate_job(job):
    if not isinstance(job,dict) or type(job.get('slot')) is not int or not 1<=job['slot']<=MAX_SLOTS:
        raise Rejected('WORKER_ERROR')
    for name in ('id','leaseToken'):
        try:
            if str(uuid.UUID(job[name])) != job[name]: raise ValueError()
        except (ValueError,TypeError,KeyError,AttributeError):
            raise Rejected('WORKER_ERROR') from None
    login=job.get('login')
    if not isinstance(login,str) or not re.fullmatch(r'[1-9][0-9]{0,17}',login):
        raise Rejected('IDENTITY_MISMATCH')
    if login in OWNER_LOGINS:
        binding=PROTECTED_CONNECTIONS.get(login) if isinstance(PROTECTED_CONNECTIONS,dict) else None
        if (not isinstance(binding,dict) or any(binding.get(key)!=job.get(key) for key in ('id','server','accountType'))):
            raise Rejected('IDENTITY_MISMATCH')
    if not isinstance(job.get('accountType'),str) or job['accountType'] not in ACCOUNT_TYPES:
        raise Rejected('ACCOUNT_TYPE_MISMATCH')
    broker=job.get('broker','deriv')
    if broker not in ('deriv','eightcap','ftmo','fundingpips','vantage','other'): raise Rejected('IDENTITY_MISMATCH')
    server=job.get('server');symbol=job.get('symbol','XAUUSD')
    if not isinstance(server,str) or not re.fullmatch(r'[A-Za-z][A-Za-z0-9 ._-]{2,79}',server): raise Rejected('IDENTITY_MISMATCH')
    if not isinstance(symbol,str) or not re.fullmatch(r'(?:XAUUSD|GOLD)[A-Za-z0-9._-]{0,12}',symbol,re.I): raise Rejected('SYMBOL_UNAVAILABLE')
    if broker=='deriv' and server!=ACCOUNT_TYPES[job['accountType']][0]:
        raise Rejected('IDENTITY_MISMATCH')
    expiration(job)
    analytics_since(job)
    if job.get('desiredState') not in ('active','paused','disconnected'):
        raise Rejected('WORKER_ERROR')
    if type(job.get('version')) is not int or not 1<=job['version']<=9007199254740991:
        raise Rejected('WORKER_ERROR')
    if type(job.get('credentialsRevision',1)) is not int or not 1<=job.get('credentialsRevision',1)<=2147483647:
        raise Rejected('WORKER_ERROR')
    lot=job.get('lotSize')
    if lot is not None and (type(lot) not in (int,float) or not math.isfinite(lot) or not 0<lot<=1000000 or abs(lot*1e8-round(lot*1e8))>0.000001):
        raise Rejected('LOT_SIZE_INVALID')
    if job['desiredState']!='disconnected' and not isinstance(job.get('encryptedPassword'),str):
        raise Rejected('AUTH_FAILED')
    try:strategy_settings(job)
    except ValueError:raise Rejected('WORKER_ERROR') from None
    return job


def atomic_write(path,value,owner=None,encoding='utf-8'):
    path=Path(path)
    path.parent.mkdir(parents=True,exist_ok=True,mode=0o700)
    if path.is_symlink(): raise Rejected('WORKER_ERROR')
    descriptor,temporary=tempfile.mkstemp(prefix='.labs-',dir=path.parent)
    try:
        options={} if isinstance(value,bytes) else dict(encoding=encoding,newline='')
        with os.fdopen(descriptor,'wb' if isinstance(value,bytes) else 'w',**options) as stream:
            stream.write(value)
            stream.flush()
            os.fsync(stream.fileno())
        if owner is not None: os.chown(temporary,*owner)
        os.replace(temporary,path)
        directory_fd=os.open(path.parent,os.O_RDONLY|os.O_DIRECTORY)
        try: os.fsync(directory_fd)
        finally: os.close(directory_fd)
    finally:
        if os.path.exists(temporary): os.unlink(temporary)


def read_json(path,max_bytes=16384):
    if path.is_symlink() or path.stat().st_size>max_bytes: raise Rejected('WORKER_ERROR')
    return json.loads(path.read_text(encoding='utf-8-sig'))


def service_run(args):
    subprocess.run(args,check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=90)


def owner(slot):
    import pwd
    account=pwd.getpwnam('galaxy-lab-'+str(slot))
    return account.pw_uid,account.pw_gid


def resource_admission(memory_path='/proc/meminfo',load_reader=os.getloadavg,
                       cpu_reader=os.cpu_count,min_available_mb=1280,max_load_per_cpu=1.25):
    """Reserve startup headroom; never terminate or pause an existing account."""
    try:
        memory=Path(memory_path).read_text(encoding='ascii')
        available=re.search(r'^MemAvailable:\s+(\d+)\s+kB$',memory,re.MULTILINE)
        load=load_reader()[0]
        cpus=cpu_reader()
        return (available is not None and int(available.group(1))>=min_available_mb*1024
                and isinstance(cpus,int) and cpus>0 and math.isfinite(load)
                and 0<=load<=cpus*max_load_per_cpu)
    except (OSError,ValueError,TypeError,IndexError):
        return False


def terminal_active(slot):
    if type(slot) is not int or not 1<=slot<=MAX_SLOTS: return False
    try:
        return subprocess.run(['systemctl','is-active','--quiet',f'galaxy-labs-terminal@{slot}.service'],
                              stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=5).returncode==0
    except (OSError,subprocess.TimeoutExpired):
        return False


class Runtime:
    def __init__(self,root='/srv/apps/galaxy-labs',state_root='/var/lib/galaxy-labs',
                 runner=service_run,decrypt=None,clock=time.time,owner_resolver=owner,analytics_sender=None,
                 startup_admission=None,active_probe=None,binary_template=None,binary_admission=None,binary_release_manifest=None):
        self.root=Path(root)
        self.state_root=Path(state_root)
        self.runner=runner
        self.decrypt=decrypt
        self.clock=clock
        self.owner_resolver=owner_resolver
        self.analytics_sender=analytics_sender
        self.startup_admission=startup_admission
        self.active_probe=active_probe
        self.startup_lock=threading.Lock()
        self.binary_template=Path(binary_template) if binary_template is not None else None
        self.binary_admission=binary_admission
        self.binary_release_manifest=Path(binary_release_manifest) if binary_release_manifest is not None else None

    def binary_release(self,job):
        if self.binary_template is None: return None
        source=self.binary_template
        if source.is_symlink() or not source.is_file() or not 1024<=source.stat().st_size<=4194304: raise Rejected('WORKER_ERROR')
        data=source.read_bytes()
        folder,_=self.paths(job['slot'])
        target=folder/'terminal/MQL5/Experts/Devnex/GalaxyLabs.ex5'
        if target.is_symlink() or target.resolve()!=folder.resolve()/'terminal/MQL5/Experts/Devnex/GalaxyLabs.ex5': raise Rejected('WORKER_ERROR')
        digest=hashlib.sha256(data).hexdigest()
        installed=hashlib.sha256(target.read_bytes()).hexdigest() if target.is_file() and target.stat().st_size<=4194304 else None
        return data,target,digest,installed

    def maintain_binary(self,job,state,heartbeat):
        release=self.binary_release(job)
        if release is None: return None
        data,target,digest,installed=release
        if self.binary_release_manifest is not None and self.binary_release_manifest.exists() and not state.get('upgradeAuthorizedHash'):
            manifest=read_json(self.binary_release_manifest,max_bytes=4096)
            if (not isinstance(manifest,dict) or not isinstance(manifest.get('sha256'),str)
                    or not re.fullmatch(r'[0-9a-f]{64}',manifest['sha256']) or not isinstance(manifest.get('accountTypes'),list)
                    or not manifest['accountTypes'] or any(kind not in ACCOUNT_TYPES for kind in manifest['accountTypes'])):
                raise Rejected('WORKER_ERROR')
            if manifest['sha256']==digest and job['accountType'] not in manifest['accountTypes']: return None
        if digest==installed and not state.get('upgradeAuthorizedHash'): return None
        self.command(job,False)
        if state.get('upgradeAuthorizedHash')!=digest:
            if state.get('entriesEverEnabled') or state.get('heartbeatSeen'):
                if heartbeat is None or self.heartbeat_error(job,heartbeat):
                    return self.report(job,'reconnecting','CONNECTION_LOST')
                if (heartbeat.get('commandVersion')!=job['version'] or heartbeat.get('entryEnabled') is not False
                        or heartbeat['positions'] or heartbeat['orders']):
                    return self.report(job,'provisioning','UPDATING_BOT',heartbeat)
                if not self.publish_analytics(job,heartbeat,force=True):
                    return self.report(job,'provisioning','UPDATING_BOT',heartbeat)
                if self.analytics_sender is not None: state.update(read_json(self.state_path(job['slot'])))
            elif heartbeat is not None:
                # A newly observed account must pass the same exposure checks next poll.
                state['heartbeatSeen']=True;self.save(job['slot'],state)
                return self.report(job,'provisioning','UPDATING_BOT',heartbeat)
        if not self.startup_lock.acquire(blocking=False): return self.report(job,'provisioning','UPDATING_BOT',heartbeat)
        try:
            if self.binary_admission is not None and not self.binary_admission():
                return self.report(job,'provisioning','UPDATING_BOT',heartbeat)
            # Durable flat/disabled authorization survives a controller crash mid-install.
            state['upgradeAuthorizedHash']=digest;self.save(job['slot'],state)
            self.runner(['systemctl','stop',f"galaxy-labs-terminal@{job['slot']}.service"])
            atomic_write(target,data,self.owner_resolver(job['slot']))
            _,files=self.paths(job['slot'])
            (files/'galaxy-labs-heartbeat.json').unlink(missing_ok=True)
            state['startedAt']=self.clock();self.save(job['slot'],state)
            self.runner(['systemctl','start',f"galaxy-labs-terminal@{job['slot']}.service"])
            state.pop('upgradeAuthorizedHash',None);state['binaryHash']=digest;self.save(job['slot'],state)
            return self.report(job,'provisioning','UPDATING_BOT')
        finally:
            self.startup_lock.release()

    def state_path(self,slot):
        return self.state_root/('slot-'+str(slot)+'.json')

    def paths(self,slot):
        if type(slot) is not int or not 1<=slot<=MAX_SLOTS: raise Rejected('WORKER_ERROR')
        folder=self.root/('slot-'+str(slot))
        if folder.resolve()!=self.root.resolve()/folder.name: raise Rejected('WORKER_ERROR')
        return folder,folder/'terminal/MQL5/Files'

    def save(self,slot,state):
        atomic_write(self.state_path(slot),json.dumps(state,separators=(',',':')))

    def command(self,job,enabled):
        _,files=self.paths(job['slot'])
        now=self.clock()
        deadline=expiration(job)
        enabled=enabled and (deadline is None or now<deadline)
        valid_until=int(min(now+60,deadline)) if enabled and deadline is not None else int(now)+60
        self.strategy_command(job)
        # Disabled commands must remain readable after expiry so pause/disconnect
        # can acknowledge a newer command version while stop management continues.
        atomic_write(files/'galaxy-labs-control.csv',
                     f"{job['version']},{1 if enabled else 0},{valid_until},{format(job['lotSize'],'.8f') if job.get('lotSize') is not None else 'auto'}\n",
                     self.owner_resolver(job['slot']))

    def strategy_command(self,job):
        """Publish bounded numeric policy before its fresh identity-bound selection."""
        _,files=self.paths(job['slot']);account_owner=self.owner_resolver(job['slot'])
        strategy,_=strategy_settings(job);artifact=job.get('strategyModel')
        model_path=files/'galaxy-strategy-model.csv'
        history_path=self.state_root/f"slot-{job['slot']}-strategy-models.json"
        try:state=read_json(history_path)
        except FileNotFoundError:state={}
        history=state.get('models',{}) if state.get('id')==job['id'] else {}
        if not isinstance(history,dict):history={}
        if artifact is not None and strategy!='ranges':
            try:
                wire=model_wire(artifact,strategy)
                atomic_write(model_path,wire,account_owner)
                if history.get(strategy)!=artifact['version']:
                    history[strategy]=artifact['version']
                    atomic_write(history_path,json.dumps({'id':job['id'],'models':history},separators=(',',':')))
            except (ValueError,TypeError,KeyError):atomic_write(model_path,'INVALID\n',account_owner)
        elif strategy!='ranges' and history.get(strategy):
            # Losing an already validated artifact cannot silently downgrade to technical-only entries.
            atomic_write(model_path,'INVALID\n',account_owner)
        else:
            if model_path.is_symlink():raise Rejected('WORKER_ERROR')
            model_path.unlink(missing_ok=True)
        atomic_write(files/'galaxy-strategy-control.csv',build_control(job,self.clock()),account_owner)

    def publish_strategy_samples(self,job,heartbeat,sender):
        if not isinstance(heartbeat,dict) or self.heartbeat_error(job,heartbeat):return False
        _,files=self.paths(job['slot']);path=files/'galaxy-strategy-observations.json'
        try:
            if not -2<=self.clock()-path.stat().st_mtime<=90:return False
            source=read_json(path,131072)
            if not isinstance(source,dict) or type(source.get('schema')) is not int or source['schema']!=1:return False
            if any(source.get(key)!=heartbeat.get(key) for key in ('login','mode','server','symbol','commandVersion')):return False
            events=sanitize_events(source.get('events'))
            if not events:return True
            digest=hashlib.sha256(json.dumps(events,sort_keys=True,separators=(',',':'),allow_nan=False).encode()).hexdigest()
            state=read_json(self.state_path(job['slot']))
            if state.get('id')!=job['id']:return False
            if state.get('strategyObservationsDigest')==digest:return True
            result=sender(dict(action='worker-strategy-samples',id=job['id'],version=job['version'],leaseToken=job['leaseToken'],samples=events))
            if not isinstance(result,dict) or result.get('accepted') is not True:return False
            state['strategyObservationsDigest']=digest;self.save(job['slot'],state);return True
        except (OSError,ValueError,TypeError,KeyError,Rejected):return False

    def report(self,job,status,code,heartbeat=None,**extra):
        result=dict(action='worker-report',id=job['id'],version=job['version'],leaseToken=job['leaseToken'],
                    status=status,messageCode=code,**extra)
        if heartbeat is not None: result['heartbeat']=heartbeat
        return result

    def removed_heartbeat(self,job):
        return dict(login=job['login'],server=job['server'],mode=ACCOUNT_TYPES[job['accountType']][1],symbol=job.get('symbol','XAUUSD'),period=5,
                    initialized=False,connected=False,terminalTradeAllowed=False,mqlTradeAllowed=False,
                    accountTradeAllowed=False,accountExpertAllowed=False,entryEnabled=False,
                    commandVersion=job['version'],positions=0,orders=0)

    def heartbeat(self,job):
        _,files=self.paths(job['slot'])
        path=files/'galaxy-labs-heartbeat.json'
        try:
            if not 0<=self.clock()-path.stat().st_mtime<15: return None
            value=read_json(path)
            if not isinstance(value,dict): return None
            for key in ('positions','orders'):
                if type(value.get(key)) is not int or value[key]<0: return None
            if type(value.get('commandVersion')) is not int: return None
            return {key:value[key] for key in HEARTBEAT_FIELDS if key in value}
        except (OSError,ValueError,Rejected):
            return None

    def heartbeat_error(self,job,heartbeat):
        if type(heartbeat.get('mode')) is not int or heartbeat['mode']!=ACCOUNT_TYPES[job['accountType']][1]:
            return 'ACCOUNT_TYPE_MISMATCH'
        if (heartbeat.get('login')!=job['login'] or heartbeat.get('server')!=job['server'] or
            heartbeat.get('symbol')!=job.get('symbol','XAUUSD') or type(heartbeat.get('period')) is not int or heartbeat['period']!=5):
            return 'IDENTITY_MISMATCH'
        if heartbeat.get('connected') is not True: return 'CONNECTION_LOST'
        if heartbeat.get('initialized') is not True: return 'INITIALIZATION_FAILED'
        if any(heartbeat.get(name) is not True for name in FLAGS[2:]): return 'TRADING_NOT_ALLOWED'
        return None

    def startup_error(self,job,state):
        """Classify a proven broker rejection without returning or logging journal text."""
        started=state.get('startedAt')
        if (state.get('id')!=job.get('id') or type(started) not in (int,float)
                or not math.isfinite(started) or started<0):
            return None
        folder,_=self.paths(job['slot'])
        logs=folder/'terminal/logs'
        terminal=folder/'terminal'
        if terminal.is_symlink() or logs.is_symlink() or logs.resolve()!=terminal.resolve()/'logs': return None
        latest=None
        try:
            candidates=sorted(path for path in logs.glob('*.log')
                              if re.fullmatch(r'\d{8}\.log',path.name))[-2:]
            login=re.compile(r'(?<!\d)'+re.escape(job['login'])+r'(?!\d)')
            server=re.compile(r'(?<![A-Za-z0-9_.-])'+re.escape(job['server'])+r'(?![A-Za-z0-9_.-])')
            for path in candidates:
                if path.is_symlink() or path.resolve().parent!=logs.resolve() or path.stat().st_mtime<started: continue
                with path.open('rb') as stream:
                    marker=stream.read(2)
                    stream.seek(0,os.SEEK_END)
                    offset=max(0,stream.tell()-131072)
                    stream.seek(offset)
                    raw=stream.read(131072)
                encoding='utf-16-le' if marker==b'\xff\xfe' else 'utf-16-be' if marker==b'\xfe\xff' else 'utf-8-sig'
                lines=raw.decode(encoding,errors='replace').splitlines()
                if offset: lines=lines[1:]
                for line in lines:
                    if not login.search(line) or not server.search(line): continue
                    stamp=re.search(r'\b(\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?)\b',line)
                    if stamp is None: continue
                    pattern='%Y%m%d %H:%M:%S.%f' if '.' in stamp.group(1) else '%Y%m%d %H:%M:%S'
                    try: observed=datetime.strptime(path.stem+' '+stamp.group(1),pattern).replace(tzinfo=timezone.utc).timestamp()
                    except ValueError: continue
                    if not started<=observed<=self.clock()+10: continue
                    rejected=(re.search(r'authorization\b.*\bfailed\b',line,re.I) is not None and
                              re.search(r'\binvalid (?:account|password|login)\b|\bwrong password\b',line,re.I) is not None)
                    authorized=re.search(r'\bauthorized on\b|\bauthorization\b.*\bsuccessful\b',line,re.I) is not None
                    if (rejected or authorized) and (latest is None or observed>=latest[0]):
                        latest=(observed,'AUTH_FAILED' if rejected else None)
        except (OSError,ValueError,KeyError,TypeError,OverflowError):
            return None
        return latest[1] if latest else None

    def analytics(self,job,heartbeat,require_flat=False):
        """Read only a recent snapshot bound to this connection and its current proof."""
        if not heartbeat or self.heartbeat_error(job,heartbeat) or heartbeat.get('commandVersion')!=job['version']:
            return None
        _,files=self.paths(job['slot'])
        try:
            path=files/'galaxy-labs-analytics.json'
            if not 0<=self.clock()-path.stat().st_mtime<=90: return None
            source=read_json(path,131072)
            if not isinstance(source,dict) or any(source.get(key)!=heartbeat.get(key) for key in ('login','server','mode','symbol','period','commandVersion')):
                return None
            if any(type(source.get(key)) is not int for key in ('mode','period','commandVersion')): return None
            if require_flat and any(type(source.get(key)) is not int or source[key]!=0 for key in ('positions','orders')): return None
            value=source.get('analytics')
            if not isinstance(value,dict) or type(value.get('schemaVersion')) is not int or value.get('schemaVersion') not in (1,2) or value.get('dayBasis')!='broker': return None
            for key in ('asOf','since','currencyDigits','serverUtcOffsetSeconds','excludedMixedPositions'):
                if type(value.get(key)) is not int: return None
            if not self.clock()-90<=value['asOf']<=self.clock()+10 or value['since']!=analytics_since(job): return None
            if not 0<=value['currencyDigits']<=8 or not -64800<=value['serverUtcOffsetSeconds']<=64800 or not 0<=value['excludedMixedPositions']<=10000000: return None
            if not isinstance(value.get('currency'),str) or not re.fullmatch(r'[A-Z][A-Z0-9]{2,7}',value['currency']): return None
            def amounts(row,extra=()):
                if any(type(row.get(key)) not in (int,float) or not math.isfinite(row[key]) or abs(row[key])>1e12 for key in ANALYTICS_MONEY+extra): return False
                if row['grossProfit']<0 or row['grossLoss']<0: return False
                if abs(row['netProfit']-(row['grossProfit']-row['grossLoss']+row['commission']+row['swap']+row['fees']))>0.00001: return False
                if any(type(row.get(key)) is not int or not 0<=row[key]<=10000000 for key in ANALYTICS_COUNTS): return False
                return row['closedTrades']==row['winningTrades']+row['losingTrades']+row['breakevenTrades']
            if not amounts(value,('balance','equity','floatingBot')): return None
            daily=value.get('daily')
            if not isinstance(daily,list) or len(daily)>92: return None
            seen=set()
            broker_day=datetime.fromtimestamp(value['asOf']+value['serverUtcOffsetSeconds'],timezone.utc).date()
            for row in daily:
                if not isinstance(row,dict) or not amounts(row) or not isinstance(row.get('date'),str): return None
                parsed=datetime.strptime(row['date'],'%Y-%m-%d').date()
                if parsed.isoformat()!=row['date'] or row['date'] in seen or not broker_day-timedelta(days=91)<=parsed<=broker_day: return None
                seen.add(row['date'])
            fields=('schemaVersion','asOf','since','currency','currencyDigits','dayBasis','serverUtcOffsetSeconds',
                    'excludedMixedPositions','balance','equity','floatingBot')+ANALYTICS_MONEY+ANALYTICS_COUNTS
            return {**{key:value[key] for key in fields},'daily':[{key:row[key] for key in ('date',)+ANALYTICS_MONEY+ANALYTICS_COUNTS} for row in daily]}
        except (OSError,ValueError,KeyError,TypeError,OverflowError,Rejected):
            return None

    def publish_analytics(self,job,heartbeat,force=False):
        # Analytics failures never grant entries or stop an otherwise running EA.
        # During removal, a final accepted snapshot is required before erasing it.
        if self.analytics_sender is None: return True
        value=self.analytics(job,heartbeat,require_flat=force)
        if value is None: return False
        state=read_json(self.state_path(job['slot']))
        if state.get('id')!=job['id']: return False
        if not force and state.get('lastAnalyticsAsOf',0)>=value['asOf']: return True
        result=self.analytics_sender(dict(action='worker-analytics',id=job['id'],version=job['version'],
                                         leaseToken=job['leaseToken'],heartbeat=heartbeat,analytics=value))
        if not isinstance(result,dict) or result.get('accepted') is not True: return False
        state['lastAnalyticsAsOf']=value['asOf']
        self.save(job['slot'],state)
        return True

    def initialize(self,job):
        folder,files=self.paths(job['slot'])
        password=self.decrypt(job['encryptedPassword'])
        if not isinstance(password,str) or not password or len(password.encode('utf-8'))>256 or any(ord(c)<32 for c in password):
            raise Rejected('AUTH_FAILED')
        account_owner=self.owner_resolver(job['slot'])
        release=self.binary_release(job)
        if release is not None:
            data,target,_,_=release
            atomic_write(target,data,account_owner)
        (folder/'terminal').mkdir(parents=True,exist_ok=True,mode=0o700)
        state=dict(id=job['id'],login=job['login'],version=job['version'],entriesEverEnabled=False,
                   accountType=job['accountType'],server=job['server'],symbol=job.get('symbol','XAUUSD'),broker=job.get('broker','deriv'),
                   createdAt=job['createdAt'],credentialsRevision=job.get('credentialsRevision',1),
                   desiredState=job['desiredState'],started=False,removed=False,startedAt=self.clock())
        self.save(job['slot'],state)
        files.mkdir(parents=True,exist_ok=True,mode=0o700)
        presets=folder/'terminal/MQL5/Presets'
        presets.mkdir(parents=True,exist_ok=True,mode=0o700)
        if account_owner is not None:
            os.chown(files,*account_owner)
            os.chown(presets,*account_owner)
        (files/'galaxy-labs-heartbeat.json').unlink(missing_ok=True)
        (files/'galaxy-labs-analytics.json').unlink(missing_ok=True)
        self.command(job,False)
        config=(f"[Common]\nLogin={job['login']}\nServer={job['server']}\nPassword={password}\nKeepPrivate=1\nNewsEnable=0\n"
                '[Charts]\nMaxBars=5000\nSaveDeleted=0\n'
                '[Experts]\nEnabled=1\nAllowLiveTrading=1\nAllowDllImport=0\nAccount=1\nProfile=1\n'
                f"[StartUp]\nExpert=Devnex\\GalaxyLabs\nSymbol={job.get('symbol','XAUUSD')}\nPeriod=M5\nExpertParameters=galaxy-labs.set\n")
        atomic_write(folder/'terminal/startup.ini',config,account_owner,encoding='utf-16')
        atomic_write(folder/'terminal/MQL5/Presets/galaxy-labs.set',
                     'LabsExpectedLogin='+job['login']+'\nLabsAccountMode='+str(ACCOUNT_TYPES[job['accountType']][1])+'\nLabsExpectedServer='+job['server']+'\nLabsExpectedSymbol='+job.get('symbol','XAUUSD')+'\nLabsAnalyticsSince='+str(analytics_since(job))+'\n',
                     account_owner,encoding='utf-16')
        del password,config
        self.runner(['systemctl','start','galaxy-labs-terminal@'+str(job['slot'])+'.service'])
        state['started']=True
        self.save(job['slot'],state)
        return state

    def start_when_ready(self,job,recover=False):
        # Serialize cold starts, while unrelated slot threads keep renewing entries.
        if not self.startup_lock.acquire(blocking=False):
            return self.report(job,'provisioning','RESOURCE_BUSY')
        try:
            # Type=simple returns before Wine finishes booting. Persisted startup
            # timestamps fence the next cold start until a valid heartbeat or 120s,
            # including recovery after this controller itself restarts.
            for slot in range(1,MAX_SLOTS+1):
                if slot==job['slot']: continue
                try: previous=read_json(self.state_path(slot))
                except FileNotFoundError: continue
                if previous.get('removed') or previous.get('teardownAuthorizedVersion'): continue
                previous_active=self.active_probe(slot) if self.active_probe is not None else None
                if (not recover and previous.get('started') and previous.get('entriesEverEnabled')
                        and previous_active is False):
                    return self.report(job,'provisioning','RESOURCE_BUSY')
                if recover and previous_active is False: continue
                started=previous.get('startedAt')
                if not isinstance(started,(int,float)) or self.clock()-started>=120: continue
                expected={**previous,'slot':slot}
                heartbeat=self.heartbeat(expected)
                if heartbeat is None or self.heartbeat_error(expected,heartbeat):
                    return self.report(job,'provisioning','RESOURCE_BUSY')
            if self.startup_admission is not None and not self.startup_admission():
                return self.report(job,'provisioning','RESOURCE_BUSY')
            if recover:
                state=read_json(self.state_path(job['slot']))
                if state.get('id')!=job['id']: raise Rejected('IDENTITY_MISMATCH')
                state['startedAt']=self.clock()
                self.save(job['slot'],state)
                _,files=self.paths(job['slot'])
                (files/'galaxy-labs-heartbeat.json').unlink(missing_ok=True)
                self.command(job,False)
                self.runner(['systemctl','start',f"galaxy-labs-terminal@{job['slot']}.service"])
            else:
                self.initialize(job)
            return self.report(job,'provisioning','PROVISIONING')
        finally:
            self.startup_lock.release()

    def disconnect(self,job,state,heartbeat):
        if not state.get('teardownAuthorizedVersion'):
            self.command(job,False)
            if state.get('entriesEverEnabled') or state.get('heartbeatSeen'):
                if heartbeat is None:
                    return self.report(job,'reconnecting','CONNECTION_LOST')
                error=self.heartbeat_error(job,heartbeat)
                if error: return self.report(job,'reconnecting',error,heartbeat)
                if heartbeat.get('entryEnabled') is not False or heartbeat.get('commandVersion')!=job['version']:
                    return self.report(job,'provisioning','DISCONNECTING',heartbeat)
            if heartbeat and (heartbeat['positions'] or heartbeat['orders']):
                return self.report(job,'provisioning','OPEN_POSITIONS',heartbeat)
            if (state.get('entriesEverEnabled') or state.get('heartbeatSeen')) and not self.publish_analytics(job,heartbeat,force=True):
                return self.report(job,'provisioning','DISCONNECTING',heartbeat)
            if self.analytics_sender is not None:
                state.update(read_json(self.state_path(job['slot'])))
            # Persist proof before stopping the process that produces that proof.
            # A crash during reset must resume teardown, never restart trading.
            state['teardownAuthorizedVersion']=job['version']
            self.save(job['slot'],state)
        self.runner(['systemctl','stop','galaxy-labs-terminal@'+str(job['slot'])+'.service'])
        self.runner(['/usr/local/libexec/galaxy-labs-reset',str(job['slot'])])
        state['removed']=True
        self.save(job['slot'],state)
        return self.report(job,'disconnected','REMOVAL_PENDING',
                           self.removed_heartbeat(job),credentialsRemoved=True)

    def process(self,job):
        validate_job(job)
        state_path=self.state_path(job['slot'])
        try: state=read_json(state_path)
        except FileNotFoundError: state=None
        if state and state.get('id')!=job['id']:
            if not state.get('removed'): raise Rejected('WORKER_ERROR')
            state=None
        if state:
            if (state.get('login')!=job['login'] or job['version']<state.get('version',0) or
                state.get('accountType','demo')!=job['accountType'] or
                state.get('server','Deriv-Demo')!=job['server'] or state.get('symbol','XAUUSD')!=job.get('symbol','XAUUSD') or state.get('createdAt',job['createdAt'])!=job['createdAt']):
                raise Rejected('IDENTITY_MISMATCH')
            if state.get('removed'):
                if job['desiredState']!='disconnected': raise Rejected('WORKER_ERROR')
                return self.report(job,'disconnected','REMOVAL_PENDING',self.removed_heartbeat(job),credentialsRemoved=True)
            if state.get('teardownAuthorizedVersion') and job['desiredState']!='disconnected':
                raise Rejected('REMOVAL_PENDING')
            revision=job.get('credentialsRevision',1)
            if revision<state.get('credentialsRevision',1): raise Rejected('IDENTITY_MISMATCH')
            if revision>state.get('credentialsRevision',1) and job['desiredState']!='disconnected':
                _,files=self.paths(job['slot'])
                if (state.get('entriesEverEnabled') or state.get('heartbeatSeen') or
                        (files/'galaxy-labs-heartbeat.json').exists() or
                        (files/'galaxy-labs-heartbeat.json').is_symlink()):
                    # A database revision never authorizes destroying observed activity.
                    raise Rejected('CREDENTIALS_LOCKED')
                if state.get('credentialsResetRevision')!=revision:
                    self.command(job,False)
                    self.runner(['systemctl','stop',f"galaxy-labs-terminal@{job['slot']}.service"])
                    self.runner(['/usr/local/libexec/galaxy-labs-reset',str(job['slot'])])
                    state['credentialsResetRevision']=revision
                    state['version']=job['version']
                    self.save(job['slot'],state)
                return self.start_when_ready(job)
            state.update(version=job['version'],desiredState=job['desiredState'])
            self.save(job['slot'],state)
        if state is None:
            folder,_=self.paths(job['slot'])
            if any(path.exists() for path in (folder/'terminal/startup.ini',folder/'wine',
                   folder/'terminal/MQL5/Files/galaxy-labs-heartbeat.json',
                   folder/'terminal/MQL5/Files/galaxy-labs-control.csv')):
                # Root state loss must not turn an occupied runtime into a free slot.
                raise Rejected('REMOVAL_PENDING')
            if job['desiredState']=='disconnected':
                return self.report(job,'disconnected','REMOVAL_PENDING',self.removed_heartbeat(job),credentialsRemoved=True)
            return self.start_when_ready(job)
        if state.get('teardownAuthorizedVersion'):
            return self.disconnect(job,state,None)
        if state.get('upgradeAuthorizedHash'):
            updating=self.maintain_binary(job,state,None)
            if updating is not None: return updating
        heartbeat=self.heartbeat(job)
        if (job['desiredState']=='disconnected' and heartbeat is None
                and not state.get('entriesEverEnabled') and not state.get('heartbeatSeen')):
            return self.disconnect(job,state,None)
        if state.get('started'):
            if self.active_probe is not None and not self.active_probe(job['slot']):
                return self.start_when_ready(job,recover=True)
            if heartbeat is None:
                self.command(job,False)
            # systemctl start is idempotent: recover after reboot without restarting
            # a running terminal or rewriting the account's private login settings.
            self.runner(['systemctl','start','galaxy-labs-terminal@'+str(job['slot'])+'.service'])
            heartbeat=self.heartbeat(job)
        if heartbeat is not None:
            # The first evidence may arrive during disconnect. Never later treat
            # that account as an unobserved failed login if its heartbeat is lost.
            state['heartbeatSeen']=True
            self.save(job['slot'],state)
        if job['desiredState']=='disconnected': return self.disconnect(job,state,heartbeat)
        updating=self.maintain_binary(job,state,heartbeat)
        if updating is not None: return updating
        if not state.get('started'):
            # Initialization was interrupted before startup; recreate private config, still disabled.
            return self.start_when_ready(job)
        if heartbeat is None:
            self.command(job,False)
            if not state.get('heartbeatSeen'):
                problem=self.startup_error(job,state)
                if problem: return self.report(job,'error',problem)
            elapsed=self.clock()-state.get('startedAt',self.clock())
            starting=elapsed<90 and not state.get('heartbeatSeen')
            if elapsed>=120 and not state.get('heartbeatSeen'):
                return self.report(job,'error','INITIALIZATION_FAILED')
            return self.report(job,'provisioning' if starting else 'reconnecting',
                               'PROVISIONING' if starting else 'CONNECTION_LOST')
        error=self.heartbeat_error(job,heartbeat)
        if error:
            self.command(job,False)
            status='reconnecting' if error=='CONNECTION_LOST' else 'error'
            return self.report(job,status,error,heartbeat)
        if job.get('strategyId','ranges')!='ranges' and (type(heartbeat.get('strategyControlVersion')) is not int or heartbeat['strategyControlVersion']!=1):
            self.command(job,False)
            return self.report(job,'provisioning','UPDATING_BOT',heartbeat)
        if heartbeat.get('lotControlVersion')==1:
            lot=job.get('lotSize')
            if heartbeat.get('commandVersion')!=job['version'] or heartbeat.get('lotSize')!=lot:
                self.command(job,False)
                return self.report(job,'provisioning','PROVISIONING',heartbeat)
            if heartbeat.get('lotSizeValid') is not True:
                self.command(job,False)
                return self.report(job,'error','LOT_SIZE_INVALID',heartbeat)
        elif job.get('lotSize') is not None:
            self.command(job,False)
            return self.report(job,'error','LOT_SIZE_UNSUPPORTED',heartbeat)
        deadline=expiration(job)
        expired=deadline is not None and self.clock()>=deadline
        enabled=job['desiredState']=='active' and not expired
        if enabled:
            # Persist before granting entry permission, so a crash cannot allow unsafe cleanup.
            state['entriesEverEnabled']=True
            self.save(job['slot'],state)
        self.command(job,enabled)
        if expired and job['desiredState']=='active':
            # Local expiry is entry protection, not proof of a backend pause.
            # Wait for its authoritative desiredState/version reconciliation.
            return self.report(job,'provisioning','PROVISIONING',heartbeat)
        if heartbeat.get('commandVersion')!=job['version'] or heartbeat.get('entryEnabled') is not enabled:
            return self.report(job,'provisioning','PROVISIONING',heartbeat)
        return self.report(job,'active' if enabled else 'paused','ACTIVE' if enabled else 'PAUSED',heartbeat)


class API:
    def __init__(self,endpoint,token,anon_key=''):
        if not endpoint.startswith('https://'): raise Rejected('WORKER_ERROR')
        self.endpoint=endpoint
        self.headers={'Content-Type':'application/json','x-galaxy-labs-worker':token}
        if anon_key: self.headers['apikey']=anon_key

    def call(self,payload):
        request=urllib.request.Request(self.endpoint,data=json.dumps(payload).encode('utf-8'),
                                       headers=self.headers,method='POST')
        with urllib.request.urlopen(request,timeout=15) as response:
            return json.loads(response.read(131072))


def private_decrypt(path):
    from cryptography.hazmat.primitives import hashes,serialization
    from cryptography.hazmat.primitives.asymmetric import padding
    key=serialization.load_pem_private_key(Path(path).read_bytes(),password=None)
    def decrypt(value):
        try:
            encrypted=base64.b64decode(value,validate=True)
            return key.decrypt(encrypted,padding.OAEP(mgf=padding.MGF1(hashes.SHA256()),
                               algorithm=hashes.SHA256(),label=None)).decode('utf-8')
        except Exception:
            raise Rejected('AUTH_FAILED') from None
    return decrypt


def execute_job(runtime,api,job):
    """One slot owns its files until its report and telemetry delivery complete."""
    try:
        report=runtime.process(job)
        if report.get('status') in ('active','paused'):
            try:runtime.publish_strategy_samples(job,report.get('heartbeat'),api.call)
            except Exception:print('Galaxy Labs: strategy observations delivery pending.',file=sys.stderr,flush=True)
        result=api.call(report)
        if result.get('accepted') is False and job['desiredState']!='disconnected':
            runtime.command(job,False)
        elif (result.get('accepted') is True and report.get('status')!='disconnected'
              and isinstance(report.get('heartbeat'),dict)):
            # Financial telemetry is independent of entry readiness. A verified
            # terminal waiting for a flat binary update still publishes results.
            # publish_analytics rechecks identity, version and freshness itself.
            try: runtime.publish_analytics(job,report.get('heartbeat'))
            except Exception:
                print('Galaxy Labs: analytics delivery pending.',file=sys.stderr,flush=True)
    except Exception as error:
        code=str(error) if isinstance(error,Rejected) else 'WORKER_ERROR'
        try: api.call(runtime.report(job,'error',code))
        except Exception:
            print('Galaxy Labs: slot report pending; entry lease expires safely.',file=sys.stderr,flush=True)


class JobDispatcher:
    """Keep all seven slots serviced without waiting for a slow Wine startup."""
    def __init__(self,handler,executor=None):
        self.handler=handler
        self.executor=executor or ThreadPoolExecutor(max_workers=MAX_SLOTS,thread_name_prefix='labs-slot')
        self.pending={}

    def dispatch(self,jobs):
        if not isinstance(jobs,list) or len(jobs)>MAX_SLOTS: raise Rejected('WORKER_ERROR')
        validated=[validate_job(job) for job in jobs]
        if len({job['slot'] for job in validated})!=len(validated): raise Rejected('WORKER_ERROR')
        for slot,future in list(self.pending.items()):
            if future.done():
                try: future.result()
                except Exception:
                    print('Galaxy Labs: slot work will retry.',file=sys.stderr,flush=True)
                del self.pending[slot]
        for job in validated:
            if job['slot'] not in self.pending:
                self.pending[job['slot']]=self.executor.submit(self.handler,job)

    def close(self):
        self.executor.shutdown(wait=True)


def main():
    os.umask(0o077)
    if os.geteuid()!=0: raise Rejected('WORKER_ERROR')
    if len(OWNER_LOGINS)<2 or any(not re.fullmatch(r'[1-9][0-9]{0,17}',login) for login in OWNER_LOGINS):
        raise Rejected('WORKER_ERROR')
    lock=open('/run/lock/galaxy-labs-worker.lock','a')
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    api=BatchingAPI(API(os.environ['GALAXY_LABS_ENDPOINT'],os.environ['GALAXY_LABS_WORKER_TOKEN'],
                       os.environ.get('SUPABASE_ANON_KEY','')))
    runtime=Runtime(decrypt=private_decrypt(os.environ.get('GALAXY_LABS_PRIVATE_KEY','/etc/galaxy-labs/private.pem')),
                    analytics_sender=api.call,startup_admission=resource_admission,active_probe=terminal_active,
                    binary_template='/srv/apps/galaxy-labs/template/MQL5/Experts/Devnex/GalaxyLabs.ex5',
                    binary_release_manifest='/var/lib/galaxy-labs/binary-release.json',
                    # A serialized replacement stops its existing terminal first;
                    # unlike cold starts, it adds no simultaneous terminal load.
                    binary_admission=lambda:resource_admission(max_load_per_cpu=math.inf))
    dispatcher=JobDispatcher(lambda job:execute_job(runtime,api,job))
    while True:
        try:
            response=api.call(dict(action='worker-poll'))
            dispatcher.dispatch(response.get('jobs',[]))
        except Exception:
            # Avoid exception text: third-party libraries and HTTP bodies can contain secrets.
            print('Galaxy Labs: worker poll/report unavailable; entry lease expires safely.',file=sys.stderr,flush=True)
        time.sleep(5)


if __name__=='__main__':
    try: main()
    except Exception:
        print('Galaxy Labs: worker startup failed. Check private configuration and service state.',file=sys.stderr)
        sys.exit(1)
