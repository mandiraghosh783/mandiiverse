// Private scheduled Mandiiverse sender. No web app deployment and no incoming doPost.
const SELLER_EMAIL="mandiiverse@gmail.com";
const STORE_NAME="Mandiiverse";
const WEBSITE="https://mandiraghosh783.github.io/mandiiverse/#review";
const SUPABASE_URL="https://ayuxqavpjcratehdycjp.supabase.co";
const SUPABASE_PUBLIC_KEY="sb_publishable_VrDtBwydmNFSHXT5XqPQFA_UhLsy51d";
function pollMandiiverseNotifications(){
  const lock=LockService.getScriptLock();
  if(!lock.tryLock(1000))return;
  try{
    const props=PropertiesService.getScriptProperties(),token=props.getProperty("POLL_TOKEN");
    if(!token||!/^[0-9a-f]{64}$/.test(token))throw new Error("Private worker is not configured");
    const jobs=workerRpc("claim_mandiiverse_mail",{p_limit:5},token);
    if(!Array.isArray(jobs))throw new Error("Unexpected claim response");
    let processed=0, failures=0;
    for(const job of jobs){
      let ok=false,counts={sent:0,skipped:0},error=null;
      try{counts=sendNotification(job.payload,props);ok=true;}catch(e){error=["quota","invalid_payload"].includes(e.message)?e.message:"send_failed";failures++;}
      const ack=workerRpc("finish_mandiiverse_mail",{p_job_id:job.job_id,p_lease_id:job.lease_id,p_ok:ok,p_sent:counts.sent,p_skipped:counts.skipped,p_error:error},token);
      if(ack!==true)throw new Error("Worker acknowledgement rejected");
      processed++;
    }
    console.log("Mandiiverse mail: "+processed+" jobs processed, "+failures+" retryable failures.");
  }finally{lock.releaseLock();}
}
function installMandiiversePolling(){
  if(!ScriptApp.getProjectTriggers().some(t=>t.getHandlerFunction()==="pollMandiiverseNotifications"))ScriptApp.newTrigger("pollMandiiverseNotifications").timeBased().everyMinutes(5).create();
  console.log("Private Mandiiverse worker scheduled every five minutes.");
}
function workerRpc(name,params,token){
  const resp=UrlFetchApp.fetch(SUPABASE_URL+"/rest/v1/rpc/"+name,{method:"post",contentType:"application/json",headers:{apikey:SUPABASE_PUBLIC_KEY},payload:JSON.stringify(Object.assign({},params,{p_token:token})),muteHttpExceptions:true,followRedirects:false});
  if(resp.getResponseCode()!==200)throw new Error("Private worker request failed (HTTP "+resp.getResponseCode()+")");
  return JSON.parse(resp.getContentText());
}
function sendNotification(data,props){
  if(!data||typeof data!=="object")throw new Error("invalid_payload");
  if(data.event==="delivery_test")return sendRecipients([
    {role:"seller",to:SELLER_EMAIL,subject:"Mandiiverse — seller email migration test",body:"This is a delivery test to your new business inbox. No real order or payment was created."},
    {role:"customer",to:SELLER_EMAIL,subject:"Mandiiverse — customer email migration test",body:"This is a customer-format delivery test. Replies go to mandiiverse@gmail.com. No real customer was emailed."}
  ],data.event_id,props);
    const order = data.order || {};
    const event = data.event;
    const subjects = {
      new_order:"Order initiated — payment pending",
      payment_submitted:"Payment proof submitted — verification needed",
      payment_rejected:"Payment proof rejected",paid:"Payment confirmed",
      making:"Your handmade creation is in progress",packed:"Order packed",
      shipped:"Order shipped",delivered:"Your little cutie has arrived! 💝",
      cancelled:"Order cancelled",review_invitation:"How's your little cutie doing? 💗",
      custom_enquiry:"New custom order enquiry",review_submitted:"New love note received"
    };
    if (!Object.prototype.hasOwnProperty.call(subjects,event) || typeof order.id !== "string" || !order.id || order.id.length>200) throw new Error("invalid_payload");
    const eventId = String(data.event_id || (order.id+":"+event));
    if(eventId.length>400) throw new Error("invalid_payload");
    const details = [
      (event==="custom_enquiry"?"Enquiry ID: ":event==="review_submitted"?"Review ID: ":"Order ID: ")+order.id,
      order.name?"Customer: "+order.name:"",order.items?"Items: "+order.items:"",
      order.total!=null?"Total: Rs. "+order.total:"","Status: "+subjects[event],
      order.tracking?"Tracking: "+order.tracking:"",order.rating!=null?"Rating: "+order.rating+"/5":""
    ].filter(Boolean).join("\n");
    const sellerMessages = {
      new_order:"A customer has completed checkout and reached the payment screen. Payment has not been verified.",
      payment_submitted:"The customer submitted payment details. Check the proof and your bank account in Seller Studio before confirming payment.",
      payment_rejected:"A payment proof was rejected. Watch for a new submission.",paid:"Payment has been manually confirmed.",
      making:"The order is now being made.",packed:"The order is packed.",shipped:"The order has been shipped.",
      delivered:"The order has been marked delivered.",cancelled:data.refund_confirmed===true?"The order was cancelled and a manual refund was recorded.":"The order was cancelled or expired.",
      review_invitation:"A review invitation is being sent to the customer.",custom_enquiry:"A customer has submitted a custom order enquiry. Open Seller Studio to see the full request.",review_submitted:"A customer has left a review. Open Seller Studio to see the full love note."
    };
    const recipients = [{role:"seller",to:SELLER_EMAIL, subject:STORE_NAME+" — "+subjects[event]+" ["+order.id+"]",body:sellerMessages[event]+"\n\n"+details+"\n\nOpen your Mandiiverse Seller Studio for more details."}];
    const customerEvents=["paid","making","packed","shipped","delivered","cancelled","review_invitation","payment_submitted","payment_rejected"];
    if (data.seller_only!==true && customerEvents.includes(event) && validEmail(order.email)) {
      if (event==="review_invitation") {
        const name=escapeHtml(order.name||"cutie"), id=escapeHtml(order.id);
        const body="Hi "+(order.name||"cutie")+"!\n\nWe hope your handmade treasure has reached you safely. We'd love to hear your feedback!\n\nVisit: "+WEBSITE+"\nOpen Track Order with your order ID and checkout email.\nOrder ID: "+order.id+"\n\nYou can leave a review and upload up to three photos.\n\nWith lots of love,\nMandii ♡";
        const htmlBody='<div style="background:#fff0f7;padding:24px;font-family:Arial,sans-serif;color:#68465b"><div style="max-width:560px;margin:auto;background:#fff;border:1px solid #efcddd;border-radius:24px;padding:30px"><div style="text-align:center"><div style="font-size:36px">🎀</div><h1 style="color:#b86b98;font-family:Georgia,serif;margin-bottom:6px">Mandiiverse</h1><p style="color:#a67b96;font-size:13px">A little piece of my world, made for yours.</p></div><hr style="border:0;border-top:1px solid #f1d7e5;margin:24px 0"><h2 style="color:#b86b98">How&#39;s your little cutie doing? ♡</h2><p>Hi '+name+'!</p><p style="line-height:1.8">We hope your handmade treasure has reached you safely and brought a little extra happiness into your day.</p><p style="line-height:1.8">I&#39;d love to know what you think! Your feedback means so much to my little handmade business.</p><div style="background:#fff3fa;border-radius:16px;padding:18px;margin:24px 0"><strong>Your order ID</strong><p style="overflow-wrap:anywhere">'+id+'</p><p>Visit our website, open Track Order, and enter your order ID and checkout email.</p></div><div style="text-align:center;margin:30px 0"><a href="'+WEBSITE+'" style="display:inline-block;background:#ce86af;color:#fff;padding:15px 24px;border-radius:30px;text-decoration:none;font-weight:bold">Leave a little love note ♡</a></div><p style="text-align:center;color:#9c728c">⭐ Share your experience · 📸 Upload photos of your cutie</p><p>Thank you for supporting handmade dreams.</p><p style="color:#b86b98;font-family:Georgia,serif;font-style:italic">With lots of love,<br>Mandii ♡</p><hr style="border:0;border-top:1px solid #f1d7e5;margin:24px 0"><p style="text-align:center"><a href="https://www.instagram.com/mandiiverse/" style="color:#b86b98">Follow @mandiiverse</a></p><p style="text-align:center;font-size:13px">Handmade with love in India 🇮🇳</p></div></div>';
        recipients.push({role:"customer",to:order.email,subject:subjects[event],body:body,htmlBody:htmlBody});
      } else {
        const message={payment_submitted:"We've received your payment details and will verify them manually. This is not yet a payment confirmation. Please do not pay again.",payment_rejected:"We couldn't verify your payment details. Please contact us or check your order on the website before attempting another payment."}[event]||"Here is an update on your order.";
        recipients.push({role:"customer",to:order.email,subject:STORE_NAME+" — "+subjects[event],body:"Hi "+(order.name||"there")+"!\n\n"+message+"\n\n"+details+"\n\nThank you for supporting our handmade business!\n\nWith love,\nMandii ♡"});
      }
    }
    return sendRecipients(recipients,eventId,props);
}
function sendRecipients(recipients,eventId,props){
  let sent=0,skipped=0;
  for(const recipient of recipients){
    const key="sent:"+eventId+":"+recipient.role;
    if(props.getProperty(key)){skipped++;continue;}
    if(MailApp.getRemainingDailyQuota()<1)throw new Error("quota");
    const mail={to:recipient.to,subject:recipient.subject,body:recipient.body,name:STORE_NAME,replyTo:SELLER_EMAIL};
    if(recipient.htmlBody)mail.htmlBody=recipient.htmlBody;
    MailApp.sendEmail(mail);
    props.setProperty(key,new Date().toISOString());sent++;
  }
  return {sent:sent,skipped:skipped};
}
function validEmail(value){return typeof value==="string" && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);}
function escapeHtml(value){return String(value||"").replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;").replace(/'/g,"&#39;");}
