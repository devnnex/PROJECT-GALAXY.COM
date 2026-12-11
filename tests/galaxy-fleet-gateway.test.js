import {it,expect,vi} from 'vitest';
import {webcrypto} from 'node:crypto';
import {createMacroHandler} from '../supabase/functions/macro-news/handler.js';
import {fleetInput} from '../supabase/functions/macro-news/fleet.js';
const id='00000000-0000-4000-8000-000000000001',key='a'.repeat(64);
const entry=()=>({action:'trade-batch',batchId:id,command:'BUY',targets:[{connectionId:id,identityKey:key,lotSize:.01,password:'must-drop'}],settings:{slDistance:10,tpDistance:15,trailingDistance:0,sideFilter:'ALL'}});
it('passes explicit authenticated arguments without credentials and keeps broker identity proofs',async()=>{
 const userRpc=vi.fn(async()=>({id,results:[],pending:0})),adminRpc=vi.fn();
 const handler=createMacroHandler({authenticate:async()=>({id,status:'ACTIVE'}),userRpc,adminRpc,crypto:webcrypto});
 const result=await handler(new Request('https://galaxy.invalid',{method:'POST',headers:{authorization:'Bearer fixture'},body:JSON.stringify(entry())}));
 expect(result.status).toBe(202);expect(userRpc).toHaveBeenCalledWith('Bearer fixture','request_galaxy_trade_batch',{p_id:id,p_action:'BUY',p_targets:[{connectionId:id,identityKey:key,lotSize:.01}],p_settings:entry().settings});expect(adminRpc).not.toHaveBeenCalled();
});
it('rejects duplicate, malformed, nonfinite and unbound entry targets before queueing',()=>{
 for(const patch of [{targets:[]},{targets:[...entry().targets,...entry().targets]},{targets:[{connectionId:id,identityKey:null,lotSize:.01}]},{targets:[{connectionId:id,identityKey:key,lotSize:Infinity}]},{settings:{slDistance:0}},{settings:{tpDistance:-1}},{command:'ARBITRARY'}])expect(()=>fleetInput({...entry(),...patch})).toThrow();
 expect(fleetInput({...entry(),command:'CLOSE',targets:[{connectionId:id,identityKey:null}],settings:{sideFilter:'SELL'}})).toMatchObject({p_targets:[{connectionId:id,identityKey:null}],p_settings:{sideFilter:'SELL'}});
});
it('keeps partial protective requests free of irrelevant lot and stop defaults',()=>{
 const input=fleetInput({...entry(),command:'BE_ONE',settings:{sideFilter:'ALL'}});expect(input.p_targets[0]).not.toHaveProperty('lotSize');expect(input.p_settings).toEqual({sideFilter:'ALL'});
});
