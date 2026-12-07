import {afterEach,expect,it,vi} from 'vitest';
import {boundedBootstrap} from '../src/services/app-bootstrap';
afterEach(()=>vi.useRealTimers());
it('resolves a verified session and preserves authentication failures',async()=>{
 expect(await boundedBootstrap(async()=>({id:'verified'}))).toEqual({id:'verified'});
 await expect(boundedBootstrap(async()=>{throw Error('session rejected');})).rejects.toThrow('session rejected');
});
it('ends a hung session lookup and cannot replace the timeout with a late user',async()=>{
 vi.useFakeTimers();let finish;
 const lookup=new Promise(resolve=>{finish=resolve;});
 const result=boundedBootstrap(()=>lookup);const rejected=expect(result).rejects.toThrow('verificar tu sesión');
 await vi.advanceTimersByTimeAsync(12001);await rejected;
 finish({id:'late'});await vi.advanceTimersByTimeAsync(0);await expect(result).rejects.toThrow('verificar tu sesión');
});
