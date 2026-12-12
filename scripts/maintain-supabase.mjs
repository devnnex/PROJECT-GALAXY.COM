// Explicit operational maintenance. Never rewrite application tables or restart MT5.
import {spawn,execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {mkdir,writeFile,readFile} from 'node:fs/promises';
import {join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {randomUUID} from 'node:crypto';
import vm from 'node:vm';
import {createClient} from '@supabase/supabase-js';
import {assertQuietWindow,assertSnapshotStable} from './lib/maintenance-guards.mjs';

const root=resolve(fileURLToPath(new URL('..',import.meta.url)));
const localTools=process.env.GALAXY_TOOLS||join(process.env.LOCALAPPDATA||'','GALAXY-Tools');
const cli=process.env.SUPABASE_CLI||join(localTools,'supabase','supabase.exe');
const profile=process.env.GALAXY_SUPABASE_PROFILE||join(localTools,'supabase','galaxy-profile.yaml');
const project='xdsqtuubsptpzwadecha';
const apply=process.argv.includes('--apply');
const restart=process.argv.includes('--restart');
const verify=process.argv.includes('--verify');
const skipCompact=process.argv.includes('--skip-compaction');
const wait=ms=>new Promise(accept=>setTimeout(accept,ms));
const literal=value=>`'${String(value).replaceAll("'","''")}'`;
const report={project,startedAt:new Date().toISOString(),compact:null,restart:null};
let phase='preflight';
const runtime={window:{}};
vm.runInNewContext(await readFile(join(root,'src/runtime-config.js'),'utf8'),runtime);
const publicConfig=runtime.GALAXY_RUNTIME_CONFIG||runtime.window.GALAXY_RUNTIME_CONFIG;

function run(args,input='',timeout=45000){
 return new Promise((accept,reject)=>{
  const child=spawn(cli,['--profile',profile,'--yes','--output-format','json',...args],{
   cwd:root,windowsHide:true,env:{...process.env,SUPABASE_HOME:join(localTools,'supabase','galaxy-home')},stdio:['pipe','pipe','pipe']});
  let stdout='';const timer=setTimeout(()=>{child.kill();reject(Error('CLI_TIMEOUT'));},timeout);
  child.stdout.on('data',chunk=>{stdout+=chunk;});child.stderr.on('data',()=>{});
  child.once('error',()=>{clearTimeout(timer);reject(Error('CLI_UNAVAILABLE'));});
  child.once('exit',code=>{clearTimeout(timer);code===0?accept(stdout):reject(Error('CLI_OPERATION_FAILED'));});
  child.stdin.on('error',()=>{});child.stdin.end(input);
 });
}
async function sql(query,{readOnly=true,timeout=45000}={}){
 const result=JSON.parse(await run(['db','query',`--remote=${project}`,...(readOnly?['--read-only']:[])],query,timeout));
 if(!Array.isArray(result.rows))throw Error('INVALID_QUERY_RESULT');
 return result.rows;
}
const snapshotSql=`select jsonb_build_object(
 'at',clock_timestamp(),'postmasterStartedAt',pg_postmaster_start_time(),
 'databaseBytes',pg_database_size(current_database()),'cronBytes',pg_total_relation_size('cron.job_run_details'),
 'cronRows',(select count(*) from cron.job_run_details),
 'cronLogging',current_setting('cron.log_statement'),'cronRunLogging',current_setting('cron.log_run'),
 'loggingPendingRestart',(select pending_restart from pg_settings where name='cron.log_statement'),
 'activeSessions',(select count(*) from public.user_session_state where active_session_id is not null and last_seen_at>now()-interval '90 seconds'),
 'pendingCommands',(select count(*) from public.galaxy_trade_close_requests where expires_at>clock_timestamp() and result is null),
 'soonEvents',(select count(*) from public.macro_news_events where scheduled_at between now()-interval '30 minutes' and now()+interval '30 minutes'),
 'longTransactions',(select count(*) from pg_stat_activity where pid<>pg_backend_pid() and xact_start<now()-interval '30 seconds' and backend_type='client backend'),
 'stableData',jsonb_build_object(
  'profiles',(select jsonb_build_object('rows',count(*),'hash',md5(coalesce(string_agg(to_jsonb(p)::text,'' order by id),''))) from public.profiles p),
  'wallets',(select jsonb_build_object('rows',count(*),'hash',md5(coalesce(string_agg(to_jsonb(w)::text,'' order by user_id),''))) from public.wallets w),
  'meetings',(select jsonb_build_object('rows',count(*),'hash',md5(coalesce(string_agg(to_jsonb(m)::text,'' order by id),''))) from public.meetings m),
  'calendar',(select jsonb_build_object('rows',count(*),'hash',md5(coalesce(string_agg(to_jsonb(c)::text,'' order by id),''))) from public.calendar_events c)),
 'accounts',(select jsonb_agg(jsonb_build_object('slot',slot,'status',status,'messageCode',message_code,
   'positions',heartbeat->'positions','orders',heartbeat->'orders','heartbeatAge',extract(epoch from(clock_timestamp()-last_heartbeat_at))) order by slot) from public.galaxy_labs_connections),
 'jobs',(select jsonb_agg(jsonb_build_object('name',jobname,'schedule',schedule,'active',active) order by jobname) from cron.job)
 ) snapshot;`;
const snapshot=async()=>(await sql(snapshotSql))[0].snapshot;
async function verifyHttp(){
 const auth=await fetch(publicConfig.SUPABASE_URL+'/auth/v1/health',{
  headers:{apikey:publicConfig.SUPABASE_ANON_KEY},signal:AbortSignal.timeout(10000)});
 const rpc=await fetch(publicConfig.SUPABASE_URL+'/rest/v1/rpc/get_galaxy_trade_controls',{
  method:'POST',headers:{apikey:publicConfig.SUPABASE_ANON_KEY,Authorization:'Bearer '+publicConfig.SUPABASE_ANON_KEY,'Content-Type':'application/json'},
  body:JSON.stringify({p_scopes:['owner-demo']}),signal:AbortSignal.timeout(10000)});
 const checks={authStatus:auth.status,anonymousPrivateRpcStatus:rpc.status};
 if(auth.status!==200||rpc.status!==401)throw Error('HTTP_HEALTH_OR_ACCESS_CHECK_FAILED');
 return checks;
}
async function verifyRealtime(){
 const client=createClient(publicConfig.SUPABASE_URL,publicConfig.SUPABASE_ANON_KEY,{auth:{persistSession:false,autoRefreshToken:false}});
 try{
  await new Promise((accept,reject)=>{
   const timer=setTimeout(()=>reject(Error('REALTIME_HEALTH_TIMEOUT')),15000);
   client.channel('maintenance-health-'+randomUUID()).subscribe(status=>{
    if(status==='SUBSCRIBED'){clearTimeout(timer);accept();}
    else if(['CHANNEL_ERROR','TIMED_OUT'].includes(status)){clearTimeout(timer);reject(Error('REALTIME_HEALTH_FAILED'));}
   });
  });
  return {subscribed:true};
 }finally{await client.removeAllChannels();client.realtime.disconnect();}
}
async function requestRestart(){
 // Use the explicit documented API. Re-submitting an already persisted CLI
 // config override does not reliably request a restart in CLI 3.0.0.
 if(process.env.SUPABASE_ACCESS_TOKEN){
  const endpoint=`https://api.supabase.com/v1/projects/${project}`;
  const headers={Authorization:'Bearer '+process.env.SUPABASE_ACCESS_TOKEN,'Content-Type':'application/json'};
  const current=await fetch(endpoint,{headers,signal:AbortSignal.timeout(20000)});
  if(!current.ok)throw Error('MANAGEMENT_PREFLIGHT_FAILED');
  const state=await current.json();
  if(state.id!==project||state.status!=='ACTIVE_HEALTHY')throw Error('PROJECT_NOT_READY_FOR_RESTART');
  const response=await fetch(endpoint+'/restart',{method:'POST',headers,body:'{}',signal:AbortSignal.timeout(40000)});
  if(response.status!==200)throw Error('RESTART_REQUEST_NOT_ACKNOWLEDGED');
  return {method:'management-api',acknowledged:true};
 }
 if(process.platform!=='win32')throw Error('SUPABASE_ACCESS_TOKEN_REQUIRED');
 const {stdout}=await promisify(execFile)('powershell.exe',['-NoProfile','-ExecutionPolicy','Bypass','-File',
  join(root,'scripts/lib/restart-supabase-windows.ps1'),'-ProfileName',process.env.GALAXY_SUPABASE_KEYRING_PROFILE||'galaxy','-Restart'],
  {windowsHide:true,timeout:65000});
 const states=stdout.trim().split(/\r?\n/).filter(Boolean).map(line=>JSON.parse(line));
 if(!states.some(state=>state.project===project&&state.restartRequested===true&&state.httpStatus===200))throw Error('RESTART_REQUEST_NOT_ACKNOWLEDGED');
 return {method:'management-api-windows-cli-keyring',acknowledged:true};
}
async function verifyExternalRecovery(){
 const deadline=Date.now()+90000;
 while(true){
  try{return {http:await verifyHttp(),realtime:await verifyRealtime()};}
  catch{if(Date.now()>=deadline)throw Error('EXTERNAL_RECOVERY_NOT_CONFIRMED');await wait(5000);}
 }
}

async function compactCron(){
 const marker=`galaxy_cron_maintenance_${randomUUID().replaceAll('-','')}`;
 // SKIP_LOCKED avoids joining a lock queue in front of operational jobs.
 const query=`/* ${marker} */ vacuum (full,analyze,skip_locked) cron.job_run_details;`;
 const matching=`datname=current_database() and usename=current_user and pid<>pg_backend_pid()
  and backend_type='client backend' and state='active' and position(${literal(marker)} in query)>0
  and query not ilike '%pg_stat_activity%' and query ilike '%vacuum (full,analyze,skip_locked) cron.job_run_details%'`;
 let done=false,failed=false,cancelled=false;
 const started=Date.now();
 // The watchdog runs separately: an HTTP timeout alone does not cancel SQL.
 const work=sql(query,{readOnly:false,timeout:45000}).catch(()=>{failed=true;}).finally(()=>{done=true;});
 while(!done){
  await wait(500);if(done)break;
  const rows=await sql(`select pid,extract(epoch from(clock_timestamp()-query_start)) age from pg_stat_activity where ${matching};`);
  const active=rows[0];
  if(active&&Number(active.age)>=8){
   const result=await sql(`select pg_cancel_backend(pid) cancelled from pg_stat_activity where ${matching} and pid=${Number(active.pid)};`,{readOnly:false});
   cancelled=result.some(row=>row.cancelled===true);break;
  }
  if(Date.now()-started>40000)throw Error('COMPACTION_WATCHDOG_EXPIRED');
 }
 await work;
 report.compact={elapsedMs:Date.now()-started,cancelled,sqlCompleted:!failed};
 if(failed||cancelled)throw Error('COMPACTION_ABORTED');
}

try{
 if(verify){
  const previous=JSON.parse(await readFile(join(root,'artifacts/supabase-maintenance-latest.json'),'utf8'));
  Object.assign(report,previous);report.verificationStartedAt=new Date().toISOString();
  phase='read-only recovery verification';
  const value=await snapshot();assertSnapshotStable(report.before,value);
  if(value.loggingPendingRestart||value.cronLogging!=='off')throw Error('LOG_CONFIGURATION_NOT_APPLIED');
  if(value.accounts.some(account=>account.heartbeatAge==null||account.heartbeatAge>=15))throw Error('WORKER_RECOVERY_NOT_CONFIRMED');
  const external=await verifyExternalRecovery();report.httpAfter=external.http;report.realtimeAfter=external.realtime;
  report.afterRestart=value;
  report.restart={...report.restart,confirmedAt:new Date().toISOString()};
  delete report.failedPhase;delete report.error;
 }else{
  report.before=await snapshot();report.httpBefore=await verifyHttp();console.log(JSON.stringify({preflight:report.before,http:report.httpBefore}));
 }
 if(apply&&!verify){
  assertQuietWindow(report.before);
  if(!skipCompact){
   phase='cron compaction';await compactCron();
   phase='verify compaction';report.afterCompact=await snapshot();assertSnapshotStable(report.before,report.afterCompact);
   if(report.afterCompact.cronBytes>=report.before.cronBytes)throw Error('COMPACTION_SKIPPED_OR_NOT_NEEDED');
   console.log(JSON.stringify({compaction:report.compact,databaseBytes:report.afterCompact.databaseBytes,cronBytes:report.afterCompact.cronBytes}));
  }else{report.afterCompact=report.before;}
  if(restart&&report.afterCompact.loggingPendingRestart){
   phase='restart preflight';const current=await snapshot();assertQuietWindow(current);
   phase='database restart';report.restart={requestedAt:new Date().toISOString(),commandAcknowledged:false};
   try{report.restart.request=await requestRestart();report.restart.commandAcknowledged=true;}
   catch{report.restart.commandAcknowledged=false;}
   // Do not blindly resend a restart after a lost management response.
   phase='database recovery';const deadline=Date.now()+180000;
   while(Date.now()<deadline){
    try{
     const value=await snapshot();
     if(value.postmasterStartedAt!==current.postmasterStartedAt&&value.cronLogging==='off'&&!value.loggingPendingRestart){
      report.afterRestart=value;break;
     }
    }catch{/* Normal during restart; native broker protection remains local. */}
    console.log('Waiting for the database to recover and confirm the requested setting.');await wait(5000);
   }
   if(!report.afterRestart)throw Error('RESTART_NOT_CONFIRMED');
   phase='worker recovery';
   for(let attempt=0;attempt<12;attempt++){
    const value=await snapshot();
    if(value.accounts.length===current.accounts.length&&value.accounts.every(account=>account.heartbeatAge!=null&&account.heartbeatAge<15)){
     report.afterRestart=value;break;
    }
    await wait(5000);
   }
   assertSnapshotStable(current,report.afterRestart);
   if(report.afterRestart.accounts.some(account=>account.heartbeatAge==null||account.heartbeatAge>=15))throw Error('WORKER_RECOVERY_NOT_CONFIRMED');
   report.restart.confirmedAt=new Date().toISOString();
  }
  phase='external recovery checks';const external=await verifyExternalRecovery();report.httpAfter=external.http;report.realtimeAfter=external.realtime;
 }
 report.ok=true;
 console.log(JSON.stringify({completed:true,final:report.afterRestart||report.afterCompact||report.before}));
}catch(error){
 report.ok=false;report.failedPhase=phase;report.error=error.message;
 console.error(`Maintenance stopped during ${phase}: ${error.message}. No restart is automatically replayed.`);process.exitCode=1;
}finally{
 report.finishedAt=new Date().toISOString();
 const directory=join(root,'artifacts');await mkdir(directory,{recursive:true});
 const contents=JSON.stringify(report,null,2)+'\n';
 const stamp=report.finishedAt.replace(/[:.]/g,'-');
 await writeFile(join(directory,`supabase-maintenance-${stamp}.json`),contents);
 // A diagnostic invocation must not replace the last maintenance receipt.
 if(apply||verify)await writeFile(join(directory,'supabase-maintenance-latest.json'),contents);
}
