const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
const html=fs.readFileSync(__dirname+"/../index.html","utf8");
const scripts=[...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)].map(m=>m[1]).filter(s=>s.trim());
scripts.forEach(s=>new vm.Script(s));
const main=scripts.find(s=>s.includes("async function submitPaymentProof("));
const flow=main.slice(main.indexOf("    let mvPaymentProofBusy="),main.indexOf("    let submittingOrder = false;"));
assert.ok(main.includes('protectedStoreRequest("payment_proof"'));
assert.ok(!html.includes('id="payment-utr"'));
assert.ok(html.includes('id="payment-screenshot"'));
assert.ok(html.includes('id="mv-bank-reference"'));
const elements=new Map();
function el(id){
  if(!elements.has(id)){
    const classes=new Set();
    elements.set(id,{id,textContent:"",value:"",files:[],checked:false,disabled:false,hidden:false,open:false,
      classList:{add(...a){a.forEach(x=>classes.add(x))},remove(...a){a.forEach(x=>classes.delete(x))},contains(x){return classes.has(x)},toggle(x,force){if(force)classes.add(x);else classes.delete(x)}},
      reset(){},removeAttribute(){},addEventListener(){},showModal(){this.open=true},close(){this.open=false},querySelectorAll(){return [el("seller-submit"),el("seller-reject")]},});
  }return elements.get(id);
}
let rpcCalls=[],response={data:"submitted"};
const ctx=vm.createContext({console,document:{getElementById:el},pendingPayment:{id:"TEST_ORDER",email:"preview@example.invalid"},sellerUnlocked:true,
  orders:[{id:"TEST_ORDER",status:"Pending Payment",payment_proof_at:"2026-12-31",total:599,name:"Preview"}],
  sb:{rpc:async(name,args)=>{rpcCalls.push([name,args]);return name==="get_store_payment_proof"?{data:"/9j/2Q=="}:{data:null};}},
  protectedStoreRequest:async(name,args)=>{rpcCalls.push([name,args]);return response;},showToast:()=>{},syncFromPostgres:async()=>{},loadBusiness:async()=>{},loadStaleOrders:async()=>{},confirm:()=>true,
});
vm.runInContext(flow,ctx);
vm.runInContext('mvPreparePaymentScreenshot=async()=>"/9j/2Q=="',ctx);
(async()=>{
  el("payment-screenshot").files=[{type:"image/png",size:100}];
  vm.runInContext("mvResetPaymentProof()",ctx);
  assert.equal(el("payment-proof-form").classList.contains("hidden"),false);
  assert.equal(el("payment-pay-controls").classList.contains("hidden"),false);
  el("payment-screenshot").files=[{type:"image/png",size:100}];
  await vm.runInContext('submitPaymentProof({preventDefault(){},currentTarget:document.getElementById("payment-proof-form")})',ctx);
  assert.equal(rpcCalls[0][0],"payment_proof");
  assert.equal(rpcCalls[0][1].p_id,"TEST_ORDER");
  assert.equal(el("payment-proof-form").classList.contains("hidden"),true);
  assert.equal(el("payment-pay-controls").classList.contains("hidden"),true);
  assert.match(el("payment-result").textContent,/do not pay again/i);
  assert.ok(!rpcCalls.some(([n])=>n==="manage_store_order"||n==="verify_store_payment_proof"));
  response={error:new Error("offline")};
  vm.runInContext("mvResetPaymentProof()",ctx);
  el("payment-screenshot").files=[{type:"image/png",size:100}];
  await vm.runInContext('submitPaymentProof({preventDefault(){},currentTarget:document.getElementById("payment-proof-form")})',ctx);
  assert.equal(el("payment-proof-form").classList.contains("hidden"),false);
  assert.match(el("payment-result").textContent,/could not confirm.*do not pay again/i);
  vm.runInContext("mvResetPaymentProof(false,true)",ctx);
  assert.equal(el("payment-pay-controls").classList.contains("hidden"),true);
  assert.equal(el("payment-proof-form").classList.contains("hidden"),false);
  vm.runInContext("mvResetPaymentProof(true,false)",ctx);
  assert.equal(el("payment-proof-form").classList.contains("hidden"),true);
  await vm.runInContext('mvOpenSellerProof("TEST_ORDER")',ctx);
  assert.equal(rpcCalls.at(-1)[0],"get_store_payment_proof");
  assert.equal(el("mv-proof-dialog").open,true);
  assert.match(el("mv-proof-image").src,/^data:image\/jpeg;base64,/);
  el("mv-bank-reference").value="123456789012";
  el("mv-bank-confirm").checked=false;
  let count=rpcCalls.length;
  await vm.runInContext('mvVerifySellerProof({preventDefault(){},currentTarget:document.getElementById("mv-proof-verify-form")})',ctx);
  assert.equal(rpcCalls.length,count);
  el("mv-bank-confirm").checked=true;
  await vm.runInContext('mvVerifySellerProof({preventDefault(){},currentTarget:document.getElementById("mv-proof-verify-form")})',ctx);
  assert.equal(rpcCalls.at(-1)[0],"verify_store_payment_proof");
  assert.equal(rpcCalls.at(-1)[1].p_reference,"123456789012");
  assert.equal(el("mv-proof-dialog").open,false);
  ctx.sellerUnlocked=false;count=rpcCalls.length;
  await vm.runInContext('mvOpenSellerProof("TEST_ORDER")',ctx);
  assert.equal(rpcCalls.length,count);
  console.log("PASS: UI script syntax, screenshot-only customer entry, success, failure, retry/rejection, no auto-paid, seller lookup and explicit bank confirmation.");
})().catch(e=>{console.error(e);process.exitCode=1});
