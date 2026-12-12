import { MEMBER_ERRORS,encryptPassword,readBoundedJson,validateMemberInput,validateWorkerInput,workerAuthorized } from './protocol.js';
import {validateWorkerBatch,runWorkerBatch} from './worker-batch.js';

const defaultOrigins=['https://devnnex.github.io','http://localhost:5173','http://127.0.0.1:5173'];
export function createLabsHandler({authenticate,userRpc,adminRpc,publicKey,workerToken,crypto:cryptoApi=globalThis.crypto,allowedOrigins=defaultOrigins}){
 const executeWorker=input=>{
  if(input.action==='worker-strategy-samples')return adminRpc('ingest_galaxy_strategy_samples',{p_id:input.id,p_version:input.version,p_lease_token:input.leaseToken,p_samples:input.samples});
  if(input.action==='worker-analytics')return adminRpc('ingest_galaxy_lab_analytics',{p_id:input.id,p_version:input.version,p_lease_token:input.leaseToken,p_heartbeat:input.heartbeat,p_analytics:input.analytics});
  return adminRpc('report_galaxy_lab',{p_id:input.id,p_version:input.version,p_lease_token:input.leaseToken,p_status:input.status,p_message_code:input.messageCode,p_heartbeat:input.heartbeat,p_credentials_removed:input.credentialsRemoved});
 };
 return async function handle(request){
  const origin=request.headers.get('origin')||'';
  const headers={'Content-Type':'application/json','Cache-Control':'no-store','Vary':'Origin',
   'Access-Control-Allow-Origin':allowedOrigins.includes(origin)?origin:allowedOrigins[0],
   'Access-Control-Allow-Headers':'authorization,x-client-info,apikey,content-type,x-galaxy-labs-worker',
   'Access-Control-Allow-Methods':'POST,OPTIONS'};
  const json=(body,status=200)=>new Response(JSON.stringify(body),{status,headers});
  const error=(code,status)=>json({error:code,code},status);
  if(origin&&!allowedOrigins.includes(origin))return error('ACCESS_DENIED',403);
  if(request.method==='OPTIONS')return new Response('ok',{headers});
  if(request.method!=='POST')return error('INVALID_REQUEST',405);
  let raw;
  try{raw=await readBoundedJson(request,131072);}catch(failure){return error(failure.message==='BODY_TOO_LARGE'?'INVALID_REQUEST': 'INVALID_REQUEST',failure.message==='BODY_TOO_LARGE'?413:400);}
  if(!['worker-batch','worker-analytics','worker-report','worker-strategy-samples','worker-strategy-model'].includes(raw?.action)&&new TextEncoder().encode(JSON.stringify(raw)).byteLength>8192)return error('INVALID_REQUEST',413);
  try{
   if(typeof raw?.action==='string'&&raw.action.startsWith('worker-')){
    if(!await workerAuthorized(request.headers.get('x-galaxy-labs-worker')||'',workerToken?.()||'',cryptoApi))return error('AUTH_REQUIRED',401);
    if(raw.action==='worker-batch')return json(await runWorkerBatch(validateWorkerBatch(raw),executeWorker));
    const input=validateWorkerInput(raw);
    if(input.action==='worker-poll')return json(await adminRpc('claim_galaxy_lab_jobs',{}));
    if(input.action==='worker-strategy-samples')return json(await adminRpc('ingest_galaxy_strategy_samples',{p_id:input.id,p_version:input.version,p_lease_token:input.leaseToken,p_samples:input.samples}));
    if(input.action==='worker-strategy-training')return json(await adminRpc('get_galaxy_strategy_training',{p_strategy:input.strategyId}));
    if(input.action==='worker-strategy-model')return json(await adminRpc('publish_galaxy_strategy_model',{p_strategy:input.strategyId,p_model:input.model}));
    if(input.action==='worker-analytics')return json(await adminRpc('ingest_galaxy_lab_analytics',{p_id:input.id,p_version:input.version,p_lease_token:input.leaseToken,p_heartbeat:input.heartbeat,p_analytics:input.analytics}));
    return json(await adminRpc('report_galaxy_lab',{p_id:input.id,p_version:input.version,p_lease_token:input.leaseToken,
     p_status:input.status,p_message_code:input.messageCode,p_heartbeat:input.heartbeat,p_credentials_removed:input.credentialsRemoved}));
   }
   const authorization=request.headers.get('authorization')||'';
   let profile;
   try{profile=await authenticate(authorization);}catch{return error('AUTH_REQUIRED',401);}
   if(!profile||profile.status!=='ACTIVE'||profile.isGuest===true||profile.is_guest===true)return error('ACCESS_DENIED',403);
   const input=validateMemberInput(raw);
   if(input.action==='set-strategies')return json(await userRpc(authorization,'set_galaxy_lab_strategies',{p_request_id:input.requestId,p_strategy:input.strategyId,p_targets:input.targets}),202);
   if(input.action==='status')return json(await userRpc(authorization,'get_galaxy_labs',{}));
   if(input.action==='set-lot-size')return json(await userRpc(authorization,'set_galaxy_lab_lot',{p_connection_id:input.connectionId,p_lot_size:input.lotSize}),202);
   // Admin authorization is checked against auth.users inside each user-JWT RPC.
   if(input.action==='admin-status')return json(await userRpc(authorization,'get_galaxy_labs_admin',{}));
   if(input.action==='admin-global-pause')return json(await userRpc(authorization,'admin_set_galaxy_labs_global_pause',{p_paused:input.paused,p_revision:input.revision}),202);
   if(input.action==='admin-analytics')return json(await userRpc(authorization,'get_galaxy_labs_analytics',{p_period_days:input.periodDays}));
   if(input.action==='my-analytics')return json(await userRpc(authorization,'get_my_galaxy_labs_analytics',{p_period_days:input.periodDays}));
   if(input.action==='admin-disconnect')return json(await userRpc(authorization,'admin_disconnect_galaxy_lab',{p_connection_id:input.connectionId}),202);
   if(input.action==='admin-set-expiry')return json(await userRpc(authorization,'admin_set_galaxy_lab_expiry',{p_connection_id:input.connectionId,p_duration_seconds:input.durationSeconds}),202);
   if(input.action==='update-credentials'){
    const current=await userRpc(authorization,'get_galaxy_labs',{});
    const connection=(current?.connections||[current?.connection]).find(value=>value?.id===input.connectionId);
    if(!connection||connection.id!==input.connectionId)throw new Error('CONNECTION_NOT_FOUND');
    if(!['demo','real'].includes(connection.accountType))throw new Error('INVALID_STATE');
    if(connection.accountType==='real'&&input.realConsent!==true)throw new Error('REAL_CONSENT_REQUIRED');
    const encrypted=await encryptPassword(input.password,publicKey?.()||'',cryptoApi);
    await adminRpc('replace_galaxy_lab_credentials',{p_user:profile.id,p_connection_id:input.connectionId,p_encrypted_password:encrypted});
    return json(await userRpc(authorization,'get_galaxy_labs',{}),202);
   }
   if(input.action==='connect'){
    const encrypted=await encryptPassword(input.password,publicKey?.()||'',cryptoApi);
    const reserved=await adminRpc('reserve_galaxy_lab',{p_user:profile.id,p_login:input.login,p_encrypted_password:encrypted,p_account_type:input.accountType,p_broker:input.broker,p_server:input.server,p_symbol:input.symbol,p_account_purpose:input.accountPurpose});
    // A reservation is not a verified connection. The worker alone can mark it active.
    return json({...await userRpc(authorization,'get_galaxy_labs',{}),selectedConnectionId:reserved.id},202);
   }
   return json(await userRpc(authorization,'request_galaxy_lab_action',{p_connection_id:input.connectionId,p_action:input.action}),202);
  }catch(failure){
   const code=MEMBER_ERRORS.has(failure?.message)?failure.message:'SERVICE_UNAVAILABLE';
   const status=['CAPACITY_FULL','ACCOUNT_ALREADY_CONNECTED','CONNECTION_EXISTS','INVALID_STATE','ACCOUNT_EXPIRED','CREDENTIALS_LOCKED','GLOBAL_PAUSED','STATE_CHANGED','ACCOUNT_LIMIT_REACHED','STRATEGY_UNSUPPORTED','OWNER_ACCOUNT_PROTECTED'].includes(code)?409:
    code==='RATE_LIMITED'?429:code==='ACCESS_DENIED'?403:code==='AUTH_REQUIRED'?401:code==='CONNECTION_NOT_FOUND'?404:
    code==='WORKER_OFFLINE'||code==='SERVICE_UNAVAILABLE'?503:400;
   return error(code,status);
  }
 };
}
