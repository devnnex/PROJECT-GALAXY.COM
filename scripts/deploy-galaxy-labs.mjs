// Deploy only Galaxy Labs using an already authenticated Supabase CLI profile.
// Runtime private key stays on the VPS. Secret values remain in process memory.
import { spawn } from 'node:child_process';
import { readFile, mkdir, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const root=resolve(fileURLToPath(new URL('..',import.meta.url)));
const tools=process.env.GALAXY_TOOLS || join(process.env.LOCALAPPDATA || '', 'GALAXY-Tools');
const cli=process.env.SUPABASE_CLI || join(tools,'supabase','supabase.exe');
const profile=process.env.GALAXY_SUPABASE_PROFILE || join(tools,'supabase','galaxy-profile.yaml');
const project='xdsqtuubsptpzwadecha';
const work=join(tools,'supabase','galaxy-labs-activation');
let phase='preflight';

function run(program,args,{input='',env={},cwd=root}={}) {
  return new Promise((accept,reject)=>{
    const child=spawn(program,args,{cwd,env:{...process.env,...env},windowsHide:true,stdio:['pipe','pipe','pipe']});
    let stdout='',stderr='';
    child.stdout.on('data',chunk=>{stdout+=chunk;});
    child.stderr.on('data',chunk=>{stderr+=chunk;});
    child.once('error',()=>reject(new Error('PROCESS_FAILED')));
    child.once('exit',code=>code===0?accept(stdout):reject(new Error(`PHASE_FAILED_${code}`)));
    child.stdin.on('error',()=>{});
    child.stdin.end(input);
  });
}

const cliRun=(args,options={})=>run(cli,['--profile',profile,'--yes','--output-format','json',...args],{
  ...options,env:{SUPABASE_HOME:join(tools,'supabase','galaxy-home'),...options.env},
});

try {
  await cliRun(['db','query',`--remote=${project}`,'--read-only','select 1 as ready']);
  console.log('Galaxy Labs: Supabase access verified.');
  phase='private worker configuration';
  const workerConfig=await run('ssh',['-o','BatchMode=yes','-o','ConnectTimeout=15','nod-vps',
    'sudo -n cat /etc/galaxy-labs/worker.env']);
  const token=workerConfig.split(/\r?\n/).find(line=>line.startsWith('GALAXY_LABS_WORKER_TOKEN='))?.split('=').slice(1).join('=');
  if(!token || token.length<40) throw new Error('WORKER_NOT_PROVISIONED');
  const protectedLogins=workerConfig.split(/\r?\n/).find(line=>line.startsWith('GALAXY_LABS_PROTECTED_LOGINS='))?.split('=')[1]?.split(',')||[];
  if(protectedLogins.length<2||protectedLogins.some(login=>!/^[1-9][0-9]{0,17}$/.test(login)))throw new Error('OWNER_PROTECTION_NOT_CONFIGURED');
  const publicKey=(await run('ssh',['-o','BatchMode=yes','-o','ConnectTimeout=15','nod-vps',
    'sudo -n base64 -w0 /etc/galaxy-labs/public.der'])).trim();
  if(!/^[A-Za-z0-9+/=]{300,}$/.test(publicKey)) throw new Error('INVALID_PUBLIC_KEY');
  phase='database migration';
  for(const name of ['20261203010000_galaxy_labs.sql','20261203020000_galaxy_labs_admin_real.sql','20261203030000_galaxy_labs_analytics.sql','20261203040000_galaxy_labs_member_analytics.sql']) {
    const migration=await readFile(join(root,'supabase/migrations',name),'utf8');
    await cliRun(['db','query',`--remote=${project}`],{input:`begin;\n${migration}\ncommit;`});
  }
  await cliRun(['db','query',`--remote=${project}`],{input:'insert into public.galaxy_labs_protected_accounts(login) values '
    +protectedLogins.map(login=>`('${login}')`).join(',')+' on conflict(login) do nothing;'});
  console.log('Galaxy Labs: two-slot database and permissions deployed.');
  phase='Edge secrets';
  await mkdir(join(work,'supabase'),{recursive:true});
  await writeFile(join(work,'supabase/config.toml'),
    'project_id = "galaxy-labs-activation"\n[edge_runtime]\nenabled = true\n[edge_runtime.secrets]\n'
    +'GALAXY_LABS_WORKER_TOKEN = "env(GALAXY_ACTIVATION_WORKER_TOKEN)"\n'
    +'GALAXY_LABS_PUBLIC_KEY_B64 = "env(GALAXY_ACTIVATION_PUBLIC_KEY)"\n');
  await cliRun(['--workdir',work,'secrets','set',`--remote=${project}`],{cwd:work,
    env:{GALAXY_ACTIVATION_WORKER_TOKEN:token,GALAXY_ACTIVATION_PUBLIC_KEY:publicKey}});
  phase='Galaxy Labs Edge Function';
  await cliRun(['functions','deploy','galaxy-labs',`--remote=${project}`,'--use-api','--no-verify-jwt']);
  console.log('Galaxy Labs: authenticated Edge Function deployed.');
  phase='outbound worker startup';
  await run('ssh',['-o','BatchMode=yes','nod-vps','sudo -n systemctl enable --now galaxy-labs-worker.service']);
  console.log('Galaxy Labs: outbound worker enabled; existing owner accounts untouched.');
  const context={window:{}};
  vm.runInNewContext(await readFile(join(root,'src/runtime-config.js'),'utf8'),context);
  const {SUPABASE_URL,SUPABASE_ANON_KEY}=context.window.GALAXY_RUNTIME_CONFIG;
  phase='unauthenticated request check';
  const response=await fetch(`${SUPABASE_URL}/functions/v1/galaxy-labs`,{
    method:'POST',headers:{apikey:SUPABASE_ANON_KEY,'Content-Type':'application/json'},
    body:JSON.stringify({action:'status'}),signal:AbortSignal.timeout(20000),redirect:'error',
  });
  if(response.status!==401) throw new Error('AUTH_CHECK_FAILED');
  console.log('Galaxy Labs: unauthenticated access rejected (401). Deployment verified.');
} catch {
  console.error(`Galaxy Labs deployment did not finish during ${phase}. No credentials are printed. Inspect the named phase before retrying.`);
  process.exitCode=1;
}
