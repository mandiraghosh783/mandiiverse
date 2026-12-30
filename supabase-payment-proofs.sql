-- Apply only after inspecting the current Supabase schema/functions.
-- Compatible with legacy UTR payments; no existing orders are rewritten.
begin;

alter table public.orders add column if not exists payment_proof_at timestamptz;
create table if not exists public.store_payment_proofs (
  order_id text primary key references public.orders(id) on delete cascade,
  image_jpeg bytea not null check (octet_length(image_jpeg) between 128 and 750000),
  submitted_at timestamptz not null default now()
);
alter table public.store_payment_proofs enable row level security;
revoke all on table public.store_payment_proofs from public, anon, authenticated;
-- No public bucket, storage URL or table read access; only the seller RPC below.

create or replace function public.submit_store_payment_proof(p_id text,p_email text,p_image text)
returns text language plpgsql security definer set search_path='' as $$
declare o public.orders%rowtype; img bytea; qid bigint;
begin
  if p_id is null or length(p_id)>80 or p_email is null or length(p_email)>254
    or p_image is null or length(p_image) not between 172 and 1000000
    or p_image !~ '^[A-Za-z0-9+/]+={0,2}$'
  then raise exception 'Invalid payment proof'; end if;

  select * into o from public.orders
   where id=p_id and lower(trim(email))=lower(trim(p_email))
     and status='Pending Payment' and method='UPI' for update;
  if not found then raise exception 'No matching pending UPI order'; end if;
  if o.payment_reference is not null or o.payment_proof_at is not null then
    return 'already_submitted';
  end if;

  img:=decode(p_image,'base64');
  if octet_length(img) not between 128 and 750000
    or substring(img from 1 for 3)<>decode('ffd8ff','hex')
    or substring(img from octet_length(img)-1 for 2)<>decode('ffd9','hex')
  then raise exception 'Invalid JPEG payment proof'; end if;

  insert into public.store_payment_proofs(order_id,image_jpeg) values(o.id,img);
  update public.orders set payment_proof_at=now(),payment_rejected_at=null,
    ref='Payment screenshot submitted' where id=o.id;

  -- Existing notification channel, containing only order metadata, NEVER the image.
  insert into public.store_notification_queue(order_id,event_name,payload)
  values(o.id,'payment_submitted',jsonb_build_object('event','payment_submitted','order',
    jsonb_build_object('id',o.id,'name',o.name,'items',o.items,'total',o.total,
      'tracking',o.tracking,'email',o.email,'payment_reference','Screenshot submitted; check Seller Studio')))
  on conflict(order_id,event_name) do nothing returning id into qid;
  if qid is not null then
    begin perform public.dispatch_store_notification(qid);
    exception when others then raise warning 'Payment proof notification queued'; end;
  end if;
  return 'submitted';
end $$;
revoke all on function public.submit_store_payment_proof(text,text,text) from public,anon,authenticated;
grant execute on function public.submit_store_payment_proof(text,text,text) to service_role;

create or replace function public.get_store_payment_proof(p_id text)
returns text language plpgsql security definer set search_path='' as $$
declare result text;
begin
  if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
  select replace(encode(p.image_jpeg,'base64'),E'\n','') into result
  from public.store_payment_proofs p where p.order_id=p_id;
  if not found then raise exception 'No payment screenshot'; end if;
  return result;
end $$;
revoke all on function public.get_store_payment_proof(text) from public,anon,authenticated;
grant execute on function public.get_store_payment_proof(text) to authenticated;

create or replace function public.verify_store_payment_proof(p_id text,p_reference text)
returns void language plpgsql security definer set search_path='' as $$
declare o public.orders%rowtype;
begin
  if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
  if p_reference is null or p_reference !~ '^[0-9]{12}$' then
    raise exception 'Enter the actual 12-digit bank reference';
  end if;
  select * into o from public.orders where id=p_id and status='Pending Payment'
    and method='UPI' for update;
  if not found or o.payment_proof_at is null or o.payment_reference is not null
    or not exists(select 1 from public.store_payment_proofs where order_id=p_id)
  then raise exception 'No pending payment screenshot'; end if;
  -- One transaction: retain the verified UTR, enforce existing unique verified
  -- reference constraint and invoke current seller status/notification workflow.
  update public.orders set payment_reference=p_reference,ref=p_reference,payment_rejected_at=null
    where id=p_id;
  perform public.manage_store_order(p_id,'Paid',false);
end $$;
revoke all on function public.verify_store_payment_proof(text,text) from public,anon,authenticated;
grant execute on function public.verify_store_payment_proof(text,text) to authenticated;

-- Keep a dedicated uniqueness check as defense in depth.
create unique index if not exists store_verified_utr_unique
  on public.orders(payment_reference) where paid_at is not null and payment_reference is not null;

create or replace function public.reject_store_payment_proof(p_id text)
returns void language plpgsql security definer set search_path='' as $$
begin
  if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
  update public.orders set payment_proof_at=null,payment_rejected_at=now(),
    ref='Payment screenshot rejected'
    where id=p_id and status='Pending Payment' and method='UPI'
      and payment_proof_at is not null and payment_reference is null;
  if not found then raise exception 'No pending payment screenshot'; end if;
  delete from public.store_payment_proofs where order_id=p_id;
end $$;
revoke all on function public.reject_store_payment_proof(text) from public,anon,authenticated;
grant execute on function public.reject_store_payment_proof(text) to authenticated;

-- Preserve old submitted references and block a competing UTR submission once
-- a screenshot has been received. Older customers can still track their order.
create or replace function public.submit_store_payment(p_id text,p_email text,p_reference text)
returns void language plpgsql security definer set search_path='' as $$
begin
  if p_reference is null or p_reference !~ '^[0-9]{12}$' then raise exception 'Enter a 12 digit UTR'; end if;
  update public.orders set payment_reference=p_reference,ref=p_reference,payment_rejected_at=null
    where id=p_id and lower(trim(email))=lower(trim(p_email)) and status='Pending Payment'
      and method='UPI' and payment_proof_at is null
      and (payment_reference is null or payment_reference=p_reference);
  if not found then raise exception 'Order not pending or payment proof already submitted'; end if;
end $$;
revoke all on function public.submit_store_payment(text,text,text) from public;
grant execute on function public.submit_store_payment(text,text,text) to anon,authenticated;

create or replace function public.resume_store_payment(p_id text,p_email text)
returns table(order_id text,total integer,reference_submitted boolean,rejected boolean)
language sql stable security definer set search_path='' as $$
select o.id,o.total,(o.payment_reference is not null or o.payment_proof_at is not null),
  o.payment_rejected_at is not null
from public.orders o where o.id=p_id and lower(trim(o.email))=lower(trim(p_email))
  and o.status='Pending Payment' and o.method='UPI'
$$;
revoke all on function public.resume_store_payment(text,text) from public;
grant execute on function public.resume_store_payment(text,text) to anon,authenticated;

create or replace function public.list_stale_store_orders()
returns table(order_id text,created_at timestamptz,total integer,reference_submitted boolean)
language plpgsql security definer set search_path='' as $$
begin
  if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
  return query select o.id,o.created_at::timestamptz,o.total,
    (coalesce(o.payment_reference,'')<>'' or o.payment_proof_at is not null)
  from public.orders o where o.status='Pending Payment'
    and o.created_at<now()-interval '24 hours' order by o.created_at limit 100;
end $$;
revoke all on function public.list_stale_store_orders() from public,anon;
grant execute on function public.list_stale_store_orders() to authenticated;
commit;
