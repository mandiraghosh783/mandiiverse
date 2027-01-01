import { createClient } from "npm:@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"https://mandiraghosh783.github.io","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
Deno.serve(async req=>{
 const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
 if(req.method==="OPTIONS")return new Response(null,{headers:cors});
 if(req.method!=="POST")return reply({error:"Method not allowed"},405);
 try{
 const {token,operation,args}=await req.json();
 const allowed:Record<string,string>={checkout:"place_store_order_v3",review:"submit_store_review",enquiry:"submit_custom_enquiry"};
 if(!Object.hasOwn(allowed,operation)||typeof token!=="string"||token.length>2048||!args||typeof args!=="object")return reply({error:"Invalid request"},400);
 const secret=Deno.env.get("TURNSTILE_SECRET_KEY");
 if(!secret)return reply({error:"Verification unavailable"},503);
 const verification=await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify",{method:"POST",body:new URLSearchParams({secret,response:token})});
 const result=await verification.json();
 if(!result.success||result.hostname!=="mandiraghosh783.github.io"||result.action!==operation)return reply({error:"CAPTCHA verification failed"},403);
 const db=createClient(Deno.env.get("SUPABASE_URL")!,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,{auth:{persistSession:false}});
 const {data,error}=await db.rpc(operation==='review' && Object.hasOwn(args,'p_source') ? 'submit_open_store_review' : allowed[operation],args);
 if(error){console.error("Store RPC failed",operation,error.code);return reply({error:"Request could not be completed"},400);}
 return reply({data});
 }catch{return reply({error:"Request failed"},400);}
});
