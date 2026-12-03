import { createClient } from 'npm:@supabase/supabase-js@2.112.3';
import { createLabsHandler } from './handler.js';

const url=Deno.env.get('SUPABASE_URL')!;
const auth={persistSession:false,autoRefreshToken:false};
const admin=createClient(url,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth});
function memberClient(authorization:string){
 return createClient(url,Deno.env.get('SUPABASE_ANON_KEY')!,{auth,global:{headers:{Authorization:authorization}}});
}
function rpcFailure(error:{message?:string}|null){
 if(error)throw new Error(error.message||'SERVICE_UNAVAILABLE');
}
Deno.serve(createLabsHandler({
 publicKey:()=>Deno.env.get('GALAXY_LABS_PUBLIC_KEY_B64')||'',
 workerToken:()=>Deno.env.get('GALAXY_LABS_WORKER_TOKEN')||'',
 allowedOrigins:(Deno.env.get('APP_ALLOWED_ORIGINS')||'https://devnnex.github.io,http://localhost:5173,http://127.0.0.1:5173').split(',').map(origin=>origin.trim()),
 async authenticate(authorization:string){
  if(!authorization.startsWith('Bearer '))throw new Error('AUTH_REQUIRED');
  const client=memberClient(authorization);
  const {data:identity,error}=await client.auth.getUser(authorization.slice(7));
  if(error||!identity.user)throw new Error('AUTH_REQUIRED');
  const {data:profile,error:profileError}=await client.rpc('get_current_user').abortSignal(AbortSignal.timeout(8000));
  if(profileError||profile?.id!==identity.user.id)throw new Error('AUTH_REQUIRED');
  return profile;
 },
 async userRpc(authorization:string,name:string,args:Record<string,unknown>){
  const {data,error}=await memberClient(authorization).rpc(name,args).abortSignal(AbortSignal.timeout(10000));
  rpcFailure(error);return data;
 },
 async adminRpc(name:string,args:Record<string,unknown>){
  const {data,error}=await admin.rpc(name,args).abortSignal(AbortSignal.timeout(10000));
  rpcFailure(error);return data;
 },
}));
