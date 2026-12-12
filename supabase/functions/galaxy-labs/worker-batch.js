import {validateWorkerInput} from './protocol.js';

const actions=new Set(['worker-report','worker-analytics','worker-strategy-samples']);
export function validateWorkerBatch(body){
 if(!Array.isArray(body.operations)||body.operations.length<1||body.operations.length>12)throw Error('INVALID_REQUEST');
 // Validate every operation before performing the first database mutation.
 return body.operations.map(operation=>{
  if(!actions.has(operation?.action))throw Error('INVALID_REQUEST');
  return validateWorkerInput(operation);
 });
}

export async function runWorkerBatch(operations,execute){
 const results=new Array(operations.length),groups=new Map();
 operations.forEach((input,index)=>{
  if(!groups.has(input.id))groups.set(input.id,[]);
  groups.get(input.id).push({input,index});
 });
 // Serialize each connection's lease operations, while unrelated accounts
 // proceed concurrently. Return results in exactly the original request order.
 await Promise.all([...groups.values()].map(async group=>{
  for(const {input,index} of group){
   try{results[index]={ok:true,data:await execute(input)};}
   catch{results[index]={ok:false,error:'SERVICE_UNAVAILABLE'};}
  }
 }));
 return {results};
}
