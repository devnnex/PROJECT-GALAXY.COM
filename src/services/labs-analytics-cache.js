// Last verified reads live only in memory, partitioned by the signed-in identity.
// Switching accounts within a read never needs another MT5 or HTTP request.
const entries=new Map();
let owner='';
const identity=user=>user?.id&&typeof user.email==='string'?`${user.id}:${user.email.trim().toLowerCase()}`:'';
const periods=new Set([0,7,30,90]);
function key(user,scope,days){
 const next=identity(user);
 if(!next||!['admin','member'].includes(scope)||!periods.has(days))return null;
 if(next!==owner){entries.clear();owner=next;}
 return `${scope}:${days}`;
}
export function readCachedLabsAnalytics(user,scope,days,now=Date.now()){
 const id=key(user,scope,days),entry=id&&entries.get(id);
 if(!entry)return null;
 if(now<entry.at||now-entry.at>300_000){entries.delete(id);return null;}
 return entry.data;
}
export function cacheLabsAnalytics(user,scope,data,now=Date.now()){
 const id=key(user,scope,data?.periodDays);
 if(!id||!Array.isArray(data?.accounts))return;
 if(scope==='admin'?(user.email.trim().toLowerCase()!=='elkin56ty@gmail.com'||data.canAdmin!==true)
   :(data.canViewOwn!==true||data.userId!==user.id||data.accounts.some(row=>row.userId!==user.id)))return;
 entries.set(id,{data,at:now});
}
export function clearCachedLabsAnalytics(user){if(identity(user)===owner)entries.clear();}
export function analyticsAccessLost(error){
 return ['UNAUTHORIZED','AUTH_REQUIRED','FORBIDDEN','ACCESS_DENIED','ADMIN_REQUIRED','INVALID_ANALYTICS'].includes(error?.code);
}
