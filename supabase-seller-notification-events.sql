-- Apply only AFTER deploying apps-script-notifications.gs to the existing web app.
-- No order, inventory, payment or customer data is changed by this migration.
begin;

create or replace function public.queue_seller_store_event(
  p_id text, p_event_key text, p_event text, p_order jsonb,
  p_seller_only boolean default false, p_refund_confirmed boolean default false
)
returns void language plpgsql set search_path='' as $$
declare qid bigint;
begin
  insert into public.store_notification_queue(order_id,event_name,payload)
  values (p_id,p_event_key,jsonb_build_object(
    'event',p_event, 'order',p_order, 'seller_only',p_seller_only,
    'refund_confirmed',p_refund_confirmed,'notification_version',2))
  on conflict(order_id,event_name) do nothing returning id into qid;
  if qid is not null then
    begin
      perform public.dispatch_store_notification(qid);
    exception when others then
      raise warning 'Notification dispatch failed; queued for review';
    end;
  end if;
end $$;
revoke all on function public.queue_seller_store_event(text,text,text,jsonb,boolean,boolean) from public, anon, authenticated;

-- Existing privileged function is used only as an internal trigger.
create or replace function public.notify_store_order()
returns trigger language plpgsql security definer set search_path='' as $$
declare ev text; event_key text; seller_only boolean:=false; refund_confirmed boolean:=false;
begin
  if TG_OP='INSERT' then
    if lower(new.status)='pending payment' then
      ev:='new_order';
      seller_only:=true;
    end if;
  elsif new.status is distinct from old.status then
    ev:=case lower(new.status)
      when 'paid' then 'paid' when 'making' then 'making'
      when 'packed' then 'packed' when 'shipped' then 'shipped'
      when 'delivered' then 'delivered' when 'cancelled' then 'cancelled'
    end;
    if ev='cancelled' then
      seller_only:=lower(old.status)='pending payment';
      refund_confirmed:=new.refunded_at is not null;
    end if;
  elsif lower(new.status)='pending payment' then
    if new.payment_rejected_at is distinct from old.payment_rejected_at
      and new.payment_rejected_at is not null then
      ev:='payment_rejected';
      event_key:=ev||':'||md5(new.payment_rejected_at::text);
    elsif new.payment_reference is distinct from old.payment_reference
      and nullif(btrim(new.payment_reference),'') is not null then
      ev:='payment_submitted';
      -- First submission has one stable key. Each retry after manual rejection
      -- has its own non-sensitive key; reloading / submitting twice is deduped.
      if old.payment_rejected_at is not null then
        event_key:=ev||':'||md5(old.payment_rejected_at::text);
      end if;
    end if;
  end if;
  if ev is null then return new; end if;
  perform public.queue_seller_store_event(
    new.id,coalesce(event_key,ev),ev,jsonb_build_object(
      'id',new.id,'name',new.name,'items',new.items,'total',new.total,
      'tracking',new.tracking,'email',case when seller_only then null else new.email end
    ),seller_only,refund_confirmed);
  return new;
end $$;
revoke all on function public.notify_store_order() from public,anon,authenticated;

drop trigger if exists mandiiverse_order_notification on public.orders;
create trigger mandiiverse_order_notification
after insert or update of status,payment_reference,payment_rejected_at on public.orders
for each row execute function public.notify_store_order();

-- A saved custom enquiry is the event, not clicking/opening the form.
create or replace function public.notify_store_custom_enquiry()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform public.queue_seller_store_event(
    'custom:'||new.id::text,'custom_enquiry','custom_enquiry',
    jsonb_build_object('id','Custom-'||new.id::text,'name',new.customer_name),
    true,false);
  return new;
end $$;
revoke all on function public.notify_store_custom_enquiry() from public,anon,authenticated;
drop trigger if exists mandiiverse_custom_enquiry_notification on public.store_custom_requests;
create trigger mandiiverse_custom_enquiry_notification after insert on public.store_custom_requests
for each row execute function public.notify_store_custom_enquiry();

-- A saved review is distinct even when multiple reviews have the same order.
create or replace function public.notify_store_review()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform public.queue_seller_store_event(
    'review:'||new.id::text,'review_submitted','review_submitted',
    jsonb_build_object('id','Review-'||new.id::text,'name',new.display_name,
       'items',coalesce(new.purchased_item,new.product_id),'rating',new.rating),
    true,false);
  return new;
end $$;
revoke all on function public.notify_store_review() from public,anon,authenticated;
drop trigger if exists mandiiverse_review_notification on public.store_reviews;
create trigger mandiiverse_review_notification after insert on public.store_reviews
for each row execute function public.notify_store_review();

-- Preserve the existing capped retry job. Apps Script reports failures as JSON
-- even with an HTTP 200, so recognize those errors instead of silently losing mail.
-- Restrict new missing-response retries to new events (not historical rows whose
-- pg_net response may already have expired).
create or replace function public.retry_pending_store_notifications()
returns void language plpgsql security definer set search_path='' as $$
declare q record;
begin
  for q in
    select n.id from public.store_notification_queue n
    left join net._http_response r on r.id=n.request_id
    where n.attempts<5
      and (n.last_attempt is null or n.last_attempt<now()-interval '15 minutes')
      and (
        n.request_id is null or r.timed_out is true or r.error_msg is not null
        or r.status_code in (408,429) or r.status_code>=500
        or (n.payload->>'notification_version'='2' and r.status_code=200 and r.content ~ '"success"[[:space:]]*:[[:space:]]*false')
        or (r.id is null and n.payload->>'notification_version'='2'
            and n.created_at>now()-interval '24 hours')
      )
    order by n.created_at limit 20
  loop
    begin
      perform public.dispatch_store_notification(q.id);
    exception when others then
      raise warning 'Notification retry dispatch failed';
    end;
  end loop;
end $$;
revoke all on function public.retry_pending_store_notifications() from public,anon,authenticated;

commit;
