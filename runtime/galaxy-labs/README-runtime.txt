GALAXY LABS RUNTIME

worker.py administers only up to twelve community demo/real slots, never the owner's
directories, credentials or units. The shared trade-control/stop-policy headers
also build into the owner adapter; its safe rollout belongs to macro-news/service.py.

Private build dependency
prepare-build.mjs derives DevnexOriginal.mqh privately from the owner's
XAUUSD_Ruptura_Rangos_M1_M5.mq5. It preserves original inputs, adapts the
requested lot references, and routes the single risk acceptance call through
the wrapper. Keep that dependency and generated EX5 files outside the public
repository. Compile GalaxyLabs.mq5 with RealRiskPolicy.mqh, RealRiskBroker.mqh and the standard
MQL5 Include directory, plus TradeControl.mqh and TradeStopPolicy.mqh. The private
stop adapter redirects only the legacy theoretical stop price calculation; build
preparation never overwrites the supplied private strategy file. The strategy
default is now fixed TP+15/initial SL-10, locking SL+10 once favorable movement
reaches+12 (mirrored for sells). UsarSeguimientoAnterior=true restores legacy
BE/trailing and no fixed TP on new entries. Its opt-in holds BE until +20 USD,
then trails at5 USD; that hold has no effect on the new fixed-exit mode.
Compile and distribute StrategyExitPolicy.mqh with the private original source.
Authenticated position-close commands are owner-only, exact-position, profit-only
and expire in30 seconds. Their local durable claim prevents automatic replay.

Trade control v2 adds owner-only BUY/SELL (10-second expiry), explicit automation
pause, a separate manual magic, and durable send-intent reconciliation. Manual
exposure suspends automatic entries until flat; an explicit pause stays in place.
Manual entries reuse private lot sizing, broker checks, initial stop and managed
BE/trailing. Compile with ManualTrade.mqh as well. No market order is sent merely
by installing the update; only an authenticated owner action can queue a command.

Real USD policy v2: required equity is 1.10 times broker-calculated loss to the
stop, rounded up to account money precision. USD10 estimated loss implies USD11;
USD20 implies USD22, conditional on native margin and OrderCheck acceptance.
The fixed USD40 floor, USD10 money ceiling and 50% margin reserve do not apply
to real/USD. Sizing reduces from the requested cap to the broker's valid minimum.
Volume, spread, signal, SL, trailing and one-position guards remain.
Demo and non-USD real accounts use the original risk function. The estimated
stop budget does not cap slippage, gaps or transaction costs. No order is forced.

The wrapper checks expected login, account mode, fixed server, XAUUSD and M5
before initializing/calling the strategy. It reports a private heartbeat
every second. Entries are disabled initially, on missing/malformed control,
after a 60-second command lease or administrator deadline expires, and when permissions/identity fail.
LabsAccountMode accepts only 0 (demo, Deriv-Demo) or 2 (real, DerivSVG-Server).
There is no custom server/URL input. Both protected owner logins are rejected
for either account type before any slot/config/service action.
Paused entries still call the original stop-management function. Resuming
skips an old signal by resetting the original first-bar marker.

Fixed filesystem and services
  /srv/apps/galaxy-labs/slot-1 through slot-12
  galaxy-lab-1 through galaxy-lab-7 service users
  galaxy-labs-terminal@1.service through @7.service
  /var/lib/galaxy-labs/slot-1.json through slot-12.json: root-only persistent state
  terminal/startup.ini: service-owned 600, UTF-16 private credential config
  terminal/MQL5/Presets/galaxy-labs.set: service-owned 600, expected login/mode and analytics UTC creation cutoff
  terminal/MQL5/Files/galaxy-labs-control.csv: version,entryEnabled,validUntil,lotSize-or-auto
  terminal/MQL5/Files/galaxy-labs-heartbeat.json: private live EA evidence
  terminal/MQL5/Files/galaxy-labs-analytics.json: private, atomic cumulative telemetry snapshot
  terminal/MQL5/Files/galaxy-labs-analytics-cutoff.csv: immutable initial broker cutoff for that connection

Provision directories and Wine services before starting the controller.
Root state directory must be root-owned 700. The service users need private
access to terminal, Presets and Files directories. They have no shell login.

The fixed root helper /usr/local/libexec/galaxy-labs-reset SLOT must accept
only 1..7. After the terminal service stops, remove all credential-bearing
terminal data and Wine prefix for THAT SLOT and restore a clean template.
Never read another slot or owner's MT5 data as a template. Preserve only
root-owned program binaries, compiled wrapper and required public resources.
Return success only after all prior account credentials/caches are gone.

Worker setup (root-only EnvironmentFile, mode600)
  GALAXY_LABS_ENDPOINT=https://PROJECT.supabase.co/functions/v1/galaxy-labs
  GALAXY_LABS_WORKER_TOKEN=<worker-only random token>
  GALAXY_LABS_PROTECTED_LOGINS=<private comma-separated operator account IDs>
  GALAXY_LABS_PRIVATE_KEY=/etc/galaxy-labs/private.pem
  SUPABASE_ANON_KEY=<public Supabase key, optional apikey header>
Requires Python3 and cryptography. HTTP uses verified TLS, no inbound port.
Requests authenticate using x-galaxy-labs-worker. Never print environment
values, decrypted passwords, startup.ini, HTTP bodies or exception details.

Protocol
POST {action:worker-poll} obtains at most twelve occupied slots with UUID id,
slot1..12, numeric login string, base64 RSA-OAEP-SHA256 encrypted password,
desiredState active/paused/disconnected, positive version and leaseToken.
Every job explicitly includes accountType demo|real, exact matching server
Deriv-Demo|DerivSVG-Server, createdAt (ISO UTC creation timestamp), and expiresAt (ISO UTC timestamp or null).
The configured slots are shared across both account types; real does not add slots.
All reports contain action worker-report, matching id/version/leaseToken,
sanitized status/messageCode and live heartbeat when available.
The backend must reject stale command versions and expired worker leases.

Saved occupied slots are reconciled using idempotent systemctl start on each
poll, so an inactive terminal recovers after a VPS reboot without rewriting
credentials or restarting a running terminal. Without fresh heartbeat proof,
its entry command remains disabled while existing stops can be managed.

An active/paused status requires fresh heartbeat (<15seconds), exact identity,
matching integer mode (0 demo/2 real), M5, initialized EA, current connection, all trading permissions,
matching commandVersion and entryEnabled appropriate to desiredState.
Initial start runs with entries disabled until the first valid heartbeat.
Process state or saved configuration alone is never reported as active.
Login heartbeat evidence is a numeric string; server and mode come from the
actual MT5 account. Saved account type/server cannot change for an occupied slot.

For enabled entries validUntil is min(now+60seconds, expiresAt). The wrapper
checks UTC locally on every tick, so it blocks new entries at the deadline
even if polling or the network fails. Existing stop management continues.
An expired active job receives a disabled command and remains provisioning
until the backend reconciles authoritative paused state and a new version.
Disabled control commands use a fresh lease even after deadline expiry so
pause/disconnect can acknowledge their current version without enabling entries.
Only the backend administrator can set/extend/remove a deadline.

Disconnect pauses entries and keeps managing stops while positions or pending
orders exist. It does not silently close positions or release the slot early.
Once zero positions/orders are verified, stop/reset, mark credentialsRemoved
and let the backend release the slot. Never-enabled failed logins can be
cleaned without a heartbeat only if no heartbeat was ever observed and the
controller never permitted entries. After observing any heartbeat or allowing
entries, a lost heartbeat makes disconnect wait for verified reconnection
rather than abandoning potentially open positions.
Before intentionally stopping a verified-flat account, the root controller
first sends an accepted final analytics snapshot with the current command
version and zero positions/orders captured by the EA, then durably records
teardownAuthorizedVersion. If history/telemetry is temporarily unavailable,
entries stay paused and removal waits without erasing the last trades.
If stop/reset fails or the worker
crashes, later polls retry the idempotent cleanup without requiring heartbeat
from the intentionally stopped terminal. Such slots are never started again
until teardown completes and a new connection is safely assigned.

Analytics
The timer gathers analytics every 30 seconds and after a command-version
change; no history scanning is added to OnTick. The worker delivers a separate
worker-analytics request with current id/version/leaseToken and live heartbeat.
Failed telemetry delivery retries independently of trading control; only an
accepted snapshot advances the durable lastAnalyticsAsOf marker.

The EA first identifies position IDs whose initial entry used this strategy's
magic and XAUUSD after the connection's creation cutoff. All BUY/SELL deals for
those positions count, including manual exits, partial exits, entry commissions,
swap and deal fees. Deposits, other symbols, manual-origin trades and positions
opened before connection are excluded. Positions with mixed entry magics or
netting reversals are excluded completely and reported in excludedMixedPositions.
The original strategy and account trading settings are not changed.

netProfit is realized DEAL_PROFIT + DEAL_COMMISSION + DEAL_SWAP + DEAL_FEE.
grossProfit is positive raw DEAL_PROFIT; grossLoss is the absolute value of
negative raw DEAL_PROFIT. Commission, swap and fees retain their broker signs.
Closed/winning/losing/breakeven counts use fully closed position IDs only, net
of their costs at the account's currency precision. Partially realized money
is included immediately, while its position is counted only when fully closed.
floatingBot includes floating profit and swap only for eligible live positions.
Balance and equity are account-wide observations, not profits attributed to the bot.

Snapshot totals cover the connection lifetime; daily rows include the latest
92 broker-calendar dates, with zero days explicit, and are upserted by the backend.
Broker dates are intentionally not presented as UTC: MT5 history supplies broker
time without historical timezone/DST metadata. since/asOf and control timestamps
are UTC epochs; serverUtcOffsetSeconds is the current observed offset. The initial
broker cutoff is persisted so later DST changes cannot silently move its boundary.
The local telemetry reader is capped at128KiB and rejects stale/foreign/malformed
or nonfinite values, inconsistent nets/counts, duplicate dates and unexpected fields.
It forwards only whitelisted metrics; credentials never enter analytics payloads.

Testing
  python3 runtime/galaxy-labs/test_worker.py
Tests use temporary directories, synthetic credentials and mocked systemctl;
they do not connect accounts, place trades or alter runtime services.

Seven-slot admission and scheduling
The database publishes a configured capacity from2 to7. Applying the capacity
migration preserves the previous limit until the operator explicitly activates7.
The controller polls every5 seconds and dispatches one operation per occupied slot
on independent threads. A slow startup or analytics request cannot starve later
slots or cause concurrent writes to the same slot.

Cold starts and recovery are serialized; persisted startup timestamps hold the
gate until valid heartbeat or120 seconds. Existing stopped accounts take priority
over new enrollment. Recovery preserves credentials, account identity and exposure
markers and starts with entries disabled. Resource admission requires1280MiB
MemAvailable and load1<=1.25 times CPU count. RESOURCE_BUSY means reserved but
not yet operational; existing running accounts are not paused by this guard.

Tests: python3 -m unittest test_worker.py test_capacity.py
Additional capacity tests exercise all7 slots, malformed input, API rejection,
slow-slot fairness, persisted warmup, recovery and failed-login cancellation.
