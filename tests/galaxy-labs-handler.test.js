import { webcrypto } from 'node:crypto';
import { beforeAll, expect, it, vi } from 'vitest';
import { createLabsHandler } from '../supabase/functions/galaxy-labs/handler.js';
import { encryptPassword, validateMemberInput, validateWorkerInput } from '../supabase/functions/galaxy-labs/protocol.js';

const member={id:'00000000-0000-4000-8000-000000000001',status:'ACTIVE',isGuest:false};
const state={capacity:2,occupied:0,available:2,workerOnline:true,connection:null};
const password='sensitive-fixture-password';
const workerSecret='worker-fixture-secret-long-enough-for-testing';
let keyPair,publicKey;
beforeAll(async()=>{
 keyPair=await webcrypto.subtle.generateKey({name:'RSA-OAEP',modulusLength:3072,publicExponent:new Uint8Array([1,0,1]),hash:'SHA-256'},true,['encrypt','decrypt']);
 publicKey=Buffer.from(await webcrypto.subtle.exportKey('spki',keyPair.publicKey)).toString('base64');
},20000);
const req=(body={action:'status'},headers={})=>new Request('https://galaxy.test/labs',{method:'POST',headers:{origin:'https://devnnex.github.io',authorization:'Bearer fixture',...headers},body:JSON.stringify(body)});
function harness(extra={}){
 const dependencies={authenticate:vi.fn(async()=>member),userRpc:vi.fn(async()=>state),adminRpc:vi.fn(async()=>({id:'reserved'})),
  publicKey:()=>publicKey,workerToken:()=>workerSecret,crypto:webcrypto,...extra};
 return {...dependencies,handler:createLabsHandler(dependencies)};
}

it('encrypts UTF8 passwords using the worker public key and returns no password/ciphertext to members',async()=>{
 const h=harness();const response=await h.handler(req({action:'connect',login:'100001',password,consent:true}));
 expect(response.status).toBe(202);expect(await response.json()).toEqual(state);
 const [name,args]=h.adminRpc.mock.calls[0];expect(name).toBe('reserve_galaxy_lab');
 expect(args).toMatchObject({p_user:member.id,p_login:'100001'});
 expect(JSON.stringify(args)).not.toContain(password);
 const decrypted=await webcrypto.subtle.decrypt({name:'RSA-OAEP'},keyPair.privateKey,Buffer.from(args.p_encrypted_password,'base64'));
 expect(new TextDecoder().decode(decrypted)).toBe(password);
});

it('checks authentication and active registered membership before storing anything',async()=>{
 for(const profile of [null,{...member,status:'SUSPENDED'},{...member,isGuest:true}]){
  const h=harness({authenticate:async()=>profile});expect((await h.handler(req())).status).toBe(403);expect(h.adminRpc).not.toHaveBeenCalled();
 }
 const h=harness({authenticate:async()=>{throw new Error(password);}});
 const response=await h.handler(req());expect(response.status).toBe(401);expect(await response.text()).not.toContain(password);
});

it('rejects malformed logins, real servers, controls, missing consent, and oversize RSA payloads',()=>{
 for(const updates of [{login:'0'},{login:'1'.repeat(19)},{login:'100\n001'},{server:'DerivSVG-Server'},
  {password:'x\n[Experts]'},{password:'🚀'.repeat(70)},{consent:false}])
  expect(()=>validateMemberInput({action:'connect',login:'100001',password,consent:true,...updates})).toThrow();
 expect(()=>validateMemberInput({action:'disconnect',connectionId:'../../etc/passwd'})).toThrow();
});

it('enforces methods, origin, bounded streamed bodies and sanitized service failures',async()=>{
 const h=harness();
 expect((await h.handler(req({}, {origin:'https://evil.test'}))).status).toBe(403);
 expect((await h.handler(new Request('https://galaxy.test/labs'))).status).toBe(405);
 expect((await h.handler(req({action:'connect',password:'x'.repeat(10000)}))).status).toBe(413);
 const failed=harness({adminRpc:async()=>{throw new Error('Postgres says '+password);}});
 const response=await failed.handler(req({action:'connect',login:'100001',password,consent:true}));
 expect(response.status).toBe(503);expect(await response.text()).not.toContain(password);
});

it('returns stable capacity errors without database details or credentials',async()=>{
 const h=harness({adminRpc:async()=>{throw new Error('CAPACITY_FULL');}});
 const response=await h.handler(req({action:'connect',login:'100001',password,consent:true}));
 expect(response.status).toBe(409);expect(await response.json()).toMatchObject({code:'CAPACITY_FULL'});
});

it('uses member JWT for own commands and never accepts a client-supplied user id',async()=>{
 const h=harness();await h.handler(req({action:'pause',connectionId:member.id,userId:'someone-else'}));
 expect(h.userRpc.mock.calls[0]).toEqual(['Bearer fixture','request_galaxy_lab_action',{p_connection_id:member.id,p_action:'pause'}]);
 expect(h.adminRpc).not.toHaveBeenCalled();
});

it('separates worker authentication from member JWT and accepts only structured worker reports',async()=>{
 const h=harness();
 expect((await h.handler(req({action:'worker-poll'}))).status).toBe(401);
 expect((await h.handler(req({action:'worker-poll'},{'X-Galaxy-Labs-Worker':'wrong'}))).status).toBe(401);
 const response=await h.handler(req({action:'worker-poll'},{'X-Galaxy-Labs-Worker':workerSecret}));
 expect(response.status).toBe(200);expect(h.adminRpc).toHaveBeenLastCalledWith('claim_galaxy_lab_jobs',{});
 expect(h.authenticate).not.toHaveBeenCalled();
 expect(()=>validateWorkerInput({action:'worker-report',id:member.id,leaseToken:member.id,version:1,status:'active',messageCode:password})).toThrow();
});

it('fails closed if the encryption key or worker token is not configured',async()=>{
 const h=harness({publicKey:()=>''});expect((await h.handler(req({action:'connect',login:'100001',password,consent:true}))).status).toBe(503);
 const worker=harness({workerToken:()=>''});expect((await worker.handler(req({action:'worker-poll'},{'X-Galaxy-Labs-Worker':''}))).status).toBe(401);
});

it('forwards only the agreed runtime proof and strips arbitrary worker report fields',async()=>{
 const proof={login:'100001',server:'Deriv-Demo',mode:0,symbol:'XAUUSD',period:5,commandVersion:2,
  positions:0,orders:0,initialized:true,connected:true,terminalTradeAllowed:true,mqlTradeAllowed:true,
  accountTradeAllowed:true,accountExpertAllowed:true,entryEnabled:true,password};
 const h=harness({adminRpc:async(_name,args)=>args});
 const response=await h.handler(req({action:'worker-report',id:member.id,leaseToken:member.id,version:2,
  status:'active',messageCode:'ACTIVE',heartbeat:proof,password},{'X-Galaxy-Labs-Worker':workerSecret}));
 expect(response.status).toBe(200);expect(await response.text()).not.toContain(password);
 const invalid={action:'worker-report',id:member.id,leaseToken:member.id,version:2,status:'active',messageCode:'ACTIVE',heartbeat:{...proof,connected:'true'}};
 expect(()=>validateWorkerInput(invalid)).toThrow('INVALID_REQUEST');
});
