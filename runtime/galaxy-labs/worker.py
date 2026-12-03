#!/usr/bin/python3
"""Two-slot community runtime controller. No inbound listener or credential logging."""
import base64
import configparser
from datetime import datetime
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import urllib.request
import uuid

ACCOUNT_TYPES = {'demo':('Deriv-Demo',0),'real':('DerivSVG-Server',2)}
OWNER_LOGINS = set(filter(None,os.environ.get('GALAXY_LABS_PROTECTED_LOGINS','').split(',')))
FLAGS = ('initialized','connected','terminalTradeAllowed','mqlTradeAllowed',
         'accountTradeAllowed','accountExpertAllowed')
HEARTBEAT_FIELDS = FLAGS+('login','server','mode','symbol','period','entryEnabled',
                         'commandVersion','positions','orders')


class Rejected(Exception):
    """Only public message codes may leave the runtime controller."""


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
    if not isinstance(job,dict) or type(job.get('slot')) is not int or job['slot'] not in (1,2):
        raise Rejected('WORKER_ERROR')
    for name in ('id','leaseToken'):
        try:
            if str(uuid.UUID(job[name])) != job[name]: raise ValueError()
        except (ValueError,TypeError,KeyError,AttributeError):
            raise Rejected('WORKER_ERROR') from None
    login=job.get('login')
    if not isinstance(login,str) or not re.fullmatch(r'[1-9][0-9]{0,17}',login) or login in OWNER_LOGINS:
        raise Rejected('IDENTITY_MISMATCH')
    if not isinstance(job.get('accountType'),str) or job['accountType'] not in ACCOUNT_TYPES:
        raise Rejected('ACCOUNT_TYPE_MISMATCH')
    if job.get('server')!=ACCOUNT_TYPES[job['accountType']][0]:
        raise Rejected('IDENTITY_MISMATCH')
    expiration(job)
    if job.get('desiredState') not in ('active','paused','disconnected'):
        raise Rejected('WORKER_ERROR')
    if type(job.get('version')) is not int or not 1<=job['version']<=9007199254740991:
        raise Rejected('WORKER_ERROR')
    if job['desiredState']!='disconnected' and not isinstance(job.get('encryptedPassword'),str):
        raise Rejected('AUTH_FAILED')
    return job


def atomic_write(path,value,owner=None,encoding='utf-8'):
    path=Path(path)
    path.parent.mkdir(parents=True,exist_ok=True,mode=0o700)
    if path.is_symlink(): raise Rejected('WORKER_ERROR')
    descriptor,temporary=tempfile.mkstemp(prefix='.labs-',dir=path.parent)
    try:
        with os.fdopen(descriptor,'w',encoding=encoding,newline='') as stream:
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


def read_json(path):
    if path.is_symlink() or path.stat().st_size>16384: raise Rejected('WORKER_ERROR')
    return json.loads(path.read_text(encoding='utf-8-sig'))


def service_run(args):
    subprocess.run(args,check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=90)


def owner(slot):
    import pwd
    account=pwd.getpwnam('galaxy-lab-'+str(slot))
    return account.pw_uid,account.pw_gid


class Runtime:
    def __init__(self,root='/srv/apps/galaxy-labs',state_root='/var/lib/galaxy-labs',
                 runner=service_run,decrypt=None,clock=time.time,owner_resolver=owner):
        self.root=Path(root)
        self.state_root=Path(state_root)
        self.runner=runner
        self.decrypt=decrypt
        self.clock=clock
        self.owner_resolver=owner_resolver

    def state_path(self,slot):
        return self.state_root/('slot-'+str(slot)+'.json')

    def paths(self,slot):
        if type(slot) is not int or slot not in (1,2): raise Rejected('WORKER_ERROR')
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
        # Disabled commands must remain readable after expiry so pause/disconnect
        # can acknowledge a newer command version while stop management continues.
        atomic_write(files/'galaxy-labs-control.csv',
                     f"{job['version']},{1 if enabled else 0},{valid_until}\n",
                     self.owner_resolver(job['slot']))

    def report(self,job,status,code,heartbeat=None,**extra):
        result=dict(action='worker-report',id=job['id'],version=job['version'],leaseToken=job['leaseToken'],
                    status=status,messageCode=code,**extra)
        if heartbeat is not None: result['heartbeat']=heartbeat
        return result

    def removed_heartbeat(self,job):
        return dict(login=job['login'],server=job['server'],mode=ACCOUNT_TYPES[job['accountType']][1],symbol='XAUUSD',period=5,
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
            heartbeat.get('symbol')!='XAUUSD' or type(heartbeat.get('period')) is not int or heartbeat['period']!=5):
            return 'IDENTITY_MISMATCH'
        if heartbeat.get('connected') is not True: return 'CONNECTION_LOST'
        if heartbeat.get('initialized') is not True: return 'INITIALIZATION_FAILED'
        if any(heartbeat.get(name) is not True for name in FLAGS[2:]): return 'TRADING_NOT_ALLOWED'
        return None

    def initialize(self,job):
        folder,files=self.paths(job['slot'])
        password=self.decrypt(job['encryptedPassword'])
        if not isinstance(password,str) or not password or len(password.encode('utf-8'))>256 or any(ord(c)<32 for c in password):
            raise Rejected('AUTH_FAILED')
        account_owner=self.owner_resolver(job['slot'])
        (folder/'terminal').mkdir(parents=True,exist_ok=True,mode=0o700)
        state=dict(id=job['id'],login=job['login'],version=job['version'],entriesEverEnabled=False,
                   accountType=job['accountType'],server=job['server'],
                   desiredState=job['desiredState'],started=False,removed=False,startedAt=self.clock())
        self.save(job['slot'],state)
        files.mkdir(parents=True,exist_ok=True,mode=0o700)
        presets=folder/'terminal/MQL5/Presets'
        presets.mkdir(parents=True,exist_ok=True,mode=0o700)
        if account_owner is not None:
            os.chown(files,*account_owner)
            os.chown(presets,*account_owner)
        (files/'galaxy-labs-heartbeat.json').unlink(missing_ok=True)
        self.command(job,False)
        config=(f"[Common]\nLogin={job['login']}\nServer={job['server']}\nPassword={password}\nKeepPrivate=1\nNewsEnable=0\n"
                '[Charts]\nMaxBars=5000\nSaveDeleted=0\n'
                '[Experts]\nEnabled=1\nAllowLiveTrading=1\nAllowDllImport=0\nAccount=1\nProfile=1\n'
                '[StartUp]\nExpert=Devnex\\GalaxyLabs\nSymbol=XAUUSD\nPeriod=M5\nExpertParameters=galaxy-labs.set\n')
        atomic_write(folder/'terminal/startup.ini',config,account_owner,encoding='utf-16')
        atomic_write(folder/'terminal/MQL5/Presets/galaxy-labs.set',
                     'LabsExpectedLogin='+job['login']+'\nLabsAccountMode='+str(ACCOUNT_TYPES[job['accountType']][1])+'\n',
                     account_owner,encoding='utf-16')
        del password,config
        self.runner(['systemctl','start','galaxy-labs-terminal@'+str(job['slot'])+'.service'])
        state['started']=True
        self.save(job['slot'],state)
        return state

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
                state.get('server','Deriv-Demo')!=job['server']):
                raise Rejected('IDENTITY_MISMATCH')
            if state.get('removed'):
                if job['desiredState']!='disconnected': raise Rejected('WORKER_ERROR')
                return self.report(job,'disconnected','REMOVAL_PENDING',self.removed_heartbeat(job),credentialsRemoved=True)
            if state.get('teardownAuthorizedVersion') and job['desiredState']!='disconnected':
                raise Rejected('REMOVAL_PENDING')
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
            state=self.initialize(job)
            return self.report(job,'provisioning','PROVISIONING')
        if state.get('teardownAuthorizedVersion'):
            return self.disconnect(job,state,None)
        heartbeat=self.heartbeat(job)
        if state.get('started'):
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
        if not state.get('started'):
            # Initialization was interrupted before startup; recreate private config, still disabled.
            state=self.initialize(job)
            return self.report(job,'provisioning','PROVISIONING')
        if heartbeat is None:
            self.command(job,False)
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


def main():
    os.umask(0o077)
    if os.geteuid()!=0: raise Rejected('WORKER_ERROR')
    if len(OWNER_LOGINS)<2 or any(not re.fullmatch(r'[1-9][0-9]{0,17}',login) for login in OWNER_LOGINS):
        raise Rejected('WORKER_ERROR')
    lock=open('/run/lock/galaxy-labs-worker.lock','a')
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    api=API(os.environ['GALAXY_LABS_ENDPOINT'],os.environ['GALAXY_LABS_WORKER_TOKEN'],
            os.environ.get('SUPABASE_ANON_KEY',''))
    runtime=Runtime(decrypt=private_decrypt(os.environ.get('GALAXY_LABS_PRIVATE_KEY','/etc/galaxy-labs/private.pem')))
    while True:
        try:
            response=api.call(dict(action='worker-poll'))
            jobs=response.get('jobs',[])
            if not isinstance(jobs,list) or len(jobs)>2: raise Rejected('WORKER_ERROR')
            seen=set()
            polled_at=time.monotonic()
            for job in jobs:
                if time.monotonic()-polled_at>20:
                    break # Obtain a fresh lease before another potentially slow provisioning action.
                try:
                    validate_job(job)
                    if job['slot'] in seen: raise Rejected('WORKER_ERROR')
                    seen.add(job['slot'])
                    report=runtime.process(job)
                    result=api.call(report)
                    if result.get('accepted') is False and job['desiredState']!='disconnected':
                        runtime.command(job,False)
                except Rejected as error:
                    api.call(runtime.report(job,'error',str(error)))
                except Exception:
                    api.call(runtime.report(job,'error','WORKER_ERROR'))
        except Exception:
            # Avoid exception text: third-party libraries and HTTP bodies can contain secrets.
            print('Galaxy Labs: worker poll/report unavailable; entry lease expires safely.',file=sys.stderr,flush=True)
        time.sleep(5)


if __name__=='__main__':
    try: main()
    except Exception:
        print('Galaxy Labs: worker startup failed. Check private configuration and service state.',file=sys.stderr)
        sys.exit(1)
