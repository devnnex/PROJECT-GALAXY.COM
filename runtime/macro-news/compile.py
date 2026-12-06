#!/usr/bin/python3
"""Compile private adapters on VPS; never prints original source or credentials."""
from pathlib import Path
import os
import subprocess
import sys

BUILD=Path('/var/lib/galaxy-macro-build')
TERMINAL=Path('/srv/apps/mt5/demo/terminal')

def compile_file(name):
    environment={'HOME':'/srv/apps/mt5/demo'}
    for line in Path('/etc/mt5/demo.env').read_text().splitlines():
        if '=' in line and not line.startswith('#'):
            key,value=line.split('=',1)
            if key in ('WINEPREFIX','DISPLAY','WINEDEBUG'):
                environment[key]=value.strip().strip('"')
    source=BUILD/name
    log=BUILD/(source.stem+'.compile.log')
    command=['runuser','-u','mt5-demo','--','env']+[k+'='+v for k,v in environment.items()]+[
        '/opt/wine-staging/bin/wine',str(TERMINAL/'MetaEditor64.exe'),'/portable',
        '/compile:Z:'+str(source).replace('/','\\'),'/log:Z:'+str(log).replace('/','\\')]
    subprocess.run(command,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=120,cwd=TERMINAL)
    result=log.read_text(encoding='utf-16')
    errors=[line for line in result.splitlines() if ' : error ' in line or ' : warning ' in line or line.startswith('Result:')]
    for line in errors:
        print(line)
    if not source.with_suffix('.ex5').exists() or '0 errors, 0 warnings' not in result:
        raise RuntimeError('COMPILE_FAILED')

if __name__=='__main__':
    for name in sys.argv[1:]:compile_file(name)
