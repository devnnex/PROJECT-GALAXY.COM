export function assertQuietWindow(value){
 for(const key of ['activeSessions','pendingCommands','soonEvents','longTransactions']){
  if(!Number.isSafeInteger(value?.[key])||value[key]<0)throw Error('ACTIVITY_STATE_UNKNOWN');
  if(value[key]>0)throw Error('ACTIVITY_GATE_BLOCKED');
 }
 if(!Array.isArray(value.accounts)||value.accounts.some(account=>
  !Number.isFinite(account.heartbeatAge)||account.heartbeatAge<0||account.heartbeatAge>=15))throw Error('WORKER_NOT_FRESH');
}

export function assertSnapshotStable(before,after){
 if(!before?.stableData||!after?.stableData||JSON.stringify(before.stableData)!==JSON.stringify(after.stableData))throw Error('BUSINESS_SNAPSHOT_CHANGED');
 if(!Array.isArray(before.jobs)||!Array.isArray(after.jobs)||JSON.stringify(before.jobs)!==JSON.stringify(after.jobs))throw Error('CRON_CONFIGURATION_CHANGED');
 if(!Array.isArray(before.accounts)||!Array.isArray(after.accounts)||before.accounts.length!==after.accounts.length)throw Error('ACCOUNT_COUNT_CHANGED');
}
