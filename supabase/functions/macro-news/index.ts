import { createClient } from 'npm:@supabase/supabase-js@2.112.3';
import { createMacroHandler } from './handler.js';
const url=Deno.env.get('SUPABASE_URL')!;
const auth={persistSession:false,autoRefreshToken:false};
const admin=createClient(url,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth});
const member=(authorization:string)=>createClient(url,Deno.env.get('SUPABASE_ANON_KEY')!,{auth,global:{headers:{Authorization:authorization}}});
Deno.serve(createMacroHandler({
 workerToken:()=>Deno.env.get('GALAXY_LABS_WORKER_TOKEN')||'',
 allowedOrigins:(Deno.env.get('APP_ALLOWED_ORIGINS')||'https://devnnex.github.io,http://localhost:5173,http://127.0.0.1:5173').split(',').map(value=>value.trim()),
 async authenticate(authorization:string){
  if(!authorization.startsWith('Bearer '))throw Error('AUTH_REQUIRED');
  const client=member(authorization);
  const {data,error}=await client.auth.getUser(authorization.slice(7));
  if(error||!data.user)throw Error('AUTH_REQUIRED');
  const profile=await client.rpc('get_current_user').abortSignal(AbortSignal.timeout(8000));
  if(profile.error||profile.data?.id!==data.user.id)throw Error('AUTH_REQUIRED');return profile.data;
 },
 async userRpc(authorization:string,name:string,args:object){
  const {data,error}=await member(authorization).rpc(name,args).abortSignal(AbortSignal.timeout(8000));
  if(error)throw Error('SERVICE_UNAVAILABLE');return data;
 },
 async adminRpc(name:string,args:object){
  const {data,error}=await admin.rpc(name,args).abortSignal(AbortSignal.timeout(8000));
  if(error)throw Error('SERVICE_UNAVAILABLE');return data;
 },
}));
