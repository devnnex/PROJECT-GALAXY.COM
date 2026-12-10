# XAUUSD Macro News Engine

## Existing architecture inspected before implementation — 2026-12-06

The private source on the VPS is `/srv/apps/mt5/source/XAUUSD_Ruptura_Rangos_M1_M5.mq5`.
The owner's demo and real terminals are independent systemd services. The original EA
uses market buys/sells on range breakouts, per-timeframe magic numbers, risk/margin
sizing, initial SL, break-even and trailing management on every tick. It has no news
calendar or direct chat execution channel. The original source must remain unchanged.

Galaxy Labs wraps a private derived include using `runtime/galaxy-labs/GalaxyLabs.mq5`.
Its root controller writes short-lived local control leases and receives EA heartbeat
and analytics files; Supabase owns membership, connection permissions and command
versions. The chat is a separate authenticated read-only context/model service.
It must never become an order transport.

## Integration boundaries

Add an independent, outbound-only official calendar synchronizer and local UTC feed.
Use BLS iCalendar identities and America/New_York IANA rules, never a copied list of
dates. Only Employment Situation, Consumer Price Index and Producer Price Index can
authorize trading or the requested traditional-strategy pre-news guard. FOMC is
informational and never authorizes closures or new orders. Unknown economic values
remain null. Keep operational state private; publish only sanitized member-visible
calendar information and account-scoped evidence.

A reusable MQL5 module runs on a timer as well as ticks. It gates traditional entries,
preserves original stop management and closes only positions whose symbol AND original
magic match. At release minus 30 minutes stop new traditional entries; close positions
at nonnegative estimated net, allowing negative positions to recover only until release
minus 2 minutes. From that deadline retry closure and prohibit news submission until
flat. Broker execution and exit costs cannot guarantee exact break-even or a successful
close. Never report a request as a confirmed execution.

The new long-only strategy has a separate magic, one durable submission authority per
account/instrument/release window and explicit reconciliation. Ask + USD10 is rounded
up to tick size; execution is release minus 60 seconds. No late catch-up, Sell Stop,
market news entry, martingale or automatic re-entry. Uncertain submission consumes its
authority until reconciled. No FOMC inference, no internet calls at submission time.

Approved exit update: NFP TP is USD30 of instrument price movement from the actual
fill; CPI/PPI TP is USD15. News SL is explicitly zero; this does not alter traditional
stops. Pending expiry is 120 seconds after publication and never expires an open position.
The owner subsequently authorized execution in demo and real, disabled custom spread
and daily-loss caps, and approved a per-operation closure at 44/49 of initial equity.
Native broker funds checks, fresh quotes/calendar, account leases, execution timing,
identity, geometry and enabled-state gates remain mandatory. This does not disable
the existing traditional real-account strategy outside the requested news windows.
Owner confirmation: resume traditional trading 60 minutes after the publication in
both demo and real. NewsFixedLots=0 inherits the account's configured original lot;
optional NewsRiskPercent is an explicit alternative, not a silently changed default.

## Delivered components

`runtime/macro-news/news_calendar.py` parses the official BLS release tables and ICS,
retains reference-period identities across rescheduling, rejects conflicting evidence,
and reads explicit timed Fed calendar rows as information only. ICS coverage is not
extrapolated. Official release tables remain primary beyond the ICS published horizon.
`service.py` stores events and audit in a private SQLite WAL database, updates local
feeds atomically, checks NTP, and publishes sanitized account-scoped evidence to the
authenticated `macro-news` Edge Function. A direct BLS HTTP403 on this VPS is handled
by an authenticated relay fetching the same fixed official URLs from Edge; arbitrary
URLs and redirects are rejected. No commercial consensus source is configured.

`NewsEngine.mqh` and `NewsPolicy.mqh` are used by the additive owner adapter
`MacroNewsEA.mq5` and the existing Labs wrapper. All new news inputs remain separate
from the private original's inputs. Current defaults are NFP TP30, CPI/PPI TP15,
SL0 and pending expiry120. Maximum spread and daily monetary loss are explicitly zero
(disabled custom gates). News execution is enabled; simulation and demo-only are off.
NewsBrokerMarginOnly=true delegates funds admission to OrderCalcMargin and OrderCheck,
without the traditional strategy's margin-percentage reserve or USD40 floor. It does
not increase or resize the configured lot. Optional original risk gates remain available
if broker-only mode is disabled. With no SL,
percentage risk sizing is rejected and prospective stop risk is unknown, never zero.
Inherited volume and native volume min/max/step rules still apply. The traditional EA's
capital, margin-percentage, SL and risk rules remain unchanged. A configured positive
daily limit is supported, but current owner policy explicitly disables that gate.
The original traditional strategy continues outside the protected windows.

Real-USD admission update: the owner approved lot reduction down to the valid symbol
minimum and a capital reference of 1.10 times the broker-calculated loss for the given
volume. Traditional entries use their existing actual SL. News entries with SL0 use
an adverse USD10 PRICE movement only as an admission benchmark, not an attached stop.
USD10 of calculated monetary loss implies USD11 required equity; USD20 implies USD22.
Both still require native margin and OrderCheck. No minimum is invented for another
contract/currency. The USD40 floor and fixed USD10 monetary ceiling are removed.
Prepared owner includes now redirect the original sizing/final guards through this
shared policy; the original private MQ5 file remains unchanged. Demo sizing is preserved.

Pending orders are preflighted with a prospective TP, then submitted without a TP so
a gap cannot execute a target measured from the old pending level. A durable target
sidecar is flushed before submission. OnTradeTransaction attaches/verifies TP from
the actual position entry; ticks and timer reconcile/retry it, including after restart
and after the release drops out of the current calendar feed. If the target is already
reached, request and verify a position close. Broker disconnection, freeze/stops rules,
liquidity and partial fills can delay or reject management; an exact exit is not promised.
Only news magic positions with exclusively owned entry history are modified. The original
SL is preserved if a user adds one manually. Pending expiry affects only pending orders.

### Capital protection versus broker margin

US$49 / loss US$44 is a user-approved per-operation closure fraction, not a calculation
of margin, leverage or the broker's Stop Out. Before submission persist initial account
equity, currency and the rounded cash threshold `initialEquity * 44/49` in version2
of the private target sidecar. The initial equity is captured before the order is sent.

| Initial equity | Configured lot, if broker admits it | Closure request threshold |
|---:|---:|---:|
| US$49 | 0.01 | -US$44 |
| US$49 | 0.02 | -US$44 |
| US$98 | 0.02 | -US$88 |

Position PNL, swaps, known commissions/fees and realized partial exits are summed from
broker records. At the threshold flush a durable closure latch, request full close and
verify actual disappearance of the position. Partial/rejected/uncertain closes retry,
including after price recovery and EA restart. The equity reference never shrinks with
drawdown or changes after deposits. No stop is placed at that threshold on the broker
server. A gap/disconnection can overshoot it, and independent broker Stop Out can occur
first. The threshold is neither guaranteed maximum loss nor a broker liquidation level.

Spread is Ask minus Bid in instrument-price units, independent of capital. No universal
broker maximum spread is inferred. Zero disables only the custom cap: quotes must still
be valid/recent, Ask+10 distance legal, and OrderCheck successful. Broker-admitted funds
are checked for the selected lot; the module never chooses the largest possible lot.
Scoped telemetry reports equity, used/free margin, native Stop Out and any persisted
operation reference/threshold without account IDs. Old sidecars without initial-equity
evidence cannot invent a historical protection reference. Pending expiry never closes
an already active position, but TP and the new capital-protection policy can do so.

Order authority is an exclusive, flushed `FILE_COMMON` journal per account/symbol/release
window. A consumed or uncertain attempt is never retried automatically. Pending orders,
positions and broker history are reconciled. Managed accounts are unique in the existing
Labs controller and owner logins are protected. Independent external MT5 installations
on another VPS are outside this authority and must not run this news magic concurrently;
that deployment would require a shared cross-host lease before real activation.

`20261206020000_macro_news.sql` adds RLS-protected calendar/runtime tables, service-only
ingestion and `get_macro_news()` with caller permissions. Members receive their current
connection's runtime evidence; the existing Labs owner can see owner/slot evidence.
`MacroNewsDashboard.jsx` is available in Galaxy Labs > Macro News; it includes monthly
selection, filters, Colombia/NY/UTC/broker clocks, countdown, fresh quotes, confirmed
order distinction, upcoming releases and JSON export. Risk inputs are editable in MT5
presets, not by chat. Galaxy AI reads the same authorized RPC and cannot send commands.

## Deployment observations

On 2026-12-06 both owner Trade tabs were inspected with no positions or pending orders.
The original private MQ5 file was preserved. Owner demo loaded the additive adapter;
the three connected Labs terminals updated through their existing controller's fresh
heartbeat / disabled entries / flat-account / analytics-flush admission. Their original
active/paused states were retained. The owner's real terminal already had
AllowLiveTrading=0 and only the preflight script configured; its adapter binary was
staged without enabling that previously disabled account. Future Labs demo and real
connections use the updated template. A previously downloaded official MT5 update
caused owner demo's initial restart handoff to exit; it was completed in an isolated
temporary unit and the normal original service was restored.

## Historical replay and evidence limits

`replay.py --calendar historical.json --ticks ticks.csv --policy policy.json --output report.json`
is an offline, explicit-cost bid/ask model. Calendar records require `known_at_utc`,
`historical_snapshot=true` and source evidence. Current calendar data is not a substitute
for archived calendars; economic values are never used before publication. Ticks require
`at_utc,bid,ask`; the policy requires lots, tick size, account-currency profit per price
unit per lot, SL/TP, expiry, spread, latency, commission and slippage assumptions.
It reports grouped events, expiries, pre-news triggers, modeled returns and entry
slippage, with results separated by family. Closed-trade drawdown is explicitly not
intratrade equity drawdown. Best quotes do not prove liquidity or actual fills.
The synthetic tests validate the model; they are not historical performance evidence.
No real historical-tick performance backtest or forward news trade was run for this
release: approved news risk and independently archived historical inputs are absent.

## Recovery and rollback

The synchronizer runs as `galaxy-macro-news.service`. Its private state lives in
`/var/lib/galaxy-macro-news`; the SQLite database retains the last valid evidence on
source failure, while freshness rules prevent news submission with stale confirmation.
Create `/var/lib/galaxy-macro-news/EMERGENCY_STOP` to block entries and cancel only this
module's pending orders. Original SL/trailing management remains available. Remove it
only after the fault has been reviewed. No automatic market exit of a news position is
invented; its approved per-family TP remains managed and a manually added SL is preserved.

Before restoring a binary, disable new entries and require fresh flat-account evidence.
Private original binaries are in `/var/lib/galaxy-macro-backups/20261206-news-v1`.
Restore owner binaries only while flat, then restart their existing terminal service.
For Labs restore the template and its matching `binary-release.json` hash/accountTypes;
let the controller perform its existing safe admission. Preserve account presets and
credentials. Do not stop the calendar feed while an adapter remains installed: missing
feeds block new entries. Do not delete a submission journal to retry an uncertain order;
reconcile its broker orders, positions and history first.

## Authenticated position management

The optional traditional stop preference is connection-owned: BE at the existing +5 USD trigger, held at entry until +20 USD favorable price movement, then the existing 5 USD trailing distance. Existing stop improvement, tick rounding and native validity checks remain. News stops and capital protection do not change. Only the verified Elkin identity may queue an exact-position profit close; member preference changes and owner close requests use the user JWT and independent SQL authorization.

`TradeControl.mqh` consumes a private atomic CSV delivered by the calendar service from authenticated SQL jobs. It rechecks account/position identity and positive net including known entry costs and swap before a single synchronous broker close. A durable claim prevents automatic replay. Commands expire after 30 seconds. Observed configuration revisions, requested/confirmed outcomes and position evidence are scoped to the connection. The service never submits a broker order itself.

Owner demo upgrades use `RuntimeProbe.mq5`, an indicator with no trading calls, and a private `owner-demo-upgrade.json` marker. The marker pauses only that terminal's entries while leaving existing management running. The updater requires fresh native zero positions/orders plus confirmed entry blocking, persists its authorization, then installs/restarts. A separate global emergency stop stays active across this upgrade. Real owner trading is never enabled by an upgrade.

## Validation and release

Use simulated clocks for EST/EDT, gate/exit boundaries and submission windows. Compile
against actual MetaEditor without publishing private includes or EX5. Deploy binaries
only to verified flat terminals, preserving presets, credentials and original source.
Never interrupt terminals managing open positions. Keep original EX5 and service
configuration for rollback. Actual tick backtesting and forward profitability evidence
must be distinguished from unit tests and execution simulations; none is implied.

Official references: [BLS](https://www.bls.gov/schedule/),
[BLS iCalendar](https://www.bls.gov/schedule/news_release/bls.ics),
[Federal Reserve](https://www.federalreserve.gov/monetarypolicy/fomccalendars.htm),
[NIST DST](https://www.nist.gov/pml/time-and-frequency-division/popular-links/daylight-saving-time-dst),
[Colombia legal time](https://horalegal.inm.gov.co/),
[MQL5 calendar](https://www.mql5.com/en/docs/calendar),
[Buy Stop](https://www.mql5.com/en/docs/standardlibrary/tradeclasses/ctrade/ctradebuystop).

## Seguimiento bilateral y congelación (9 de diciembre de 2026)

Esta ampliación sustituye la colocación anterior de una sola Buy Stop. Se prepara una pareja por evento: Buy Stop a Ask +10 USD y Sell Stop a Bid −10 USD, redondeadas hacia fuera al tick. Ambas se validan antes del primer envío y cada lado vuelve a validar cotización, autorización, exposición y margen antes de enviarse. No se incrementa el lotaje configurado. Se conservan los objetivos NFP 30 / CPI-PPI 15 desde la ejecución real, la protección de capital y el vencimiento de pendientes a T+120.

El seguimiento usa ticks y temporizador, con un máximo de diez intentos por segundo y sin modificar niveles que no cambian. Desde T−1 segundo no se envían nuevas modificaciones; una marca durable impide reanudar el seguimiento tras retrocesos del reloj o reinicios. No se cambia volumen ni vencimiento. El instante de aceptación por el servidor depende de latencia y bróker.

El primer fill, incluso parcial, cancela todas las pendientes restantes del mismo evento. Se reconcilian historial, transacciones y posiciones porque [MT5 no garantiza el orden de llegada de las transacciones](https://www.mql5.com/en/docs/event_handlers/ontradetransaction). Esta cancelación no es atómica: un movimiento rápido puede ejecutar los dos lados. Una preparación interrumpida conserva una instrucción durable de cancelación, sin reenvío de órdenes inciertas. Nunca se cancelan órdenes de otra magia o evento.

Validación: políticas reales de MQL traducidas para comprobar distancias, ticks y fronteras de tiempo; TestNewsStraddle.mq5 ejecuta el código de producción con APIs del bróker sustituidas por fixtures, sin órdenes reales. Cubre rechazos, revocación, respuesta tardía, fills antes de aparecer la posición y congelación persistente. Los adaptadores principal y comunitario y el EA privado se compilan con MetaEditor.
