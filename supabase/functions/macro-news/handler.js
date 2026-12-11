import {fleetInput,fleetResultId} from './fleet.js';
import { readBoundedJson, workerAuthorized } from '../galaxy-labs/protocol.js';

const eventFields = ['event_id','event_group_id','event_type','event_name','country','currency','reference_period','source_name','source_url','source_uid','source_timezone','scheduled_at_utc','scheduled_at_new_york','scheduled_at_bogota','scheduled_at_broker','execution_at_utc','execution_at_bogota','daylight_saving_active','verification_status','last_verified_at','trading_allowed','trading_strategy','execution_status','previous_value','forecast_value','actual_value','revised_previous_value','order_ticket','audit_log'];
const reportFields = ['target','connectionId','asOf','mode','state','reason','brokerOffset','ask','bid','quoteTime','entry','ticket','eventKey','releaseUtc','traditionalBlocked','simulation','retcode','audit','policy','account','capitalProtection','tradeControl','identityKey','server','symbol'];
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[1-8][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i;
const closeResults=new Set(['','CLOSED','OPENED','UNCONFIRMED','EXPIRED','POSITION_CHANGED','QUOTE_UNAVAILABLE','NOT_IN_PROFIT','TRADING_UNAVAILABLE','EXPOSURE_EXISTS','RISK_REJECTED','NEWS_BLOCKED','LOT_CHANGED','ORDER_REJECTED','MODIFIED','BE_ARMED','BE_APPLIED','INVALID_STOPS']);
const families = new Set(['US_NFP','US_CPI','US_PPI','US_FOMC','US_FOMC_MINUTES']);
const tradingFamilies = new Set(['US_NFP','US_CPI','US_PPI']);
const states = new Set(['SCHEDULED','VERIFIED','ARMED','VALIDATING','SUBMITTING','PENDING','TRIGGERED','PRE_NEWS_TRIGGER','EXPIRED','CANCELLED','BLOCKED','SKIPPED','ERROR','COMPLETED']);
const select = (object, fields) => Object.fromEntries(fields.filter(key => Object.hasOwn(object, key)).map(key => [key, object[key]]));

export function validateMacroSync(body, now = Date.now()) {
  if (!Array.isArray(body.events) || body.events.length > 100 || !Array.isArray(body.reports) || body.reports.length > 14 || Math.abs(now - Date.parse(body.asOf)) > 90000 || !Number.isFinite(Date.parse(body.asOf))) throw Error('INVALID_REQUEST');
  const events = body.events.map(raw => {
    if (!raw || typeof raw !== 'object') throw Error('INVALID_REQUEST');
    const e = select(raw, eventFields);
    let source; try { source = new URL(e.source_url); } catch { throw Error('INVALID_REQUEST'); }
    if (!families.has(e.event_type) || e.country !== 'US' || e.currency !== 'USD' || typeof e.event_id !== 'string' || !/^[A-Za-z0-9:_-]{3,100}$/.test(e.event_id)
      || typeof e.event_name !== 'string' || e.event_name.length > 180 || source.protocol !== 'https:' || source.username || source.password
      || !(tradingFamilies.has(e.event_type) ? source.hostname === 'www.bls.gov' && source.pathname.startsWith('/schedule/') : source.hostname === 'www.federalreserve.gov')
      || !Number.isFinite(Date.parse(e.scheduled_at_utc)) || !Number.isFinite(Date.parse(e.last_verified_at)) || Date.parse(e.last_verified_at) > now + 5000
      || typeof e.trading_allowed !== 'boolean' || (e.trading_allowed && (!tradingFamilies.has(e.event_type) || e.verification_status !== 'VERIFIED'))
      || (e.audit_log && (!Array.isArray(e.audit_log) || e.audit_log.length > 20))) throw Error('INVALID_REQUEST');
    // This calendar transport has no authorized actual/consensus provider.
    for (const key of ['previous_value','forecast_value','actual_value','revised_previous_value']) if (e[key] != null) throw Error('INVALID_REQUEST');
    return e;
  });
  if (new Set(events.map(e => e.event_id)).size !== events.length) throw Error('INVALID_REQUEST');
  const reports = body.reports.map(raw => {
    if (!raw || typeof raw !== 'object') throw Error('INVALID_REQUEST');
    const r = select(raw, reportFields);
    if (!/^(owner-(demo|real)|slot-(?:[1-9]|1[0-2]))$/.test(r.target) || !states.has(r.state) || !/^[A-Z0-9_]{1,100}$/.test(r.reason)
      || !Number.isInteger(r.asOf) || Math.abs(now / 1000 - r.asOf) > 30
      || ![0,2].includes(r.mode) || !Number.isInteger(r.brokerOffset) || Math.abs(r.brokerOffset) > 64800
      || typeof r.traditionalBlocked !== 'boolean' || typeof r.simulation !== 'boolean'
      || typeof r.ticket !== 'string' || !/^\d{1,20}$/.test(r.ticket)
      || (r.target.startsWith('slot-') && !/^[0-9a-f-]{36}$/.test(r.connectionId || ''))
      || (r.audit && (!Array.isArray(r.audit) || r.audit.length > 80))) throw Error('INVALID_REQUEST');
    for (const key of ['ask','bid','entry']) if (r[key] !== null && (!Number.isFinite(r[key]) || r[key] <= 0)) throw Error('INVALID_REQUEST');
    if (r.policy != null) {
      r.policy=select(r.policy,['takeProfitNFPUSD','takeProfitCPIUSD','takeProfitPPIUSD','stopLossUSD','pendingExpirySeconds','riskConfigured','maxSpreadUSD','maxDailyLoss','brokerMarginOnly','capitalLossPercent','tradingEnabled','demoOnly','reduceRealLotToFit','realCapitalMultiplier','realBenchmarkMoveUSD']);
      if (!['takeProfitNFPUSD','takeProfitCPIUSD','takeProfitPPIUSD'].every(key=>Number.isFinite(r.policy[key])&&r.policy[key]>0)
        || !Number.isFinite(r.policy.stopLossUSD) || r.policy.stopLossUSD<0
        || !Number.isInteger(r.policy.pendingExpirySeconds) || r.policy.pendingExpirySeconds<=0 || r.policy.pendingExpirySeconds>86400
        || typeof r.policy.riskConfigured!=='boolean') throw Error('INVALID_REQUEST');
      for(const key of ['maxSpreadUSD','maxDailyLoss']) if(r.policy[key]!=null&&(!Number.isFinite(r.policy[key])||r.policy[key]<0)) throw Error('INVALID_REQUEST');
      if(r.policy.capitalLossPercent!=null&&(!Number.isFinite(r.policy.capitalLossPercent)||r.policy.capitalLossPercent<=0||r.policy.capitalLossPercent>=100)) throw Error('INVALID_REQUEST');
      for(const key of ['brokerMarginOnly','tradingEnabled','demoOnly','reduceRealLotToFit']) if(r.policy[key]!=null&&typeof r.policy[key]!=='boolean') throw Error('INVALID_REQUEST');
      for(const key of ['realCapitalMultiplier','realBenchmarkMoveUSD']) if(r.policy[key]!=null&&(!Number.isFinite(r.policy[key])||r.policy[key]<=0)) throw Error('INVALID_REQUEST');
    }
    if(r.account!=null){
      r.account=select(r.account,['currency','equity','margin','freeMargin','stopOutMode','stopOutLevel','marginCallLevel']);
      if(typeof r.account.currency!=='string'||!/^[A-Z]{3,8}$/.test(r.account.currency)||![0,1].includes(r.account.stopOutMode)
        || !['equity','margin','freeMargin','stopOutLevel','marginCallLevel'].every(key=>Number.isFinite(r.account[key]))) throw Error('INVALID_REQUEST');
    }
    if(r.capitalProtection!=null){
      r.capitalProtection=select(r.capitalProtection,['capitalReference','lossLimit','currency','triggered']);
      const p=r.capitalProtection;
      if(!Number.isFinite(p.capitalReference)||p.capitalReference<=0||!Number.isFinite(p.lossLimit)||p.lossLimit<=0||p.lossLimit>=p.capitalReference
        || typeof p.currency!=='string'||!/^[A-Z]{3,8}$/.test(p.currency)||typeof p.triggered!=='boolean') throw Error('INVALID_REQUEST');
    }
    if(r.tradeControl!=null){
      const c=select(r.tradeControl,['version','ready','holdBreakEven','preferenceRevision','position','lastRequest','lastResult',
       'autoPaused','accountEnabled','manualExposure','uncertain','exposure','automationState','canBuy','canSell','requestedLot','stopDistanceUSD','lastVolume','lastTicket','positions','exitMode']);
      if(c.ready!==undefined&&typeof c.ready!=='boolean')throw Error('INVALID_REQUEST');
      c.ready=c.ready===true;
      if(!/^[a-f0-9]{64}$/.test(r.identityKey||'')||![1,2,3].includes(c.version)||typeof c.holdBreakEven!=='boolean'||!Number.isSafeInteger(c.preferenceRevision)||c.preferenceRevision<0
        ||typeof c.lastRequest!=='string'||(c.lastRequest!==''&&!uuid.test(c.lastRequest))||!closeResults.has(c.lastResult))throw Error('INVALID_REQUEST');
      if(c.position!==null){
        const p=select(c.position||{},['ticket','positionId','kind','net','inProfit','side','volume']);
        if(!/^[1-9][0-9]{0,19}$/.test(p.ticket||'')||!/^[1-9][0-9]{0,19}$/.test(p.positionId||'')||!['traditional','news','manual'].includes(p.kind)
          ||typeof p.inProfit!=='boolean'||(p.net!==null&&(!Number.isFinite(p.net)||Math.abs(p.net)>1e12))||(p.inProfit&&!(p.net>0)))throw Error('INVALID_REQUEST');
        c.position=p;
        if(c.version>=2&&(!['BUY','SELL'].includes(p.side)||!Number.isFinite(p.volume)||p.volume<=0||p.volume>1000000))throw Error('INVALID_REQUEST');
      }
      if(c.version>=2){
       for(const key of ['autoPaused','accountEnabled','manualExposure','uncertain','exposure','canBuy','canSell'])if(typeof c[key]!=='boolean')throw Error('INVALID_REQUEST');
       for(const key of ['requestedLot','stopDistanceUSD','lastVolume'])if(!Number.isFinite(c[key])||c[key]<0||c[key]>1000000)throw Error('INVALID_REQUEST');
       if(!['AUTO','PAUSED','MANUAL','ACCOUNT_PAUSED','NEWS','VERIFYING'].includes(c.automationState)||!/^\d{1,20}$/.test(c.lastTicket||''))throw Error('INVALID_REQUEST');
       if(c.lastResult==='OPENED'&&(!(c.lastVolume>0)||c.lastTicket==='0'))throw Error('INVALID_REQUEST');
      }
      if(c.version===3){
       if(!Array.isArray(c.positions)||c.positions.length>16||!['fixed','legacy'].includes(c.exitMode)||typeof r.server!=='string'||!/^[A-Za-z][A-Za-z0-9 ._-]{2,79}$/.test(r.server)||typeof r.symbol!=='string'||!/^(XAUUSD|GOLD)[A-Za-z0-9._-]{0,12}$/i.test(r.symbol))throw Error('INVALID_REQUEST');
       c.positions=c.positions.map(p=>{
        if(!p||!/^[1-9][0-9]{0,19}$/.test(p.ticket||'')||!/^[1-9][0-9]{0,19}$/.test(p.positionId||'')||!['BUY','SELL'].includes(p.side)||typeof p.breakEvenArmed!=='boolean'||!['volume','entry','sl','tp'].every(k=>typeof p[k]==='number'&&Number.isFinite(p[k])&&p[k]>=0&&p[k]<=1e12)||p.volume<=0||p.entry<=0||(p.net!==null&&(typeof p.net!=='number'||!Number.isFinite(p.net)||Math.abs(p.net)>1e12)))throw Error('INVALID_REQUEST');
        const position=select(p,['ticket','positionId','side','volume','entry','sl','tp','net','breakEvenArmed']);
        if(p.strategyId!==undefined){
         if(!['liquidity_sweep','adaptive_runner'].includes(p.strategyId)||p.exitPolicy!==(p.strategyId==='liquidity_sweep'?'sweep_v1':'runner_v1')
           ||(p.modelVersion!==null&&(!Number.isSafeInteger(p.modelVersion)||p.modelVersion<1))
           ||!Number.isFinite(p.initialR)||p.initialR<=0||p.initialR>1000000||typeof p.manualManagement!=='boolean')throw Error('INVALID_REQUEST');
         Object.assign(position,select(p,['strategyId','exitPolicy','modelVersion','initialR','manualManagement']));
        }
        return position;
       });
      }
      r.tradeControl=c;
    }
    return r;
  });
  return { events, reports, asOf: body.asOf };
}

export function createMacroHandler({ authenticate, userRpc, adminRpc, workerToken, crypto: cryptoApi = globalThis.crypto, now = () => Date.now(), fetcher = fetch, allowedOrigins = ['https://devnnex.github.io','http://localhost:5173','http://127.0.0.1:5173'] }) {
  return async request => {
    const origin = request.headers.get('origin');
    const headers = { 'Content-Type':'application/json', 'Cache-Control':'no-store', Vary:'Origin', 'Access-Control-Allow-Headers':'authorization,x-client-info,apikey,content-type,x-galaxy-labs-worker', 'Access-Control-Allow-Methods':'POST,OPTIONS', ...(allowedOrigins.includes(origin) ? {'Access-Control-Allow-Origin':origin} : {}) };
    const json = (body, status = 200) => new Response(JSON.stringify(body), {status, headers});
    if (origin && !allowedOrigins.includes(origin)) return json({error:'ACCESS_DENIED'},403);
    if (request.method === 'OPTIONS') return new Response(null,{status:204,headers});
    if (request.method !== 'POST') return json({error:'INVALID_REQUEST'},405);
    try {
      const body = await readBoundedJson(request, 131072);
      if (body?.action === 'official-source') {
        if (!await workerAuthorized(request.headers.get('x-galaxy-labs-worker') || '', workerToken?.() || '', cryptoApi)) return json({error:'AUTH_REQUIRED'},401);
        // Fixed public government resources only; never fetch an arbitrary supplied URL.
        const sources = { ics:'https://www.bls.gov/schedule/news_release/bls.ics', US_NFP:'https://www.bls.gov/schedule/news_release/empsit.htm', US_CPI:'https://www.bls.gov/schedule/news_release/cpi.htm', US_PPI:'https://www.bls.gov/schedule/news_release/ppi.htm' };
        if (!Object.hasOwn(sources,body.source)) return json({error:'INVALID_REQUEST'},400);
        const response = await fetcher(sources[body.source],{redirect:'error',signal:AbortSignal.timeout(15000),headers:{'User-Agent':'GalaxyMacroCalendar/1.0'}});
        if (!response.ok) return json({error:'OFFICIAL_SOURCE_UNAVAILABLE'},503);
        const text = await response.text();
        if (text.length>2000000) return json({error:'OFFICIAL_SOURCE_UNAVAILABLE'},503);
        return json({body:text,sourceUrl:sources[body.source],fetchedAt:new Date(now()).toISOString()});
      }
      if (body?.action === 'sync' || body?.action === 'trade-sync') {
        if (!await workerAuthorized(request.headers.get('x-galaxy-labs-worker') || '', workerToken?.() || '', cryptoApi)) return json({error:'AUTH_REQUIRED'},401);
        const data = validateMacroSync(body.action==='trade-sync'?{...body,events:[]}:body, now());
        const ingested=body.action==='trade-sync'
          ?await adminRpc('ingest_galaxy_trade_reports',{p_reports:data.reports,p_as_of:data.asOf})
          :await adminRpc('ingest_macro_news',{p_events:data.events,p_reports:data.reports,p_as_of:data.asOf});
        const controls=await adminRpc('get_galaxy_trade_control_jobs',{});
        const channel=body.action==='trade-sync'?await adminRpc('touch_galaxy_trade_control_worker',{}):null;
        return json({...ingested,controls,...(channel||{})});
      }
      if (!['status','trade-status','trade-batch','trade-batch-result','trade-batch-status','trade-preference','trade-close','trade-entry','trade-automation'].includes(body?.action)) return json({error:'INVALID_REQUEST'},400);
      const authorization=request.headers.get('authorization') || '';
      let profile; try { profile = await authenticate(authorization); } catch { return json({error:'AUTH_REQUIRED'},401); }
      if (!profile || profile.status !== 'ACTIVE' || profile.isGuest || profile.is_guest) return json({error:'ACCESS_DENIED'},403);
      if(body.action.startsWith('trade-')){
        if(body.action==='trade-batch')return json(await userRpc(authorization,'request_galaxy_trade_batch',fleetInput(body)),202);
      if(body.action==='trade-batch-result')return json(await userRpc(authorization,'get_galaxy_trade_batch',{p_id:fleetResultId(body)}));
      if(body.action==='trade-batch-status'){
          if(!Array.isArray(body.scopes)||body.scopes.length<1||body.scopes.length>14||new Set(body.scopes).size!==body.scopes.length
            ||body.scopes.some(scope=>typeof scope!=='string'||(!['owner-demo','owner-real'].includes(scope)&&!uuid.test(scope))))throw Error('INVALID_REQUEST');
          return json(await userRpc(authorization,'get_galaxy_trade_controls',{p_scopes:body.scopes}));
        }
        if(!['owner-demo','owner-real'].includes(body.scope)&&!uuid.test(body.scope||''))throw Error('INVALID_REQUEST');
        if(body.action==='trade-status')return json(await userRpc(authorization,'get_galaxy_trade_control',{p_scope:body.scope}));
        if(body.action==='trade-automation'){
          if(typeof body.paused!=='boolean')throw Error('INVALID_REQUEST');
          return json(await userRpc(authorization,'set_galaxy_automation_pause',{p_scope:body.scope,p_paused:body.paused}),202);
        }
        if(body.action==='trade-entry'){
          if(!['BUY','SELL'].includes(body.side)||!uuid.test(body.requestId||'')||!/^[a-f0-9]{64}$/.test(body.identityKey||''))throw Error('INVALID_REQUEST');
          return json(await userRpc(authorization,'request_galaxy_manual_entry',{p_scope:body.scope,p_side:body.side,p_identity_key:body.identityKey,p_request_id:body.requestId}),202);
        }
        if(body.action==='trade-preference'){
          if(typeof body.holdBreakEven!=='boolean')throw Error('INVALID_REQUEST');
          return json(await userRpc(authorization,'set_galaxy_trade_preference',{p_scope:body.scope,p_hold:body.holdBreakEven}),202);
        }
        if(!/^[1-9][0-9]{0,19}$/.test(body.ticket||'')||!/^[1-9][0-9]{0,19}$/.test(body.positionId||'')||!/^[a-f0-9]{64}$/.test(body.identityKey||''))throw Error('INVALID_REQUEST');
        return json(await userRpc(authorization,'request_galaxy_profit_close',{p_scope:body.scope,p_ticket:body.ticket,p_position_id:body.positionId,p_identity_key:body.identityKey}),202);
      }
      return json(await userRpc(authorization,'get_macro_news',{}));
    } catch (error) {
      const known=['UNSUPPORTED','INVALID_LOT_SIZE','GLOBAL_PAUSED','INVALID_REQUEST','ACCESS_DENIED','CONNECTION_NOT_FOUND','WORKER_OFFLINE','POSITION_CHANGED','NOT_IN_PROFIT','CLOSE_PENDING','ACCOUNT_EXPIRED','TRADING_UNAVAILABLE','EXPOSURE_EXISTS','RISK_REJECTED'];
      const code=known.includes(error.message)?error.message:'SERVICE_UNAVAILABLE';
      return json({error:code},code==='INVALID_REQUEST'?400:code==='ACCESS_DENIED'?403:code==='CONNECTION_NOT_FOUND'?404:['SERVICE_UNAVAILABLE','WORKER_OFFLINE'].includes(code)?503:409);
    }
  };
}
