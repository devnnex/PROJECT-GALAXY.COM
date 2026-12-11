import {brokerConnection} from './brokers.js';
import {strategyIds,validateStrategySamples,validateStrategyModel,validateStrategyHeartbeat} from './strategies.js';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const workerStatuses=new Set(['provisioning','active','paused','error','reconnecting','disconnected']);
const messageCodes=new Set(['QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY','CREDENTIALS_LOCKED']);
export const MEMBER_ERRORS=new Set(['AUTH_REQUIRED','ACCESS_DENIED','INVALID_REQUEST','INVALID_LOGIN','INVALID_PASSWORD','CONSENT_REQUIRED','REAL_CONSENT_REQUIRED','ACCOUNT_EXPIRED','CAPACITY_FULL','ACCOUNT_ALREADY_CONNECTED','CONNECTION_EXISTS','WORKER_OFFLINE','CONNECTION_NOT_FOUND','INVALID_STATE','RATE_LIMITED','SERVICE_UNAVAILABLE','CREDENTIALS_LOCKED']);
const fail=(code)=>{throw new Error(code);};
for(const code of ['LOT_SIZE_INVALID','LOT_SIZE_UNSUPPORTED','UPDATING_BOT'])messageCodes.add(code);
for(const code of ['INVALID_LOT_SIZE','LOT_SIZE_UNSUPPORTED'])MEMBER_ERRORS.add(code);
for(const code of ['GLOBAL_PAUSED','STATE_CHANGED','ACCOUNT_LIMIT_REACHED','INVALID_SERVER'])MEMBER_ERRORS.add(code);
MEMBER_ERRORS.add('STRATEGY_UNSUPPORTED');
MEMBER_ERRORS.add('OWNER_ACCOUNT_PROTECTED');

export function validateMemberInput(input){
 if(!input||typeof input!=='object'||Array.isArray(input))fail('INVALID_REQUEST');
 const action=input.action;
 if(action==='set-strategies'){
  if(!uuid.test(input.requestId||'')||!strategyIds.includes(input.strategyId)||!Array.isArray(input.targets)||input.targets.length<1||input.targets.length>12)fail('INVALID_REQUEST');
  const seen=new Set();const targets=input.targets.map(target=>{
   if(!target||!uuid.test(target.connectionId||'')||!Number.isSafeInteger(target.revision)||target.revision<0||seen.has(target.connectionId.toLowerCase()))fail('INVALID_REQUEST');
   seen.add(target.connectionId.toLowerCase());return {connectionId:target.connectionId,revision:target.revision};
  });return {action,requestId:input.requestId,strategyId:input.strategyId,targets};
 }
 if(action==='admin-global-pause'){
  if(typeof input.paused!=='boolean'||!Number.isSafeInteger(input.revision)||input.revision<0)fail('INVALID_REQUEST');
  return {action,paused:input.paused,revision:input.revision};
 }
 if(action==='set-lot-size'){
  const lot=input.lotSize;
  if(!uuid.test(input.connectionId||''))fail('INVALID_REQUEST');
  if(lot!==null&&(typeof lot!=='number'||!Number.isFinite(lot)||lot<=0||lot>1000000||Math.abs(lot*1e8-Math.round(lot*1e8))>0.000001))fail('INVALID_LOT_SIZE');
  return {action,connectionId:input.connectionId,lotSize:lot};
 }
 if(action==='status'||action==='admin-status')return {action};
 if(action==='admin-analytics'||action==='my-analytics'){
  const periodDays=input.periodDays===undefined?30:input.periodDays;
  if(![0,7,30,90].includes(periodDays))fail('INVALID_REQUEST');
  return {action,periodDays};
 }
 if(['admin-disconnect','admin-set-expiry'].includes(action)&&uuid.test(input.connectionId||'')){
  if(action==='admin-disconnect')return {action,connectionId:input.connectionId};
  if(input.durationSeconds!==null&&(!Number.isSafeInteger(input.durationSeconds)||input.durationSeconds<1||input.durationSeconds>2592000))fail('INVALID_REQUEST');
  return {action,connectionId:input.connectionId,durationSeconds:input.durationSeconds};
 }
 if(action==='update-credentials'){
  if(!uuid.test(input.connectionId||''))fail('INVALID_REQUEST');
  if(['login','accountType','server','symbol','timeframe'].some(key=>input[key]!==undefined))fail('INVALID_REQUEST');
  if(typeof input.password!=='string'||!input.password||new TextEncoder().encode(input.password).byteLength>256||/[\u0000-\u001f\u007f]/.test(input.password))fail('INVALID_PASSWORD');
  if(input.consent!==true)fail('CONSENT_REQUIRED');
  return {action,connectionId:input.connectionId,password:input.password,realConsent:input.realConsent===true};
 }
 if(action==='connect'){
  const login=typeof input.login==='string'?input.login.trim():'';
  if(!/^[1-9][0-9]{0,17}$/.test(login))fail('INVALID_LOGIN');
  const accountType=input.accountType===undefined?'demo':input.accountType;
  if(!['demo','real'].includes(accountType))fail('INVALID_REQUEST');
  const broker=brokerConnection(input);
  if(typeof input.password!=='string'||!input.password||new TextEncoder().encode(input.password).byteLength>256||/[\u0000-\u001f\u007f]/.test(input.password))fail('INVALID_PASSWORD');
  if(input.consent!==true)fail('CONSENT_REQUIRED');
  if(accountType==='real'&&input.realConsent!==true)fail('REAL_CONSENT_REQUIRED');
  return {action,login,password:input.password,...broker};
 }
 if(['pause','resume','disconnect'].includes(action)&&uuid.test(input.connectionId||''))return {action,connectionId:input.connectionId};
 fail('INVALID_REQUEST');
}

export function validateWorkerInput(input){
 if(!input||typeof input!=='object'||Array.isArray(input))fail('INVALID_REQUEST');
 if(input.action==='worker-poll')return {action:input.action};
 if(input.action==='worker-strategy-training'||input.action==='worker-strategy-model'){
  if(!strategyIds.slice(1).includes(input.strategyId))fail('INVALID_REQUEST');
  return {action:input.action,strategyId:input.strategyId,...(input.action==='worker-strategy-model'?{model:validateStrategyModel(input.model)}:{})};
 }
 if(input.action==='worker-strategy-samples'){
  if(!uuid.test(input.id||'')||!uuid.test(input.leaseToken||'')||!Number.isSafeInteger(input.version)||input.version<1)fail('INVALID_REQUEST');
  return {action:input.action,id:input.id,version:input.version,leaseToken:input.leaseToken,samples:validateStrategySamples(input.samples)};
 }
 if(input.action==='worker-analytics'){
  const proof=validateWorkerInput({...input,action:'worker-report',status:'active',messageCode:'ACTIVE'});
  return {action:input.action,id:proof.id,version:proof.version,leaseToken:proof.leaseToken,heartbeat:proof.heartbeat,analytics:validateAnalyticsInput(input.analytics)};
 }
 if(input.action!=='worker-report'||!uuid.test(input.id||'')||!uuid.test(input.leaseToken||'')||
  !Number.isSafeInteger(input.version)||input.version<1||!workerStatuses.has(input.status)||!messageCodes.has(input.messageCode))fail('INVALID_REQUEST');
 let heartbeat=null;
 if(input.heartbeat!==undefined&&input.heartbeat!==null){
  const source=input.heartbeat;
  if(!source||typeof source!=='object'||Array.isArray(source))fail('INVALID_REQUEST');
  heartbeat={};
  Object.assign(heartbeat,validateStrategyHeartbeat(source));
  for(const key of ['login','server','symbol']){
   if(typeof source[key]!=='string'||source[key].length>100)fail('INVALID_REQUEST');
   heartbeat[key]=source[key];
  }
  for(const key of ['mode','period','commandVersion','positions','orders']){
   if(!Number.isSafeInteger(source[key])||source[key]<0||source[key]>Number.MAX_SAFE_INTEGER||
    (['positions','orders'].includes(key)&&source[key]>10000))fail('INVALID_REQUEST');
   heartbeat[key]=source[key];
  }
  for(const key of ['initialized','connected','terminalTradeAllowed','mqlTradeAllowed','accountTradeAllowed','accountExpertAllowed','entryEnabled']){
   if(typeof source[key]!=='boolean')fail('INVALID_REQUEST');
   heartbeat[key]=source[key];
  }
  if(source.lotControlVersion!==undefined){
   if(source.lotControlVersion!==1||typeof source.lotSizeValid!=='boolean')fail('INVALID_REQUEST');
   if(source.lotSize!==null&&(typeof source.lotSize!=='number'||!Number.isFinite(source.lotSize)||source.lotSize<=0||source.lotSize>1000000))fail('INVALID_REQUEST');
   for(const key of ['volumeMin','volumeMax','volumeStep'])if(typeof source[key]!=='number'||!Number.isFinite(source[key])||source[key]<0||source[key]>1000000)fail('INVALID_REQUEST');
   Object.assign(heartbeat,{lotControlVersion:1,lotSize:source.lotSize,lotSizeValid:source.lotSizeValid,volumeMin:source.volumeMin,volumeMax:source.volumeMax,volumeStep:source.volumeStep});
  }
  if(source.riskPolicyVersion!==undefined){
   if(![1,2].includes(source.riskPolicyVersion)||typeof source.realUsdRiskPolicy!=='boolean'||typeof source.realCapitalReady!=='boolean'
    ||typeof source.accountCurrency!=='string'||!(/^[A-Z][A-Z0-9]{2,7}$/.test(source.accountCurrency)||source.accountCurrency===''&&source.initialized===false)
    ||source.realUsdRiskPolicy!==(source.mode===2&&source.accountCurrency==='USD'))fail('INVALID_REQUEST');
   Object.assign(heartbeat,{riskPolicyVersion:source.riskPolicyVersion,realUsdRiskPolicy:source.realUsdRiskPolicy,accountCurrency:source.accountCurrency,realCapitalReady:source.realCapitalReady});
   if(source.riskPolicyVersion===2){
    for(const key of ['realMinimumCapital','realReferenceLot'])
     if(source[key]!==null&&(typeof source[key]!=='number'||!Number.isFinite(source[key])||source[key]<=0))fail('INVALID_REQUEST');
    if(source.realReferenceMoveUSD!==null&&(typeof source.realReferenceMoveUSD!=='number'||!Number.isFinite(source.realReferenceMoveUSD)||source.realReferenceMoveUSD<=0))fail('INVALID_REQUEST');
    Object.assign(heartbeat,{realMinimumCapital:source.realMinimumCapital,realReferenceLot:source.realReferenceLot,realReferenceMoveUSD:source.realReferenceMoveUSD});
   }
  }
 }
 if(['active','paused','disconnected'].includes(input.status)&&!heartbeat)fail('INVALID_REQUEST');
 return {action:input.action,id:input.id,version:input.version,leaseToken:input.leaseToken,status:input.status,
  messageCode:input.messageCode,heartbeat,credentialsRemoved:input.credentialsRemoved===true};
}

const statisticsFields=['netProfit','grossProfit','grossLoss','commission','swap','fees','closedTrades','winningTrades','losingTrades','breakevenTrades'];
function statistics(source){
 if(!source||typeof source!=='object'||Array.isArray(source))fail('INVALID_REQUEST');
 const result={};
 for(const key of statisticsFields){
  const value=source[key];
  if(typeof value!=='number'||!Number.isFinite(value)||Math.abs(value)>1e12)fail('INVALID_REQUEST');
  if(key.endsWith('Trades')&&(!Number.isSafeInteger(value)||value<0||value>10000000))fail('INVALID_REQUEST');
  result[key]=value;
 }
 if(result.grossProfit<0||result.grossLoss<0||result.closedTrades!==result.winningTrades+result.losingTrades+result.breakevenTrades||
  Math.abs(result.netProfit-(result.grossProfit-result.grossLoss+result.commission+result.swap+result.fees))>0.0001)fail('INVALID_REQUEST');
 return result;
}

export function validateAnalyticsInput(source){
 if(!source||typeof source!=='object'||Array.isArray(source)||![1,2].includes(source.schemaVersion)||source.dayBasis!=='broker'||
  typeof source.currency!=='string'||!/^[A-Z][A-Z0-9]{2,7}$/.test(source.currency)||!Array.isArray(source.daily)||source.daily.length>92)fail('INVALID_REQUEST');
 const result={schemaVersion:source.schemaVersion,dayBasis:'broker',currency:source.currency,...statistics(source)};
 for(const key of ['asOf','since','currencyDigits','serverUtcOffsetSeconds','excludedMixedPositions']){
  if(!Number.isSafeInteger(source[key]))fail('INVALID_REQUEST');result[key]=source[key];
 }
 if(result.asOf<0||result.since<0||result.since>result.asOf||result.currencyDigits<0||result.currencyDigits>8||Math.abs(result.serverUtcOffsetSeconds)>50400||
  result.excludedMixedPositions<0||result.excludedMixedPositions>10000000)fail('INVALID_REQUEST');
 for(const key of ['balance','equity','floatingBot']){
  if(typeof source[key]!=='number'||!Number.isFinite(source[key])||Math.abs(source[key])>1e12)fail('INVALID_REQUEST');result[key]=source[key];
 }
 const dates=new Set();
 result.daily=source.daily.map(day=>{
  if(typeof day?.date!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(day.date)||dates.has(day.date)||!Number.isFinite(Date.parse(day.date+'T00:00:00Z'))||
   new Date(day.date+'T00:00:00Z').toISOString().slice(0,10)!==day.date)fail('INVALID_REQUEST');
  dates.add(day.date);return {date:day.date,...statistics(day)};
 });
 if(new TextEncoder().encode(JSON.stringify(result)).byteLength>65536)fail('INVALID_REQUEST');
 return result;
}

function base64Bytes(value){
 if(typeof value!=='string'||value.length>5000||!/^[A-Za-z0-9+/]+={0,2}$/.test(value))fail('SERVICE_UNAVAILABLE');
 return Uint8Array.from(atob(value),character=>character.charCodeAt(0));
}

export async function encryptPassword(password,publicKey,cryptoApi=globalThis.crypto){
 const key=await cryptoApi.subtle.importKey('spki',base64Bytes(publicKey),{name:'RSA-OAEP',hash:'SHA-256'},false,['encrypt']);
 const encrypted=await cryptoApi.subtle.encrypt({name:'RSA-OAEP'},key,new TextEncoder().encode(password));
 return btoa(String.fromCharCode(...new Uint8Array(encrypted)));
}

export async function workerAuthorized(provided,expected,cryptoApi=globalThis.crypto){
 if(typeof provided!=='string'||typeof expected!=='string'||provided.length>512||expected.length<32)return false;
 const [a,b]=await Promise.all([provided,expected].map(token=>cryptoApi.subtle.digest('SHA-256',new TextEncoder().encode(token))));
 const left=new Uint8Array(a),right=new Uint8Array(b);let difference=0;
 for(let i=0;i<left.length;i++)difference|=left[i]^right[i];
 return difference===0;
}

export async function readBoundedJson(request,maxBytes=8192){
 if(Number(request.headers.get('content-length'))>maxBytes)fail('BODY_TOO_LARGE');
 const reader=request.body?.getReader();if(!reader)fail('INVALID_REQUEST');
 const chunks=[];let length=0;
 try{
  while(true){const part=await reader.read();if(part.done)break;length+=part.value.length;
   if(length>maxBytes){await reader.cancel();fail('BODY_TOO_LARGE');}chunks.push(part.value);}
 }finally{reader.releaseLock();}
 const bytes=new Uint8Array(length);let offset=0;for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.length;}
 try{return JSON.parse(new TextDecoder().decode(bytes));}catch{fail('INVALID_REQUEST');}
}
