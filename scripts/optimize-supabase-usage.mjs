// Use the operator's authenticated CLI profile. No database or worker secrets.
import {spawn} from 'node:child_process';
import {readFile} from 'node:fs/promises';
import {join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
const root=resolve(fileURLToPath(new URL('..',import.meta.url)));
const localTools=process.env.GALAXY_TOOLS||join(process.env.LOCALAPPDATA||'','GALAXY-Tools');
const cli=process.env.SUPABASE_CLI||join(localTools,'supabase','supabase.exe');
const profile=process.env.GALAXY_SUPABASE_PROFILE||join(localTools,'supabase','galaxy-profile.yaml');
const project='xdsqtuubsptpzwadecha';
function run(args,input=''){
 return new Promise((accept,reject)=>{
  const child=spawn(cli,['--profile',profile,'--yes','--output-format','json',...args],{
   cwd:root,windowsHide:true,env:{...process.env,SUPABASE_HOME:join(localTools,'supabase','galaxy-home')},stdio:['pipe','pipe','pipe']});
  let stdout='';child.stdout.on('data',chunk=>{stdout+=chunk;});child.stderr.on('data',()=>{});
  child.once('error',()=>reject(Error('CLI_UNAVAILABLE')));
  child.once('exit',code=>code===0?accept(stdout):reject(Error('SUPABASE_OPERATION_FAILED')));
  child.stdin.on('error',()=>{});child.stdin.end(input);
 });
}
async function sql(query,{readOnly=false}={}){
 return JSON.parse(await run(['db','query',`--remote=${project}`,...(readOnly?['--read-only']:[])],query));
}
const diagnostics=`select pg_database_size(current_database()) database_bytes,
 pg_total_relation_size('cron.job_run_details') cron_history_bytes,
 current_setting('cron.log_statement') cron_statement_logging,
 (select pending_restart from pg_settings where name='cron.log_statement') cron_logging_pending_restart;`;
let phase='diagnostics';
try{
 console.log(JSON.stringify({before:(await sql(diagnostics,{readOnly:true})).rows}));
 if(process.argv.includes('--apply')){
  phase='operational migration';
  await sql(await readFile(join(root,'supabase/migrations/20261212010000_operational_usage_bounds.sql'),'utf8'));
  await sql(await readFile(join(root,'supabase/migrations/20261212020000_demand_driven_telegram_retry.sql'),'utf8'));
  phase='bounded history cleanup';
  let total=0;
  for(let batch=0;batch<200;batch++){
   const result=await sql('select public.cleanup_galaxy_cron_history() removed;');
   const removed=result.rows?.[0]?.removed;
   if(!Number.isInteger(removed))throw Error('INVALID_CLEANUP_RESULT');
   total+=removed;
   if(batch%10===0||removed===0)console.log(JSON.stringify({cleanupBatches:batch+1,removed:total}));
   if(removed<20000)break;
  }
  phase='routine history vacuum';
  // Ordinary VACUUM reuses space without a table rewrite or exclusive lock.
  await sql('vacuum (analyze,truncate false) cron.job_run_details;');
  phase='cron statement log configuration';
  // This parameter requires restart. Persist it without restarting production.
  await run(['--experimental','postgres-config','update',`--remote=${project}`,'--config','cron.log_statement=false','--no-restart']);
  console.log('Cron statement logging configured without a database restart. Verify pending_restart before claiming it is active.');
 }
 console.log(JSON.stringify({after:(await sql(diagnostics,{readOnly:true})).rows}));
}catch{
 console.error(`Usage optimization stopped during ${phase}. No secrets are printed. Completed batches remain committed; inspect the phase before retrying.`);
 process.exitCode=1;
}
