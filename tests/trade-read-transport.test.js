import {afterEach,expect,it,vi} from 'vitest';
const backend=vi.hoisted(()=>({rpc:vi.fn(),invoke:vi.fn()}));
vi.mock('../src/services/supabase',()=>({supabase:{rpc:backend.rpc,functions:{invoke:backend.invoke}}}));
const {tradeManagement,watchTradeManagement}=await import('../src/services/trade-management');
const {loadMacroNews}=await import('../src/services/macro-news');
const scope='00000000-0000-4000-8000-000000000001';
const snapshot=()=>({scope,canClose:false,canConfigure:true,holdBreakEven:false,serverNow:new Date().toISOString()});
const reply=value=>({abortSignal:vi.fn(async()=>value)});
afterEach(()=>{vi.clearAllMocks();});
it('reads current account data through the caller JWT RPC and preserves normalization',async()=>{
 const current=snapshot();backend.rpc.mockReturnValue(reply({data:current}));
 expect(await tradeManagement.status(scope)).toMatchObject(current);
 expect(backend.rpc).toHaveBeenCalledWith('get_galaxy_trade_control',{p_scope:scope});
 expect(backend.invoke).not.toHaveBeenCalled();
});
it('keeps mutations on the authenticated Edge gateway',async()=>{
 backend.invoke.mockResolvedValue({data:snapshot()});
 await tradeManagement.automation(scope,{paused:true});
 expect(backend.invoke).toHaveBeenCalledWith('macro-news',expect.objectContaining({body:{action:'trade-automation',scope,paused:true}}));
 expect(backend.rpc).not.toHaveBeenCalled();
});
it('rejects wrong account results and never exposes raw database errors',async()=>{
 backend.rpc.mockReturnValueOnce(reply({data:{...snapshot(),scope:'someone-else'}}))
  .mockReturnValueOnce(reply({error:{message:'secret=private-fixture'}}));
 await expect(tradeManagement.status(scope)).rejects.toThrow('verificación');
 await expect(tradeManagement.status(scope)).rejects.toThrow('No se pudo verificar');
});
it('uses a single authorized bulk RPC for the unchanged visible refresh',async()=>{
 vi.stubGlobal('document',Object.assign(new EventTarget(),{hidden:false}));vi.stubGlobal('window',new EventTarget());
 backend.rpc.mockReturnValue(reply({data:{snapshots:[snapshot()]}}));
 const data=vi.fn(),error=vi.fn();const watcher=watchTradeManagement(scope,{onData:data,onError:error});
 try{
  await vi.waitFor(()=>expect(data).toHaveBeenCalled());
  expect(backend.rpc).toHaveBeenCalledWith('get_galaxy_trade_controls',{p_scopes:[scope]});
  expect(backend.invoke).not.toHaveBeenCalled();expect(error).not.toHaveBeenCalled();
 }finally{watcher.stop();vi.unstubAllGlobals();}
});
it('loads macro status directly while rejecting malformed snapshots',async()=>{
 backend.rpc.mockReturnValueOnce(reply({data:{events:[],reports:[],serverNow:new Date().toISOString()}}))
  .mockReturnValueOnce(reply({data:{events:[],reports:null}}));
 expect(await loadMacroNews()).toMatchObject({events:[],reports:[]});
 expect(backend.rpc).toHaveBeenCalledWith('get_macro_news',{});expect(backend.invoke).not.toHaveBeenCalled();
 await expect(loadMacroNews()).rejects.toThrow('No pudimos verificar');
});
