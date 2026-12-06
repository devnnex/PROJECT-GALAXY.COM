// Read private source in memory over SSH; generated includes never enter this repository.
import { spawn } from 'node:child_process';
import { prepareLabsStrategy } from '../runtime/galaxy-labs/prepare-build.mjs';
function run(args,input='') {return new Promise((resolve,reject)=>{const child=spawn('ssh',['-o','BatchMode=yes','-o','ConnectTimeout=15','nod-vps',...args],{windowsHide:true,stdio:['pipe','pipe','pipe']});let result='';child.stdout.on('data',data=>result+=data);child.on('error',()=>reject(Error('SSH_FAILED')));child.on('exit',code=>code===0?resolve(result):reject(Error('PRIVATE_PREPARATION_FAILED')));child.stdin.end(input);});}
const source=await run(['sudo -n cat /srv/apps/mt5/source/XAUUSD_Ruptura_Rangos_M1_M5.mq5']);
await run(['sudo -n install -d -o mt5-demo -g mt5-demo -m 700 /var/lib/galaxy-macro-build/labs']);
await run(['sudo -n tee /var/lib/galaxy-macro-build/labs/DevnexOriginal.mqh >/dev/null'],prepareLabsStrategy(source));
await run(['sudo -n chown mt5-demo:mt5-demo /var/lib/galaxy-macro-build/labs/DevnexOriginal.mqh']);
console.log('Private Labs include prepared without publishing strategy source.');
