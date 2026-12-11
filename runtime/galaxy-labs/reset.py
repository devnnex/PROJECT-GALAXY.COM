#!/usr/bin/python3
"""Root-only fixed-slot cleanup after the controller verified safe disconnect."""
import os
from pathlib import Path
import pwd
import shutil
import subprocess
import sys


def reset(slot):
    if type(slot) is not int or not 1<=slot<=12:
        raise ValueError('Invalid slot')
    folder=Path('/srv/apps/galaxy-labs')/f'slot-{slot}'
    if folder.is_symlink() or folder.resolve()!=folder:
        raise ValueError('Unexpected runtime directory')
    for unit in (f'galaxy-labs-terminal@{slot}.service',f'galaxy-labs-display@{slot}.service'):
        subprocess.run(['systemctl','stop',unit],check=True,capture_output=True)
    # Never follow an account-controlled symlink; remove only these exact children.
    for name in ('terminal','wine','.wine-initialized','.cache','.local'):
        target=folder/name
        if target.is_symlink() or target.is_file():
            target.unlink()
        elif target.is_dir():
            shutil.rmtree(target)
    shutil.copytree('/srv/apps/galaxy-labs/template',folder/'terminal',symlinks=False)
    account=pwd.getpwnam(f'galaxy-lab-{slot}')
    for root,dirs,files in os.walk(folder/'terminal',followlinks=False):
        os.chown(root,account.pw_uid,account.pw_gid)
        for name in files:
            os.chown(Path(root)/name,account.pw_uid,account.pw_gid,follow_symlinks=False)


if __name__=='__main__':
    if os.getuid()!=0 or len(sys.argv)!=2 or sys.argv[1] not in tuple(map(str,range(1,13))):
        raise SystemExit(2)
    reset(int(sys.argv[1]))
