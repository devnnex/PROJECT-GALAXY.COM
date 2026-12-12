import {webcrypto} from 'node:crypto';
import {expect,it,vi} from 'vitest';
import {createLabsHandler} from '../supabase/functions/galaxy-labs/handler.js';

const secret='fixture-worker-secret-32-characters-minimum';
const report={action:'worker-report',id:'00000000-0000-4000-8000-000000000001',version:1,
 leaseToken:'00000000-0000-4000-8000-000000000002',status:'error',messageCode:'WORKER_ERROR'};
function harness(){
 const adminRpc=vi.fn(async()=>({accepted:true}));
 const handler=createLabsHandler({adminRpc,workerToken:()=>secret,crypto:webcrypto});
 const request=(operations,token=secret)=>handler(new Request('https://galaxy.test/labs',{method:'POST',
  headers:{'x-galaxy-labs-worker':token},body:JSON.stringify({action:'worker-batch',operations})}));
 return {adminRpc,request};
}
it('authenticates the complete batch before any privileged RPC',async()=>{
 const h=harness();expect((await h.request([report],'wrong')).status).toBe(401);expect(h.adminRpc).not.toHaveBeenCalled();
});
it('validates every operation before mutation and rejects arbitrary or nested actions',async()=>{
 for(const operations of [[],Array(13).fill(report),[report,{...report,id:'bad'}],[report,{action:'worker-poll'}],
  [{action:'worker-batch',operations:[report]}],[{action:'admin-global-pause',paused:true}]]){
  const h=harness();expect((await h.request(operations)).status).toBe(400);expect(h.adminRpc).not.toHaveBeenCalled();
 }
});
it('keeps ordered lease results and isolates sanitized per-operation failures',async()=>{
 const h=harness();h.adminRpc.mockResolvedValueOnce({accepted:false}).mockRejectedValueOnce(Error('private credentials'))
  .mockResolvedValueOnce({accepted:true});
 const response=await h.request([report,report,report]);expect(response.status).toBe(200);
 expect(await response.json()).toEqual({results:[{ok:true,data:{accepted:false}},{ok:false,error:'SERVICE_UNAVAILABLE'},{ok:true,data:{accepted:true}}]});
 expect(h.adminRpc.mock.calls.every(([name])=>name==='report_galaxy_lab')).toBe(true);
});
it('rejects streamed aggregate payloads larger than the existing limit',async()=>{
 const h=harness();expect((await h.request([{...report,padding:'x'.repeat(132000)}])).status).toBe(413);
 expect(h.adminRpc).not.toHaveBeenCalled();
});
