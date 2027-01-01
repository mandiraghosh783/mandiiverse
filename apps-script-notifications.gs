/*
 * Mandiiverse notification web app.
 * Keep NOTIFICATION_SECRET, SELLER_EMAIL and STORE_NAME in Script Properties.
 * Deploy a new version of the existing web app (same URL).
 */
function doPost(e) {
  const lock = LockService.getScriptLock();
  try {
    const props = PropertiesService.getScriptProperties();
    const data = JSON.parse(e.postData.contents);
    const secret = props.getProperty("NOTIFICATION_SECRET");
    const sellerEmail = String(props.getProperty("SELLER_EMAIL") || "").trim();
    const store = props.getProperty("STORE_NAME") || "Mandiiverse";
    const website = "https://mandiraghosh783.github.io/mandiiverse/#review";
    if (!secret || data.secret !== secret) {
      return response({ success: false, error: "Unauthorized" });
    }
    if (!validEmail(sellerEmail)) {
      throw new Error("SELLER_EMAIL is missing or invalid");
    }

    const order = data.order || {};
    const event = data.event;
    const subjects = {
      new_order: "Order initiated — payment pending",
      payment_submitted: "Payment proof submitted — verification needed",
      payment_rejected: "Payment proof rejected",
      paid: "Payment confirmed",
      making: "Your handmade creation is in progress",
      packed: "Order packed",
      shipped: "Order shipped",
      delivered: "Your little cutie has arrived! 💝",
      cancelled: "Order cancelled",
      review_invitation: "How's your little cutie doing? 💗",
      custom_enquiry: "New custom order enquiry",
      review_submitted: "New love note received"
    };
    if (!Object.prototype.hasOwnProperty.call(subjects, event) || !order.id) {
      return response({ success: false, error: "Invalid event" });
    }
    lock.waitLock(20000);

    // Supabase supplies a stable queue ID for each event, including resubmissions.
    // The fallback preserves existing deduplication keys for older queued events.
    const eventId = String(data.event_id || (order.id + ":" + event));
    const details = [
      (event === "custom_enquiry" ? "Enquiry ID: " :
        event === "review_submitted" ? "Review ID: " : "Order ID: ") + order.id,
      order.name ? "Customer: " + order.name : "",
      order.items ? "Items: " + order.items : "",
      order.total != null ? "Total: Rs. " + order.total : "",
      "Status: " + subjects[event],
      order.tracking ? "Tracking: " + order.tracking : "",
      order.rating != null ? "Rating: " + order.rating + "/5" : ""
    ].filter(Boolean).join("\n");

    const sellerMessages = {
      new_order: "A customer has completed checkout and reached the payment screen. Payment has not been verified.",
      payment_submitted: "The customer submitted payment details. Check the proof and your bank account in Seller Studio before confirming payment.",
      payment_rejected: "A payment proof was rejected. Watch for a new submission.",
      paid: "Payment has been manually confirmed.",
      making: "The order is now being made.",
      packed: "The order is packed.",
      shipped: "The order has been shipped.",
      delivered: "The order has been marked delivered.",
      cancelled: data.refund_confirmed === true ? "The order was cancelled and a manual refund was recorded." : "The order was cancelled or expired.",
      review_invitation: "A review invitation is being sent to the customer.",
      custom_enquiry: "A customer has submitted a custom order enquiry. Open Seller Studio to see the full request.",
      review_submitted: "A customer has left a review. Open Seller Studio to see the full love note."
    };

    // Every supported event has its own seller notification.
    const recipients = [{
      role: "seller",
      to: sellerEmail,
      subject: store + " — " + subjects[event] + " [" + order.id + "]",
      body: sellerMessages[event] + "\n\n" + details +
        "\n\nOpen your Mandiiverse Seller Studio for more details."
    }];

    // A pending checkout, unpaid cancellation, custom enquiry and incoming review
    // are seller-only. Payment submission acknowledges proof, not actual payment.
    const customerEvents = [
      "paid", "making", "packed", "shipped", "delivered", "cancelled",
      "review_invitation", "payment_submitted", "payment_rejected"
    ];
    if (data.seller_only !== true && customerEvents.includes(event) && validEmail(order.email)) {
      if (event === "review_invitation") {
        const customerName = escapeHtml(order.name || "cutie");
        const orderId = escapeHtml(order.id);
        recipients.push({
          role: "customer",
          to: order.email,
          subject: "How's your little cutie doing? 💗",
          body:
            "Hi " + (order.name || "cutie") + "!\n\n" +
            "We hope your handmade treasure has reached you safely.\n\n" +
            "We would love to hear your feedback!\n\n" +
            "Visit: " + website + "\n" +
            "Open Track Order and enter your order ID and checkout email.\n\n" +
            "Order ID: " + order.id + "\n\n" +
            "You can leave a review and upload up to three photos.\n\n" +
            "With lots of love,\nMandii\nMandiiverse",
          htmlBody: `
            <div style="background:#fff0f7;padding:24px;font-family:Arial,sans-serif;color:#68465b;">
              <div style="max-width:560px;margin:auto;background:#ffffff;border:1px solid #efcddd;border-radius:24px;padding:30px;">
                <div style="text-align:center;">
                  <div style="font-size:36px;">🎀</div>
                  <h1 style="color:#b86b98;font-family:Georgia,serif;margin-bottom:6px;">Mandiiverse</h1>
                  <p style="color:#a67b96;font-size:13px;">A little piece of my world, made for yours.</p>
                </div>
                <hr style="border:0;border-top:1px solid #f1d7e5;margin:24px 0;">
                <h2 style="color:#b86b98;">How's your little cutie doing? ♡</h2>
                <p>Hi ${customerName}!</p>
                <p style="line-height:1.8;">We hope your handmade treasure has reached you safely and brought a little extra happiness into your day.</p>
                <p style="line-height:1.8;">I'd love to know what you think! Your feedback means so much to my little handmade business.</p>
                <div style="background:#fff3fa;border-radius:16px;padding:18px;margin:24px 0;">
                  <strong>Your order ID</strong>
                  <p style="overflow-wrap:anywhere;">${orderId}</p>
                  <p style="font-size:14px;">Visit our website, open Track Order, and enter your order ID and checkout email.</p>
                </div>
                <div style="text-align:center;margin:30px 0;">
                  <a href="${website}" style="display:inline-block;background:#ce86af;color:#ffffff;padding:15px 24px;border-radius:30px;text-decoration:none;font-weight:bold;">Leave a little love note ♡</a>
                </div>
                <p style="text-align:center;color:#9c728c;">⭐ Share your experience<br>📸 Upload photos of your cutie</p>
                <p style="line-height:1.8;">Thank you for supporting handmade dreams.</p>
                <p style="color:#b86b98;font-family:Georgia,serif;font-style:italic;">With lots of love,<br>Mandii ♡</p>
                <hr style="border:0;border-top:1px solid #f1d7e5;margin:24px 0;">
                <div style="text-align:center;font-size:13px;">
                  <a href="https://www.instagram.com/mandiiverse/" style="color:#b86b98;">Follow our little universe @mandiiverse</a>
                  <p>Handmade with love in India 🇮🇳</p>
                </div>
              </div>
            </div>`
        });
      } else {
        const message = {
          payment_submitted: "We've received your payment details and will verify them manually. This is not yet a payment confirmation. Please do not pay again.",
          payment_rejected: "We couldn't verify your payment details. Please contact us or check your order on the website before attempting another payment."
        }[event] || "Here is an update on your order.";
        recipients.push({
          role: "customer",
          to: order.email,
          subject: store + " — " + subjects[event],
          body: "Hi " + (order.name || "there") + "!\n\n" + message +
            "\n\n" + details + "\n\nThank you for supporting our handmade business!" +
            "\n\nWith love,\nMandii ♡"
        });
      }
    }

    let sent = 0;
    let skipped = 0;
    for (const recipient of recipients) {
      const key = "sent:" + eventId + ":" + recipient.role;
      if (props.getProperty(key)) {
        skipped++;
        continue;
      }
      if (MailApp.getRemainingDailyQuota() < 1) {
        throw new Error("Daily email quota exhausted");
      }
      const mail = {
        to: recipient.to,
        subject: recipient.subject,
        body: recipient.body,
        name: store,
        replyTo: sellerEmail
      };
      if (recipient.htmlBody) mail.htmlBody = recipient.htmlBody;
      MailApp.sendEmail(mail);
      props.setProperty(key, new Date().toISOString());
      sent++;
    }
    return response({ success: true, sent: sent, skipped: skipped });
  } catch (error) {
    console.error("Notification failed:", error.message);
    return response({ success: false, error: "Notification failed" });
  } finally {
    if (lock.hasLock()) lock.releaseLock();
  }
}
function validEmail(value) {
  return typeof value === "string" && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}
function escapeHtml(value) {
  return String(value || "")
    .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}
function response(data) {
  return ContentService.createTextOutput(JSON.stringify(data))
    .setMimeType(ContentService.MimeType.JSON);
}
