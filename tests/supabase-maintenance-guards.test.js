import {expect,it} from 'vitest';
import {assertQuietWindow,assertSnapshotStable} from '../scripts/lib/maintenance-guards.mjs';
const quiet=()=>({activeSessions:0,pendingCommands:0,soonEvents:0,longTransactions:0,
 accounts:[{slot:1,heartbeatAge:3,positions:1,orders:0}],jobs:[{name:'scanner',schedule:'5 seconds',active:true}],
 stableData:{profiles:{rows:9,hash:'fixture'},wallets:{rows:9,hash:'fixture'}}});

it('allows a verified quiet window without modifying open broker exposure or the snapshot',()=>{
 const before=quiet(),copy=structuredClone(before);
 expect(()=>assertQuietWindow(before)).not.toThrow();expect(before).toEqual(copy);
});
it.each(['activeSessions','pendingCommands','soonEvents','longTransactions'])('blocks maintenance when %s reports activity or unknown state',key=>{
 expect(()=>assertQuietWindow({...quiet(),[key]:1})).toThrow('ACTIVITY_GATE_BLOCKED');
 for(const value of [undefined,null,-1,NaN,Infinity,'0',0.5])expect(()=>assertQuietWindow({...quiet(),[key]:value})).toThrow('ACTIVITY_STATE_UNKNOWN');
});
it('rejects missing or stale worker proof instead of treating it as an idle account',()=>{
 for(const heartbeatAge of [null,undefined,NaN,Infinity,-1,15,30]){
  expect(()=>assertQuietWindow({...quiet(),accounts:[{heartbeatAge}]})).toThrow('WORKER_NOT_FRESH');
 }
 expect(()=>assertQuietWindow({...quiet(),accounts:null})).toThrow('WORKER_NOT_FRESH');
});
it('allows fresh runtime telemetry to advance while requiring business fingerprints and scheduler settings to stay unchanged',()=>{
 const before=quiet(),after=structuredClone(before);after.accounts[0].heartbeatAge=1;
 expect(()=>assertSnapshotStable(before,after)).not.toThrow();
 after.stableData.wallets.hash='changed';expect(()=>assertSnapshotStable(before,after)).toThrow('BUSINESS_SNAPSHOT_CHANGED');
});
it('blocks further maintenance if account allocation or cron configuration changed',()=>{
 const before=quiet(),after=structuredClone(before);after.jobs[0].active=false;
 expect(()=>assertSnapshotStable(before,after)).toThrow('CRON_CONFIGURATION_CHANGED');
 after.jobs=before.jobs;after.accounts=[];
 expect(()=>assertSnapshotStable(before,after)).toThrow('ACCOUNT_COUNT_CHANGED');
});
