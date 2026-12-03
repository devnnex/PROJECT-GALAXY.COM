#!/usr/bin/python3
"""Operator probe: report HTTP status/error codes without printing private tokens."""
import json
from pathlib import Path
import urllib.error
import urllib.request

values=dict(line.split('=',1) for line in Path('/etc/galaxy-labs/worker.env').read_text().splitlines() if '=' in line)
headers={'Content-Type':'application/json','x-galaxy-labs-worker':values['GALAXY_LABS_WORKER_TOKEN']}
if values.get('SUPABASE_ANON_KEY'): headers['apikey']=values['SUPABASE_ANON_KEY']
request=urllib.request.Request(values['GALAXY_LABS_ENDPOINT'],data=b'{"action":"worker-poll"}',headers=headers,method='POST')
try:
    with urllib.request.urlopen(request,timeout=20) as response:
        value=json.loads(response.read())
        print(json.dumps({'http':response.status,'jobs':len(value.get('jobs',[])),'pollAfter':value.get('pollAfter')}))
except urllib.error.HTTPError as error:
    try: value=json.loads(error.read(4096))
    except Exception: value={}
    code=value.get('code',value.get('error','unknown'))
    print(json.dumps({'http':error.code,'code':code if code in ['AUTH_REQUIRED','AUTH_REQUIRED','ACCESS_DENIED','SERVICE_UNAVAILABLE','INVALID_REQUEST'] else 'gateway_or_unknown'}))
except Exception as error:
    print(json.dumps({'error_type':type(error).__name__}))
