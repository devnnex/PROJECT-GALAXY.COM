# Galaxy Liquidity Strategies Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add account-selectable liquidity sweep and adaptive runner EAs, transparent signal quality, and a real versioned learning pipeline while preserving all existing accounts and controls.

**Architecture:** Native MQL policies and durable execution own trade decisions. PostgreSQL stores desired settings, observed confirmations and private learning data; the Python controller delivers settings and samples, and a separate low-priority learner trains/promotes numeric artifacts. React displays desired versus confirmed state and explanation.

**Tech Stack:** Existing MQL5, Python standard library, PostgreSQL/Supabase, React/Vite, Vitest/PGlite and native mocked fixtures. No new package dependencies.

**Spec:** `docs/superpowers/specs/2026-12-11-galaxy-liquidity-strategies-design.md` (approved by user in chat).

## Global Constraints

- Three IDs: `ranges`, `liquidity_sweep`, `adaptive_runner`; existing connections default to `ranges`.
- New strategies selectable in real and demo only by explicit account selection.
- M5 signals; closed M15 context. Sweep enters T−5 through T−1, TP10; initial SL behind wick with maximum 10 PRICE distance, not a USD10 account-money cap.
- Runner initial TP30, one conditional extension to60; own monotonic protection and trailing; same maximum initial SL distance10.
- Preserve account risk/margin, pauses, manual exposure exclusion, news protection, lot overrides, existing APIs and private original source.
- One automatic exposure per account; exact native identity and durable no-resend claims. Original strategy and other owners' terminals are not rewritten or activated.
- No actual live test orders. No fake trained-model status or win probabilities. No public credentials, private strategy source or compiled EX5.

## Review Focus

- Selecting a different strategy during exposure queues it and stops further old entries; management of the existing position continues after restart.
- Quote gaps and fills near distance10 do not turn a skipped signal into an SL inside the wick or a wider risk allowance.
- Manual Modify/BE/Close on new positions must not let the legacy engine restore TP15 or another strategy's stages.
- Pre-close data and learning labels must not use the eventual completed candle or future features.
- Older EAs, stale proofs, missing models and partial rollout must never be displayed as successfully switched or silently select another strategy.

## Shared contracts

### Configuration and observation

`galaxy_labs_connections`: add `strategy_id text default 'ranges'`, `strategy_revision bigint default0`.

RPC `set_galaxy_lab_strategies(p_request_id uuid,p_strategy text,p_targets jsonb)` where targets are unique `{connectionId,revision}` (1..12; members max3 and own only). CAS every target before any write; stable request ID idempotency. Return `{requestId,strategyId,results:[{connectionId,strategyId,strategyRevision}],serverNow}`. Do not change desired_state/lot_size or auto-resume.

Member and admin connection views add `strategyId`, `strategyRevision`, `activeStrategyId`, `activeStrategyRevision`, `strategySupported`, `strategyStatus`, `strategySignal`, `strategyLearning`. Claim jobs add `strategyId`, `strategyRevision`, `strategyModel` (artifact for that requested ID or null).

Heartbeat adds `strategyControlVersion:1`, `activeStrategyId`, `activeStrategyRevision`, `strategyStatus` (`active`, `pending`, `waiting_exposure`, `stale`, `model_invalid`), `strategySignal` and `strategyLearning`. Old heartbeat fields and tradeControl version3 remain compatible.

`strategySignal` null or `{id,at,side,setup,state,quality,components,entry,sl,tp,slDistance,tpDistance,estimatedLoss,currency,reason,modelVersion}`. States `candidate`,`executed`,`blocked`; sideBUY/SELL; quality0..100, components named bounded numbers; unavailable amounts null. `strategyLearning` = `{state:'collecting'|'validated'|'paused',version:null|positiveInt,samples:nonnegativeInt,validationSamples:nonnegativeInt}`.

### Native configuration file

New `galaxy-strategy-control.csv`, separate from the legacy manual-command CSV. Single data line, UTF8, comma separated:
`1,publishedEpoch,validUntilEpoch,login,mode,server,symbol,connectionUuid,revision,strategyId`
TTL60 maximum; exact server/symbol/UUID; modes0/2; no stale revision; persist accepted strategy/revision by account+scope. Initial preparation writes this before launching an allocated terminal. Controller refreshes it each job. Missing/stale config blocks new automatic entries but not SL management. No change to owner adapters' active strategy.

Numeric model delivery: `galaxy-strategy-model.csv`: first line `1,sha256,strategyId,modelVersion,policyVersion,featureVersion,trainingCount,validationCount,bias`; next three lines exactly8 finite numbers each: weights, means, scales (>0). Hash is SHA256 of the UTF8 data lines after the hash header joined with LF, published with the artifact by the controller; native bounded parser verifies hash/limits. Missing model => explicit technical policy/collecting; malformed delivered active artifact => no entries/model_invalid. Root coordinates exact hash helper with native implementer.

### Learning sample transport

Native atomic snapshot `galaxy-strategy-observations.json`: `{schema:1,login,mode,server,symbol,commandVersion,events:[...]}` with bounded events. An outcome record is `{id,groupId,at,strategyId,policyVersion:1,features:[8 finite numbers],label:0|1|null,netReturnR:number|null,reason}`. Candidate ID is stable per native setup/bar/side; groupId is strategy+setup+side+UTC M5 bar to deduplicate across accounts/feeds. Features fixed order: wickRatio,reclaimATR,trendATR,momentumATR,spreadATR,rangeATR,sessionSin,sessionCos. Unresolved/gapped observations have labelnull. Net returnR includes verified execution costs when available; otherwise null, never fabricated as zero costs. Actual execution outcomes may supplement observations with known net return.

Worker route `worker-strategy-samples`: `{id,version,leaseToken,samples:[outcomeRecord]}` => RPC `ingest_galaxy_strategy_samples(p_id uuid,p_version bigint,p_lease_token uuid,p_samples jsonb)`. Submit before the ordinary report clears its lease. Idempotent sample keys; actual identity/version must match.

Worker route `worker-strategy-training`: `{strategyId}` => service RPC `get_galaxy_strategy_training(p_strategy text)` returns `{samples:[...],activeModel:null|artifact}` up to5000 records, chronological, no credentials or member identities needed for training.

Worker route `worker-strategy-model`: `{strategyId,model:artifact}` => `publish_galaxy_strategy_model(p_strategy text,p_model jsonb)`; validated worker only, private RLS tables. Artifact `{version,policyVersion:1,featureVersion:1,weights:[8],mean:[8],scale:[8],bias,trainSamples,validationSamples,trainingThrough,validationThrough,trainedAt,metrics,sha256}`. Database assigns increasing version and checks monotonic evaluation boundary; repeats are idempotent. Controller builds/verifies native wire hash from numeric fields, independently of JSON key order.

## Task 1: Native policies, engine and durable management

**Files:** create `runtime/galaxy-labs/StrategyPolicy.mqh`, `StrategyEngine.mqh`, `StrategyLearning.mqh`, `TestStrategyEngine.mq5`; modify `GalaxyLabs.mq5`, `TradeControl.mqh`, `FleetTrade.mqh`, `prepare-build.mjs`, and additive owner compatibility declarations only if compilation requires. Private original stays unchanged.

**Consumes:** Native config/model contracts above and existing lot/risk/broker APIs. **Produces:** `StrategyPulse(bool entryAllowed)`, `StrategyManage()`, `StrategyOwnPositionSelected()`, `StrategySnapshotFields()`/heartbeat fields, atomic observations and durable per-position policy/model state. Implementer may pick helper signatures, but publish them to root before integration.

- [ ] Write failing actual-policy/native tests for mirrored Sweep, T−5/T−1 boundaries, no bar0 future leakage, wick maximum10 and Runner closed-bar confirmation.
- [ ] Implement signal/quality functions with spec thresholds and pure inputs, then verify native fixture expectations.
- [ ] Implement bounded file parsing, pending/apply CAS, one exposure and durable claim/receipt reconciliation using actual average fill. Persist immutable strategy per position and initialR.
- [ ] Implement exits, Sweep BE+1 at+5, Runner TP30→60 and ATR trailing, partial fills/restarts, interaction with manual ownership. Test restart and failed persistence before claiming confirmation.
- [ ] Implement shadow observations/labels and native numeric inference; first model absence is collecting, invalid active delivery blocks entries. Model cannot bypass hard signal/risk rules.
- [ ] Compile in private output with MetaEditor, execute mocked native fixtures without broker permissions, report exact helpers/wire requirements. Root handles deployment and commit.

## Task 2: Authenticated account configuration and learning storage

**Files:** create `supabase/migrations/20261211010000_galaxy_strategy_modes.sql`, `supabase/functions/galaxy-labs/strategies.js`, `tests/galaxy-strategies-database.test.js`, `tests/galaxy-strategies-handler.test.js`; modify `galaxy-labs/handler.js`, `protocol.js`. Do not change schema.sql or generic deployment scripts (root integrates those).

**Consumes/produces:** exact RPC/view/worker contracts above. Extra heartbeat fields are strict bounded whitelists; retain all old proof/risk checks. Migration may wrap the existing report/view/claim functions once; apply it twice in tests.

- [ ] Failing PGlite tests: member own3 versus foreign accounts; Elkin group; CAS all-or-none; UUID retry idempotency; no activation/lot/strategy changes to existing account by migration; old EA does not assert active new strategy.
- [ ] Implement schema/RLS/settings RPC, views and claim metadata, and worker observation ingestion before lease release.
- [ ] Implement private sample/model tables, training fetch and monotonic model publication with shape/range bounds and no member publish access.
- [ ] Add gateway tests for exact user JWT, explicit allowed fields, worker-only routes, forged roles/identities, malformed arrays and resource bounds; ensure unauthorized requests cannot store samples/models.
- [ ] Run targeted/full tests relevant to changed contracts and return files/results. No deployment/commit; root coordinates final integration.

## Task 3: Account selector, status and transparent explanations

**Files:** create `src/components/LabsStrategySelector.jsx`, `src/services/labs-strategies.js`, `src/labs-strategies.css`, `tests/labs-strategies.test.jsx`; modify `GalaxyLabs.jsx`, `LabsFleetDesk.jsx`, `src/services/galaxy-labs.js` and relevant service tests only.

**Consumes:** view fields and set-strategies API above. **Produces:** selector at Operar account cards and connected account detail, plus group apply using existing admin/person/ordinal selection. Use `galaxy:labs-strategies-changed` for verified refresh, no local-only active state.

- [ ] Failing service/UI tests for no controls on foreign accounts, old EA unsupported, pending versus actual revisions, missing/stale signal quality not invented, technical score clearly not win probability.
- [ ] Implement accessible compact cards/radios with ranges/Sweep/Runner summaries, requested+confirmed statuses, price-distance versus account-loss distinction and learning states.
- [ ] Reuse per-account selector in account detail and fleet desk; group action does not send trading orders, auto-resume or modify manual SL/TP form fields.
- [ ] Validate desktop/mobile keyboard/focus and neon checkbox visibility, motion preference and no overflow. Tests use native report fixtures and mock backend, never real orders. Root handles integrated browser QA/deployment.

## Task 4: Controller transport and versioned learner

**Files:** modify `runtime/galaxy-labs/worker.py`, `test_worker.py`, `test_capacity.py`; create `runtime/galaxy-labs/strategy_learning.py`, `test_strategy_learning.py`, `strategy-learning.service`, `strategy-learning.timer`; update provision only to install inactive service/transport support.

**Consumes:** shared sample/model/API files above. **Produces:** exact native config and bounded model file, sample forwarding before worker report, and standard-library learner process `run_once(api)`.

- [ ] Failing tests for server/symbol/UUID binding, first-start config, settings changes on existing active slots without restart, malformed artifact blocking versus absent model, unchanged range jobs and legacy snapshots.
- [ ] Implement controller atomic writes and outcome snapshot checks; avoid credential duplication or altered entry leases.
- [ ] Failing learner tests for200train/100validation, per-class minima, group/time overlap, missing costs, bad coefficients, insufficient/new validation data, inferior candidates and no promotion.
- [ ] Implement normalized L2 logistic training on chronological grouped data, bounded artifact, log-loss and economic/drawdown checks. Require enough known-cost validation outcomes for economic comparison; never turn null costs into zero. Preserve old model when evidence is incomplete. Track consumed validationThrough; no re-promotion of same window.
- [ ] Keep process low priority/single-instance and guard resources; no training in terminal/controller hot loops. Test with synthetic fixtures only, never advertise fixture accuracy as market performance.

## Task 5: Integration, verification and publication

**Files:** `supabase/schema.sql`, `scripts/deploy-galaxy-labs.mjs`, `scripts/prepare-macro-private.mjs`, runtime docs, `dist/`, release notes, checked-in fixtures.

- [ ] Integrate contracts; review with fresh agent for money/unit ambiguity, source ownership, duplicate orders, stale config, open-position switching, invalid model and chronological leakage.
- [ ] Run Vitest, Python suites, existing risk/stop/news boundaries, private compile and native mocked fixtures. Run browser QA on member/admin selection, queued changes, learning status and mobile widths. Build and security audit.
- [ ] Deploy incremental SQL and gateways first, then transport and native binary via existing native-flat upgrade gate. Install low-priority learner timer. Existing strategy selection remains ranges and all prior pause/owner states preserved.
- [ ] Verify live read-only health/proofs and anonymous denials, no test trades. Publish main, mirror approved tracked changes to outer project, wait for CI/Pages/CodeQL and verify public assets.
- [ ] Final answer states path to selector, what shipped, validation, first-model data status, and any native update awaiting flat state. Do not mark pending trained models as already available.
