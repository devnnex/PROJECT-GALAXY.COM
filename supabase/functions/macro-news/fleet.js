const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[1-8][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i;
export function fleetInput(body){
 if(!uuid.test(body.batchId||'')||!['BUY','SELL','MODIFY','BE_ONE','CLOSE','CONFIGURE_LOTS'].includes(body.command)
  ||!Array.isArray(body.targets)||!body.targets.length||body.targets.length>12)throw Error('INVALID_REQUEST');
 const targets=body.targets.map(value=>{
  if(!uuid.test(value?.connectionId||'')||(!/^[a-f0-9]{64}$/.test(value?.identityKey||'')&&(!['CLOSE','MODIFY','BE_ONE'].includes(body.command)||value?.identityKey!=null)))throw Error('INVALID_REQUEST');
  const result={connectionId:value.connectionId,identityKey:value.identityKey??null};
  if(['BUY','SELL','CONFIGURE_LOTS'].includes(body.command)){
   if(typeof value.lotSize!=='number'||!Number.isFinite(value.lotSize)||value.lotSize<=0||value.lotSize>1000000)throw Error('INVALID_LOT_SIZE');result.lotSize=value.lotSize;
  }
  return result;
 });
 if(new Set(targets.map(value=>value.connectionId)).size!==targets.length)throw Error('INVALID_REQUEST');
 const input=body.settings??{},settings={sideFilter:input.sideFilter??'ALL'};
 if(!input||typeof input!=='object'||Array.isArray(input)||!['ALL','BUY','SELL'].includes(settings.sideFilter))throw Error('INVALID_REQUEST');
 for(const key of ['slDistance','tpDistance','trailingDistance']){
  if(input[key]==null)continue;
  if(typeof input[key]!=='number'||!Number.isFinite(input[key])||input[key]<0||input[key]>10000||(key==='slDistance'&&input[key]===0))throw Error('INVALID_REQUEST');settings[key]=input[key];
 }
 return {p_id:body.batchId,p_action:body.command,p_targets:targets,p_settings:settings};
}
export function fleetResultId(body){if(!uuid.test(body.batchId||''))throw Error('INVALID_REQUEST');return body.batchId;}
