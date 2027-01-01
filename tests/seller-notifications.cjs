const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const props = new Map([['NOTIFICATION_SECRET','test-token'],['SELLER_EMAIL','seller@example.test']]);
const sent = [];
let quota = 100;
let locked = false;
const sandbox = {
  console: {error() {}},
  LockService: {getScriptLock:()=>({waitLock(){locked=true},hasLock:()=>locked,releaseLock(){locked=false}})},
  PropertiesService: {getScriptProperties:()=>({getProperty:k=>props.get(k),setProperty:(k,v)=>props.set(k,v)})},
  MailApp: {getRemainingDailyQuota:()=>quota,sendEmail:m=>{sent.push(m);quota--}},
  ContentService:{MimeType:{JSON:'json'},createTextOutput:content=>({setMimeType:()=>JSON.parse(content)})}
};
vm.createContext(sandbox);
vm.runInContext(fs.readFileSync(path.join(__dirname,'../apps-script-notifications.gs'),'utf8'),sandbox);
const call = (ev,id='MV-test',extra={}) => sandbox.doPost({postData:{contents:JSON.stringify({
  secret:'test-token',event:ev,order:{id,name:'<Test>',items:'Bunny',total:100,email:'buyer@example.test'},...extra
})}});
assert.equal(call('new_order').sent,1);
assert.equal(sent.at(-1).to,'seller@example.test');
assert.equal(call('new_order').skipped,1);
assert.equal(call('payment_submitted').sent,2);
assert.match(sent.at(-1).body,/not yet a payment confirmation/);
assert.equal(call('payment_submitted').sent,0);
assert.equal(call('payment_rejected','MV-test',{event_id:'MV-test:payment_rejected:first'}).sent,2);
assert.equal(call('payment_submitted','MV-test',{event_id:'MV-test:payment_submitted:retry'}).sent,2);
assert.equal(call('payment_submitted','MV-test',{event_id:'MV-test:payment_submitted:retry'}).skipped,2);
for(const ev of ['paid','making','packed','shipped','delivered','review_invitation']){
  const before=sent.length;
  assert.equal(call(ev).sent,2);
  assert.equal(sent[before].to,'seller@example.test');
  assert.equal(sent[before+1].to,'buyer@example.test');
}
assert.match(sent.at(-1).htmlBody,/&lt;Test&gt;/);
assert.match(sent.at(-1).htmlBody,/Mandii ♡/);
assert.equal(call('cancelled','MV-unpaid',{seller_only:true}).sent,1);
assert.equal(call('cancelled','MV-refunded',{refund_confirmed:true}).sent,2);
assert.match(sent.at(-2).body,/manual refund/);
assert.equal(call('custom_enquiry','Custom-1').sent,1);
assert.equal(call('review_submitted','Review-1').sent,1);
assert.equal(call('review_submitted','Review-2').sent,1);
assert.equal(call('paid','MV-malicious',{secret:'bad'}).success,false);
assert.equal(call('unknown','MV-malicious').success,false);
assert.equal(call('paid','MV-invalid-email',{order:{id:'MV-invalid-email',email:'invalid'}}).sent,1);
// Simulate a partial delivery: retry only the unsent role when quota returns.
quota=1;
assert.equal(call('paid','MV-quota').success,false);
quota=20;
assert.equal(call('paid','MV-quota').sent,1);
assert.equal(call('paid','MV-quota').skipped,2);
assert.equal(locked,false);
console.log('All seller notification tests passed (mock mail, no real customer messages).');
