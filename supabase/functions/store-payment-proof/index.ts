import { createClient } from "npm:@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"https://mandiraghosh783.github.io","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
// Separate endpoint: checkout, review, and enquiry verification remain untouched.
Deno.serve(async req=>{
 const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json","Cache-Control":"no-store"}});
 if(req.method==="OPTIONS")return new Response(null,{headers:cors});
 if(req.method!=="POST")return reply({error:"Method not allowed"},405);
 try {
  const size=Number(req.headers.get("content-length")||0);
  if(size>1_100_000)return reply({error:"Request too large"},413);
  const reader=req.body?.getReader();if(!reader)return reply({error:"Invalid request"},400);
  const chunks:Uint8Array[]=[];let bytes=0;
  for(;;){const {done,value}=await reader.read();if(done)break;bytes+=value.byteLength;if(bytes>1_100_000){await reader.cancel();return reply({error:"Request too large"},413);}chunks.push(value);}
  const body=new Uint8Array(bytes);let offset=0;for(const chunk of chunks){body.set(chunk,offset);offset+=chunk.byteLength;}
  const {token,operation,args}=JSON.parse(new TextDecoder().decode(body));
  if(operation!=="payment_proof"||typeof token!=="string"||!token.length||token.length>2048||!args||typeof args!=="object"||Array.isArray(args)||
    typeof args.p_id!=="string"||!args.p_id.length||args.p_id.length>80||
    typeof args.p_email!=="string"||!args.p_email.length||args.p_email.length>254||
    typeof args.p_image!=="string"||args.p_image.length<172||args.p_image.length>1_000_000||
    !/^[A-Za-z0-9+/]+={0,2}$/.test(args.p_image)||
    Object.keys(args).some(k=>!["p_id","p_email","p_image"].includes(k))
  )return reply({error:"Invalid request"},400);
  const secret=Deno.env.get("TURNSTILE_SECRET_KEY");
  if(!secret)return reply({error:"Verification unavailable"},503);
  const verification=await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify",{method:"POST",body:new URLSearchParams({secret,response:token})});
  const result=await verification.json();
  if(!result.success||result.hostname!=="mandiraghosh783.github.io"||result.action!=="payment_proof")return reply({error:"CAPTCHA verification failed"},403);
  const db=createClient(Deno.env.get("SUPABASE_URL")!,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,{auth:{persistSession:false}});
  const {data,error}=await db.rpc("submit_store_payment_proof",{p_id:args.p_id,p_email:args.p_email,p_image:args.p_image});
  if(error){console.error("Store payment screenshot RPC failed",error.code);return reply({error:"Request could not be completed"},400);}
  return reply({data});
 }catch{return reply({error:"Request failed"},400);}
});
