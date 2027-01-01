const {strict:assert}=require('node:assert');
const fs=require('node:fs'),vm=require('node:vm'),crypto=require('node:crypto');
const html=fs.readFileSync(__dirname+'/../index.html','utf8');
const scripts=[...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)].map(m=>m[1]).filter(x=>x.trim());
scripts.forEach(s=>new vm.Script(s));
const script=scripts.find(s=>s.includes('function mvAnalyticsReportHtml'));
const analytics=script.slice(script.indexOf('    // Anonymous daily visitor analytics'),script.indexOf('    // Init'));
const archive=script.slice(script.indexOf('    let mvSellerOrderGroup='),script.indexOf('    function renderSellerOrders()'));
const calls=[],store=new Map(),elements=new Map();
const el=id=>{if(!elements.has(id))elements.set(id,{value:'30',textContent:'',innerHTML:''});return elements.get(id)};
let response={data:null},fail=false;
const ctx=vm.createContext({console,Intl,Date,crypto,Map,Set,Number,location:{hostname:'mandiraghosh783.github.io',pathname:'/mandiiverse/'},
 navigator:{doNotTrack:'0'},window:{},document:{visibilityState:'visible',getElementById:el},
 localStorage:{getItem:k=>store.get(k)||null,setItem:(k,v)=>store.set(k,v),removeItem:k=>store.delete(k)},
 sb:{rpc:async(name,args)=>{calls.push({name,args});if(fail)throw Error('offline');return response;}},
 sellerUnlocked:false,escapeHtml:x=>String(x??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;'),
 clearTimeout,renderSellerOrders(){}});
vm.runInContext(analytics+'\n'+archive,ctx);
const run=s=>vm.runInContext(s,ctx);
(async()=>{
  const old={id:'old',status:'Pending Payment',inventory_items:null,created_at:new Date(Date.now()-2*864e5).toISOString()};
  ctx.old=old;
  assert.equal(run('mvOrderGroup(old)'),'legacy');
  assert.equal(run('mvOrderGroup({...old,payment_proof_at:"received"})'),'active');
  assert.equal(run('mvOrderGroup({...old,payment_reference:"123456789012"})'),'active');
  assert.equal(run('mvOrderGroup({...old,paid_at:"paid",status:"Making"})'),'active');
  assert.equal(run('mvOrderGroup({...old,inventory_items:[]})'),'active');
  assert.equal(run('mvOrderGroup({...old,created_at:new Date().toISOString()})'),'active');
  assert.equal(run('mvFilteredOrders([old,{...old,id:"real",inventory_items:[]}],"active","").length'),1);
  assert.equal(run('mvFilteredOrders([old],"legacy","old").length'),1);
  await run('mvAnalyticsRecord("visit")');
  await run('mvAnalyticsRecord("visit")');
  assert.equal(calls.length,1);
  await run('mvAnalyticsRecord("product","p1")');
  await run('mvAnalyticsRecord("product","p1")');
  assert.equal(calls.length,2);
  assert.equal(calls[0].args.p_visitor,calls[1].args.p_visitor);
  await run('mvAnalyticsRecord("checkout_opened")');
  await run('mvAnalyticsRecord("order_created")');
  assert.equal(calls.length,4);
  assert.deepEqual(Object.keys(calls[0].args).sort(),['p_event','p_product_id','p_visitor']);
  ctx.navigator.globalPrivacyControl=true;
  await run('mvAnalyticsRecord("product","p2")');
  assert.equal(calls.length,4);
  ctx.navigator.globalPrivacyControl=false;ctx.sellerUnlocked=true;
  await run('mvAnalyticsRecord("product","p2")');
  assert.equal(calls.length,4);
  ctx.sellerUnlocked=false;ctx.location.hostname='localhost';
  await run('mvAnalyticsRecord("product","p2")');
  assert.equal(calls.length,4);
  ctx.location.hostname='mandiraghosh783.github.io';fail=true;
  await run('mvAnalyticsRecord("product","p2")');
  assert.equal(calls.length,5);
  fail=false;await run('mvAnalyticsRecord("product","p2")');
  assert.equal(calls.length,6);
  ctx.report={started_at:'2027-01-01T00:00:00Z',from:'2027-01-01',to:'2027-01-01',visits:10,checkout_visits:4,unfinished_checkout_visits:2,orders:2,paid:1,unpaid_abandoned:1,checkout_conversion:50,visitor_conversion:10,daily:[{day:'2027-01-01',visits:10,orders:2,paid:1,unfinished:2,unpaid:1,checkout_visits:4}],top_products:[{name:'<script>bad</script>',views:4}]};
  const rendered=run('mvAnalyticsReportHtml(report)');
  assert.match(rendered,/50.0%/);assert.match(rendered,/Most-viewed products/);assert.match(rendered,/&lt;script&gt;/);assert.ok(!rendered.includes('<script>'));
  assert.match(run('mvAnalyticsReportHtml({started_at:null})'),/no historical visitor data/);
  response={data:ctx.report};
  ctx.sellerUnlocked=true;await run('mvLoadAnalytics()');
  assert.match(el('mv-analytics-report').innerHTML,/Daily visitors/);
  assert.equal(calls.at(-1).name,'store_analytics_summary');
  console.log('PASS: legacy archive safety, privacy controls, visitor/product deduplication, checkout events, network isolation, seller report, HTML escaping and zero-data state.');
})().catch(e=>{console.error(e);process.exitCode=1});
