// Read private source in memory over SSH; generated includes never enter this repository.
import { spawn } from 'node:child_process';
import { readFile } from 'node:fs/promises';
const adapter=(await readFile(new URL('../runtime/galaxy-labs/prepare-build.mjs',import.meta.url))).toString('base64');
const exitPolicy=(await readFile(new URL('../runtime/galaxy-labs/StrategyExitPolicy.mqh',import.meta.url))).toString('base64');
const fleetHeaders=Object.fromEntries(await Promise.all(['FleetPolicy.mqh','FleetTrade.mqh','ManualIntent.mqh','StrategyPolicy.mqh','StrategyLearning.mqh','StrategyEngine.mqh'].map(async name=>[name,(await readFile(new URL('../runtime/galaxy-labs/'+name,import.meta.url))).toString('base64')])));
const accountAnalytics=(await readFile(new URL('../runtime/galaxy-labs/AccountAnalytics.mqh',import.meta.url))).toString('base64');
const newsHeaders=Object.fromEntries(await Promise.all(['NewsEngine.mqh','NewsPolicy.mqh','NewsStraddle.mqh'].map(async name=>[name,(await readFile(new URL('../runtime/macro-news/'+name,import.meta.url))).toString('base64')])));
const program=`import {readFile,writeFile,mkdir} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {prepareLabsStrategy,prepareOwnerStrategy,prepareTradeStops,prepareManualStops} from 'file:///var/lib/galaxy-macro-build/prepare-build.mjs';
const source=await readFile('/srv/apps/mt5/source/XAUUSD_Ruptura_Rangos_M1_M5.mq5','utf8');
await mkdir('/var/lib/galaxy-macro-build/labs',{recursive:true});
await writeFile('/var/lib/galaxy-macro-build/labs/AccountAnalytics.mqh',Buffer.from('${accountAnalytics}','base64'));
for(const output of ['/var/lib/galaxy-macro-build','/var/lib/galaxy-macro-build/labs'])
{
 await writeFile(output+'/StrategyExitPolicy.mqh',Buffer.from('${exitPolicy}','base64'));
 for(const [name,data] of Object.entries(${JSON.stringify(fleetHeaders)}))await writeFile(output+'/'+name,Buffer.from(data,'base64'));
 for(const [name,data] of Object.entries(${JSON.stringify(newsHeaders)}))await writeFile(output+'/'+name,Buffer.from(data,'base64'));
}
await writeFile('/var/lib/galaxy-macro-build/original-source.sha256',createHash('sha256').update(source).digest('hex'));
await writeFile('/var/lib/galaxy-macro-build/DevnexOriginal.mqh',prepareManualStops(prepareTradeStops(prepareOwnerStrategy(source))));
await writeFile('/var/lib/galaxy-macro-build/labs/DevnexOriginal.mqh',prepareManualStops(prepareTradeStops(prepareLabsStrategy(source))));`;
const command=`import pathlib,base64,subprocess
root=pathlib.Path('/var/lib/galaxy-macro-build');root.mkdir(mode=0o700,parents=True,exist_ok=True)
(root/'prepare-build.mjs').write_bytes(base64.b64decode('${adapter}'))
subprocess.run(['/usr/bin/node','--input-type=module'],input=base64.b64decode('${Buffer.from(program).toString('base64')}'),stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=True)
subprocess.run(['chown','-R','mt5-demo:mt5-demo',str(root)],check=True)
print('Private owner/Labs includes prepared; original source unchanged.')`;
await new Promise((resolve,reject)=>{
 const child=spawn('ssh',['-o','BatchMode=yes','-o','ConnectTimeout=15','nod-vps','sudo -n python3 -'],{windowsHide:true,stdio:['pipe','inherit','inherit']});
 child.on('error',()=>reject(Error('SSH_FAILED')));child.stdin.on('error',()=>{});
 child.on('exit',code=>code===0?resolve():reject(Error('PRIVATE_PREPARATION_FAILED')));child.stdin.end(command);
});
