import { webcrypto } from 'node:crypto';
import { beforeAll,expect,it,vi } from 'vitest';
import { createLabsHandler } from '../supabase/functions/galaxy-labs/handler.js';
import { validateMemberInput,validateWorkerInput } from '../supabase/functions/galaxy-labs/protocol.js';

const id='00000000-0000-4000-8000-000000000001',connectionId='00000000-0000-4000-8000-000000000111';
const password='replacement-sensitive-fixture';
const profile={id,status:'ACTIVE',isGuest:false};
const state=(accountType='demo')=>({capacity:7,occupied:1,available:6,connection:{id:connectionId,accountType,status:'error',messageCode:'AUTH_FAILED',lastHeartbeatAt:null}});
let keyPair,publicKey;
beforeAll(async()=>{
 keyPair=await webcrypto.subtle.generateKey({name:'RSA-OAEP',modulusLength:3072,publicExponent:new Uint8Array([1,0,1]),hash:'SHA-256'},true,['encrypt','decrypt']);
 publicKey=Buffer.from(await webcrypto.subtle.exportKey('spki',keyPair.publicKey)).toString('base64');
},20000);
const body=(extra={})=>({action:'update-credentials',connectionId,password,consent:true,...extra});
const request=(value=body())=>new Request('https://galaxy.test/labs',{method:'POST',headers:{origin:'https://devnnex.github.io',authorization:'Bearer member'},body:JSON.stringify(value)});
function harness(extra={}){
 const deps={authenticate:vi.fn(async()=>profile),userRpc:vi.fn(async()=>state()),adminRpc:vi.fn(async()=>({id:connectionId,credentialsRevision:2})),publicKey:()=>publicKey,crypto:webcrypto,...extra};
 return {...deps,handler:createLabsHandler(deps)};
}

it('uses the current JWT identity, encrypts the new password and returns only projected member state',async()=>{
 const h=harness();h.userRpc.mockResolvedValueOnce(state()).mockResolvedValueOnce({...state(),connection:{...state().connection,status:'provisioning',messageCode:'QUEUED'}});
 const response=await h.handler(request(body({userId:'spoofed'})));
 expect(response.status).toBe(202);expect(h.userRpc).toHaveBeenCalledTimes(2);
 expect(h.userRpc).toHaveBeenNthCalledWith(1,'Bearer member','get_galaxy_labs',{});
 const [name,args]=h.adminRpc.mock.calls[0];expect(name).toBe('replace_galaxy_lab_credentials');expect(args).toMatchObject({p_user:id,p_connection_id:connectionId});
 expect(JSON.stringify(args)).not.toContain(password);
 const decrypted=await webcrypto.subtle.decrypt({name:'RSA-OAEP'},keyPair.privateKey,Buffer.from(args.p_encrypted_password,'base64'));
 expect(new TextDecoder().decode(decrypted)).toBe(password);
 const value=await response.json();expect(value.connection.status).toBe('provisioning');expect(JSON.stringify(value)).not.toContain(password);expect(JSON.stringify(value)).not.toContain(args.p_encrypted_password);
});

it('determines real consent from the server-owned row and rejects client attempts to change identity',async()=>{
 const h=harness({userRpc:vi.fn(async()=>state('real'))});
 const response=await h.handler(request());expect(response.status).toBe(400);expect(await response.json()).toMatchObject({code:'REAL_CONSENT_REQUIRED'});expect(h.adminRpc).not.toHaveBeenCalled();
 expect((await h.handler(request(body({realConsent:true})))).status).toBe(202);
 for(const patch of [{login:'999999'},{accountType:'demo'},{server:'Deriv-Demo'},{symbol:'EURUSD'},{timeframe:'M1'}])expect(()=>validateMemberInput(body(patch))).toThrow('INVALID_REQUEST');
});

it('rejects mismatched ownership before encryption or any privileged write',async()=>{
 for(const connection of [null,{...state().connection,id:'another-connection'}]){
  const h=harness({userRpc:vi.fn(async()=>({...state(),connection})),publicKey:()=>''});
  expect((await h.handler(request())).status).toBe(404);expect(h.adminRpc).not.toHaveBeenCalled();
 }
 const h=harness({userRpc:vi.fn(async()=>state('unrecognized'))});expect((await h.handler(request())).status).toBe(409);expect(h.adminRpc).not.toHaveBeenCalled();
});

it('validates explicit consent, byte length, controls and connection identifiers without retaining identity fields',()=>{
 const valid=validateMemberInput(body({userId:'ignored',realConsent:true}));expect(valid).toEqual({action:'update-credentials',connectionId,password,realConsent:true});
 for(const patch of [{password:''},{password:'x'.repeat(257)},{password:'🚀'.repeat(65)},{password:'x\n[Experts]'},{password:'x\u0000y'},{password:null}])expect(()=>validateMemberInput(body(patch))).toThrow('INVALID_PASSWORD');
 expect(()=>validateMemberInput(body({consent:false}))).toThrow('CONSENT_REQUIRED');
 expect(()=>validateMemberInput(body({connectionId:'../../owner'}))).toThrow('INVALID_REQUEST');
 expect(validateMemberInput(body({password:'🚀'.repeat(64)})).password.length).toBe(128);
});

it('keeps all auth and service failures sanitized and maps locked or rate-limited corrections accurately',async()=>{
 for(const authenticated of [null,{...profile,status:'SUSPENDED'},{...profile,isGuest:true}]){
  const h=harness({authenticate:vi.fn(async()=>authenticated)});expect((await h.handler(request())).status).toBe(403);expect(h.adminRpc).not.toHaveBeenCalled();
 }
 for(const [code,status] of [['CREDENTIALS_LOCKED',409],['RATE_LIMITED',429],['db says '+password,503]]){
  const h=harness({adminRpc:vi.fn(async()=>{throw Error(code);})});const response=await h.handler(request());expect(response.status).toBe(status);expect(await response.text()).not.toContain(password);
 }
 const h=harness({publicKey:()=>''});expect((await h.handler(request())).status).toBe(503);expect(h.adminRpc).not.toHaveBeenCalled();
});

it('allows only a structured runtime CREDENTIALS_LOCKED report, never an arbitrary secret as a message',()=>{
 const worker={action:'worker-report',id,leaseToken:connectionId,version:2,status:'error',messageCode:'CREDENTIALS_LOCKED'};
 expect(validateWorkerInput(worker)).toMatchObject({messageCode:'CREDENTIALS_LOCKED'});
 expect(()=>validateWorkerInput({...worker,messageCode:password})).toThrow('INVALID_REQUEST');
});
