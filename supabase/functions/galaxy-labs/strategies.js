// Private worker protocol: numeric artifacts only; never accept executable model code.
const fail=()=>{throw new Error('INVALID_REQUEST');};
export const strategyIds=['ranges','liquidity_sweep','adaptive_runner'];
const object=value=>value!==null&&typeof value==='object'&&!Array.isArray(value);
const integer=(value,min=0,max=Number.MAX_SAFE_INTEGER)=>Number.isSafeInteger(value)&&value>=min&&value<=max;
const finite=(value,min=-1e6,max=1e6)=>typeof value==='number'&&Number.isFinite(value)&&value>=min&&value<=max;
const text=(value,max,empty=false)=>typeof value==='string'&&(empty||value.length>0)&&value.length<=max&&!/[\u0000-\u001f\u007f]/.test(value);
const vector=(value,min=-1e6,max=1e6)=>Array.isArray(value)&&value.length===8&&value.every(n=>finite(n,min,max));
export function validateStrategySamples(samples){
 if(!Array.isArray(samples)||samples.length>128)fail();
 return samples.map(sample=>{
  if(!object(sample)||!text(sample.id,160)||!text(sample.groupId,200)||!integer(sample.at)||!strategyIds.slice(1).includes(sample.strategyId)||sample.policyVersion!==1||!vector(sample.features)||
   ![0,1,null].includes(sample.label)||!(sample.resolvedAt===null||integer(sample.resolvedAt,sample.at))||
   (sample.label!==null&&sample.resolvedAt===null)||
   !(sample.netReturnR===null||finite(sample.netReturnR))||!text(sample.reason,256,true))fail();
  return Object.fromEntries(['id','groupId','at','resolvedAt','strategyId','policyVersion','features','label','netReturnR','reason'].map(key=>[key,sample[key]]));
 });
}
export function validateStrategyModel(model){
 if(!object(model)||!integer(model.version,1)||model.policyVersion!==1||model.featureVersion!==1||!vector(model.weights,-20,20)||!vector(model.mean)||!vector(model.scale,1e-6)||!finite(model.bias,-20,20)||
  !integer(model.trainSamples,200,10000000)||!integer(model.validationSamples,100,10000000)||!integer(model.trainingThrough)||!integer(model.validationThrough,model.trainingThrough+1)||
  !integer(model.trainedAt,model.validationThrough)||typeof model.sha256!=='string'||!/^[a-f0-9]{64}$/.test(model.sha256)||!object(model.metrics))fail();
 const metrics={};
 for(const key of ['logLoss','baselineLogLoss','activeLogLoss','meanNetR','baselineMeanNetR','maxDrawdownR','baselineMaxDrawdownR','validationCostSamples','selectedCostSamples']){
  const value=model.metrics[key];
  if(key==='activeLogLoss'&&value===null){metrics[key]=null;continue;}
  if(key.endsWith('CostSamples')?!integer(value,key==='validationCostSamples'?100:30,model.validationSamples):!finite(value,['logLoss','baselineLogLoss','activeLogLoss','maxDrawdownR','baselineMaxDrawdownR'].includes(key)?0:-1e6))fail();
  metrics[key]=value;
 }
 if(metrics.logLoss>=metrics.baselineLogLoss||(metrics.activeLogLoss!==null&&metrics.logLoss>=metrics.activeLogLoss)||metrics.meanNetR<metrics.baselineMeanNetR||metrics.maxDrawdownR>metrics.baselineMaxDrawdownR)fail();
 return {...Object.fromEntries(['version','policyVersion','featureVersion','weights','mean','scale','bias','trainSamples','validationSamples','trainingThrough','validationThrough','trainedAt','sha256'].map(key=>[key,model[key]])),metrics};
}
export function validateStrategyHeartbeat(source){
 const fields=['strategyControlVersion','activeStrategyId','activeStrategyRevision','strategyStatus','strategySignal','strategyLearning'];
 if(!fields.some(key=>source[key]!==undefined))return {};
 if(source.strategyControlVersion!==1||!strategyIds.includes(source.activeStrategyId)||!integer(source.activeStrategyRevision)||!['active','pending','waiting_exposure','stale','model_invalid'].includes(source.strategyStatus))fail();
 const learning=source.strategyLearning;
 if(!object(learning)||!['collecting','validated','paused'].includes(learning.state)||!(learning.version===null||integer(learning.version,1))||!integer(learning.samples,0,10000000)||!integer(learning.validationSamples,0,10000000)||(learning.state==='validated'&&(learning.version===null||learning.samples<200||learning.validationSamples<100)))fail();
 let signal=null;
 if(source.strategySignal!==null){
  const s=source.strategySignal;
  if(!object(s)||!text(s.id,160)||!integer(s.at)||!['BUY','SELL'].includes(s.side)||!text(s.setup,80)||!['candidate','executed','blocked'].includes(s.state)||!finite(s.quality,0,100)||!object(s.components)||Object.keys(s.components).length>16||!text(s.reason,256,true)||!(s.modelVersion===null||integer(s.modelVersion,1)))fail();
  const components={};
  for(const [key,value] of Object.entries(s.components)){if(!/^[A-Za-z][A-Za-z0-9_]{0,39}$/.test(key)||!finite(value,0,100))fail();components[key]=value;}
  signal=Object.fromEntries(['id','at','side','setup','state','quality','reason','modelVersion'].map(key=>[key,s[key]]));signal.components=components;
  for(const key of ['entry','sl','tp','slDistance','tpDistance','estimatedLoss']){if(!(s[key]===null||finite(s[key],0,1e12)))fail();signal[key]=s[key];}
  if(!(s.currency===null||typeof s.currency==='string'&&/^[A-Z][A-Z0-9]{2,7}$/.test(s.currency)))fail();signal.currency=s.currency;
 }
 return {strategyControlVersion:1,activeStrategyId:source.activeStrategyId,activeStrategyRevision:source.activeStrategyRevision,strategyStatus:source.strategyStatus,strategySignal:signal,
  strategyLearning:{state:learning.state,version:learning.version,samples:learning.samples,validationSamples:learning.validationSamples}};
}
