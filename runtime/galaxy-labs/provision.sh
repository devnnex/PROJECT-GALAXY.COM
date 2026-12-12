#!/bin/bash
# Run as root after uploading the public runtime and private compiled EA template.
set -euo pipefail
test "$(id -u)" = 0
stage=${1:-/tmp/galaxy-labs-release}
test -f "$stage/GalaxyLabs.ex5"
test -f "$stage/worker.py"
install -d -m 700 /etc/galaxy-labs /var/lib/galaxy-labs
install -d -m 711 /srv/apps/galaxy-labs
install -d -m 700 /srv/apps/galaxy-labs/template
if ! test -f /etc/galaxy-labs/private.pem; then
    umask 077
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out /etc/galaxy-labs/private.pem 2>/dev/null
    openssl pkey -in /etc/galaxy-labs/private.pem -pubout -outform DER -out /etc/galaxy-labs/public.der
fi
python3 - "$stage" <<'PY'
import configparser, pathlib, secrets, sys
folder=pathlib.Path('/etc/galaxy-labs')
env=folder/'worker.env'
if not env.exists():
    env.write_text('GALAXY_LABS_ENDPOINT=https://xdsqtuubsptpzwadecha.supabase.co/functions/v1/galaxy-labs\n'
                   'GALAXY_LABS_PRIVATE_KEY=/etc/galaxy-labs/private.pem\n'
                   'GALAXY_LABS_WORKER_TOKEN='+secrets.token_urlsafe(48)+'\n',encoding='utf-8')
    env.chmod(0o600)
protected=[]
for instance in ('demo','real'):
    config=configparser.ConfigParser(interpolation=None)
    config.read('/srv/apps/mt5/'+instance+'/terminal/startup.ini',encoding='utf-16')
    login=config['Common']['Login']
    if not login.isdigit() or not 1<=len(login)<=18: raise SystemExit('Owner identity is not configured')
    protected.append(login)
lines=[line for line in env.read_text().splitlines() if not line.startswith('GALAXY_LABS_PROTECTED_LOGINS=')]
env.write_text('\n'.join(lines)+'\nGALAXY_LABS_PROTECTED_LOGINS='+','.join(protected)+'\n',encoding='utf-8')
env.chmod(0o600)
PY
for binary in terminal64.exe metatester64.exe; do
    install -m 700 "/srv/apps/mt5/demo/terminal/$binary" "/srv/apps/galaxy-labs/template/$binary"
done
install -d -m 700 /srv/apps/galaxy-labs/template/config /srv/apps/galaxy-labs/template/MQL5/Experts/Devnex
install -m 600 /srv/apps/mt5/demo/terminal/config/servers.dat /srv/apps/galaxy-labs/template/config/servers.dat
install -m 600 "$stage/GalaxyLabs.ex5" /srv/apps/galaxy-labs/template/MQL5/Experts/Devnex/GalaxyLabs.ex5
install -m 755 "$stage/worker.py" /usr/local/libexec/galaxy-labs-worker
install -m 644 "$stage/strategy_transport.py" /usr/local/libexec/strategy_transport.py
install -m 644 "$stage/worker_batch.py" /usr/local/libexec/worker_batch.py
install -m 755 "$stage/strategy_learning.py" /usr/local/libexec/galaxy-strategy-learning.py
install -m 644 "$stage/strategy-learning.service" /etc/systemd/system/galaxy-strategy-learning.service
install -m 644 "$stage/strategy-learning.timer" /etc/systemd/system/galaxy-strategy-learning.timer
for slot in $(seq 1 12); do
    user=galaxy-lab-$slot
    folder=/srv/apps/galaxy-labs/slot-$slot
    id "$user" >/dev/null 2>&1 || useradd --system --home-dir "$folder" --shell /usr/sbin/nologin "$user"
    install -d -m 700 -o "$user" -g "$user" "$folder"
    setfacl -m "u:$user:--x" /srv/apps
    if ! test -d "$folder/terminal"; then
        cp -a /srv/apps/galaxy-labs/template "$folder/terminal"
        chown -R "$user:$user" "$folder/terminal"
    fi
    install -d -m 700 -o "$user" -g "$user" "$folder/terminal/MQL5/Presets" "$folder/terminal/MQL5/Files"
    if ! systemctl is-active --quiet "galaxy-labs-terminal@$slot.service"; then
        install -m 600 -o "$user" -g "$user" "$stage/GalaxyLabs.ex5" "$folder/terminal/MQL5/Experts/Devnex/GalaxyLabs.ex5"
    fi
    display=$((92+slot))
    cat > "/etc/galaxy-labs/slot-$slot.env" <<EOF
HOME=$folder
DISPLAY=:$display
XAUTHORITY=/run/galaxy-labs-$slot/Xauthority
WINEPREFIX=$folder/wine
WINEDEBUG=-all
WINEDLLOVERRIDES=mscoree,mshtml=
EOF
done
cat > /usr/local/libexec/galaxy-labs-display <<'SH'
#!/bin/bash
set -euo pipefail
umask 077
touch "$XAUTHORITY"
printf 'add %s MIT-MAGIC-COOKIE-1 %s\n' "$DISPLAY" "$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')" | xauth -f "$XAUTHORITY" source -
Xvfb "$DISPLAY" -screen 0 1024x768x24 -nolisten tcp -auth "$XAUTHORITY" -noreset &
display_pid=$!
trap 'kill "$display_pid" 2>/dev/null || true' EXIT
for attempt in $(seq 1 100); do
    if xdotool getdisplaygeometry >/dev/null 2>&1; then break; fi
    sleep 0.1
done
xdotool getdisplaygeometry >/dev/null
systemd-notify --ready
wait "$display_pid"
SH
cat > /usr/local/libexec/galaxy-labs-terminal <<'SH'
#!/bin/bash
set -euo pipefail
slot=$1
case "$slot" in 1|2|3|4|5|6|7|8|9|10|11|12) ;; *) exit 2;; esac
cd "/srv/apps/galaxy-labs/slot-$slot/terminal"
test -f startup.ini
/usr/local/libexec/mt5-policy "$PWD"
if ! test -f "$HOME/.wine-initialized"; then
    /opt/wine-staging/bin/wineboot --update
    /opt/wine-staging/bin/wine reg add 'HKCU\Software\Wine' /v Version /t REG_SZ /d win11 /f >/dev/null
    touch "$HOME/.wine-initialized"
fi
exec /opt/wine-staging/bin/wine ./terminal64.exe /portable '/config:Z:\srv\apps\galaxy-labs\slot-'"$slot"'\terminal\startup.ini'
SH
chmod 755 /usr/local/libexec/galaxy-labs-display /usr/local/libexec/galaxy-labs-terminal
cat > /etc/systemd/system/galaxy-labs-display@.service <<'UNIT'
[Unit]
Description=Galaxy Labs private display (%i)
PartOf=galaxy-labs-terminal@%i.service
[Service]
Type=notify
NotifyAccess=all
User=galaxy-lab-%i
Group=galaxy-lab-%i
EnvironmentFile=/etc/galaxy-labs/slot-%i.env
RuntimeDirectory=galaxy-labs-%i
RuntimeDirectoryMode=0700
ExecStart=/usr/local/libexec/galaxy-labs-display
Restart=on-failure
RestartSec=5
UMask=0077
NoNewPrivileges=true
ProtectSystem=full
ProtectHome=true
MemoryMax=192M
CPUQuota=20%
TasksMax=32
TimeoutStopSec=15
UNIT
cat > /etc/systemd/system/galaxy-labs-terminal@.service <<'UNIT'
[Unit]
Description=Galaxy Labs isolated trading terminal (%i)
Requires=galaxy-labs-display@%i.service
After=network-online.target galaxy-labs-display@%i.service
Wants=network-online.target
StartLimitIntervalSec=300
StartLimitBurst=6
[Service]
Type=simple
User=galaxy-lab-%i
Group=galaxy-lab-%i
EnvironmentFile=/etc/galaxy-labs/slot-%i.env
WorkingDirectory=/srv/apps/galaxy-labs/slot-%i/terminal
ExecStart=/usr/local/libexec/galaxy-labs-terminal %i
ExitType=cgroup
Restart=always
RestartSec=10
KillMode=control-group
TimeoutStopSec=30
UMask=0077
NoNewPrivileges=true
ProtectSystem=full
ProtectHome=true
MemoryHigh=640M
MemoryMax=1024M
TasksMax=256
LogRateLimitIntervalSec=30s
LogRateLimitBurst=20
UNIT
cat > /etc/systemd/system/galaxy-labs-worker.service <<'UNIT'
[Unit]
Description=Galaxy Labs multi-account controller
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
EnvironmentFile=/etc/galaxy-labs/worker.env
ExecStart=/usr/bin/python3 /usr/local/libexec/galaxy-labs-worker
Restart=always
RestartSec=10
UMask=0077
MemoryMax=192M
TasksMax=32
ProtectHome=true
NoNewPrivileges=true
LogRateLimitIntervalSec=30s
LogRateLimitBurst=20
[Install]
WantedBy=multi-user.target
UNIT
install -m 755 "$stage/reset.py" /usr/local/libexec/galaxy-labs-reset
systemctl daemon-reload
systemctl enable --now galaxy-strategy-learning.timer
systemd-analyze verify /etc/systemd/system/galaxy-labs-terminal@.service /etc/systemd/system/galaxy-labs-display@.service /etc/systemd/system/galaxy-labs-worker.service
echo 'Galaxy Labs provisioned; owner terminals untouched, worker not started until Edge deployment.'
