const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");
const code = fs.readFileSync(path.join(__dirname,"../supabase/functions/store-payment-proof/index.ts"),"utf8")
  .replace(/^import .*;\n/m,"")
  .replace("body:unknown","body")
  .replace("chunks:Uint8Array[]","chunks")
  .replaceAll('Deno.env.get("SUPABASE_URL")!','Deno.env.get("SUPABASE_URL")')
  .replaceAll('Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!','Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")');
let handler,calls=[],verification={success:true,hostname:"mandiraghosh783.github.io",action:"payment_proof"},dbError=null;
vm.runInNewContext(code,{
 Deno:{serve:f=>handler=f,env:{get:()=>"TEST_VALUE"}},
 createClient:()=>({rpc:async(name,args)=>{calls.push({name,args});return {data:"submitted",error:dbError}}}),
 fetch:async()=>({json:async()=>verification}),
 Request,Response,TextDecoder,Uint8Array,URLSearchParams,console:{error(){}}
});
const good={token:"test-token",operation:"payment_proof",args:{p_id:"TEST",p_email:"test@example.invalid",p_image:"A".repeat(180)}};
const call=body=>handler(new Request("https://example.invalid",{method:"POST",body:JSON.stringify(body)}));
(async()=>{
 let r=await call(good);assert.equal(r.status,200);assert.equal((await r.json()).data,"submitted");
 assert.equal(calls[0].name,"submit_store_payment_proof");
 assert.equal((await call({...good,operation:"review"})).status,400);
 assert.equal((await call({...good,args:{...good.args,p_id:""}})).status,400);
 assert.equal((await call({...good,args:{...good.args,role:"seller"}})).status,400);
 assert.equal((await call({...good,args:{...good.args,p_image:"A".repeat(1_200_000)}})).status,413);
 verification={success:true,hostname:"other.example.invalid",action:"payment_proof"};
 assert.equal((await call(good)).status,403);
 verification={success:true,hostname:"mandiraghosh783.github.io",action:"checkout"};
 assert.equal((await call(good)).status,403);
 verification={success:true,hostname:"mandiraghosh783.github.io",action:"payment_proof"};
 dbError={code:"TEST"};
 assert.equal((await call(good)).status,400);
 assert.equal(calls.length,2);
 const html=fs.readFileSync(path.join(__dirname,"../index.html"),"utf8");
 const oldEdge=fs.readFileSync(path.join(__dirname,"../supabase/functions/store-verify/index.ts"),"utf8");
 assert.ok(html.includes('operation==="payment_proof"?"store-payment-proof":"store-verify"'));
 assert.ok(oldEdge.includes("submit_open_store_review"));
 assert.ok(html.includes('p_item:f.elements.namedItem("item").value'));
 assert.ok(!html.includes("Reviews appear after moderation."));
 console.log("PASS: isolated payment-proof endpoint, payload limits, CAPTCHA action/hostname, error handling, existing reviews retained.");
})().catch(e=>{console.error(e);process.exitCode=1});
