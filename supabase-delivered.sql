begin;
alter table public.orders add column if not exists delivered_at timestamptz;
create or replace function public.manage_store_order(p_id text,p_status text,p_refund_confirmed boolean default false)
returns void language plpgsql security definer set search_path='' as $$
declare o public.orders%rowtype; x jsonb;
begin
 if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
 select * into o from public.orders where id=p_id for update;
 if not found then raise exception 'Order not found'; end if;
 if o.status=p_status then return; end if;
 if p_status='Cancelled' then
   if o.status not in ('Pending Payment','Paid','Making','Packed') then raise exception 'Cannot cancel this order'; end if;
   if o.status<>'Pending Payment' and not coalesce(p_refund_confirmed,false) then raise exception 'Confirm manual refund first'; end if;
   if o.inventory_items is null then raise exception 'Legacy order: inventory must be reconciled manually'; end if;
   for x in select value from jsonb_array_elements(o.inventory_items) order by value->>'id' loop
     update public.products set stock=stock+(x->>'qty')::integer where id=x->>'id';
     if not found then raise exception 'Product missing; reconcile inventory manually'; end if;
   end loop;
   update public.orders set status='Cancelled',refunded_at=case when o.status<>'Pending Payment' then now() else null end where id=p_id;
 elsif o.status='Pending Payment' and p_status='Paid' then
   if coalesce(o.payment_reference,'') !~ '^[0-9]{12}$' then raise exception 'Valid payment reference required'; end if;
   update public.orders set status='Paid',paid_at=now() where id=p_id;
 elsif (o.status='Paid' and p_status in ('Making','Packed')) or (o.status='Making' and p_status='Packed') or (o.status='Packed' and p_status='Shipped') then
   update public.orders set status=p_status where id=p_id;
 elsif o.status='Shipped' and p_status='Delivered' then
 update public.orders set status='Delivered',delivered_at=now() where id=p_id;
 else raise exception 'Invalid status transition';
 end if;
end $$;
revoke all on function public.manage_store_order(text,text,boolean) from public,anon;
grant execute on function public.manage_store_order(text,text,boolean) to authenticated;

create or replace function public.store_review_products(p_id text,p_email text)
returns table(product_id text,product_name text)
language sql stable security definer set search_path='' as $$
select distinct x->>'id',coalesce(p.name,x->>'name','Handmade creation')
from public.orders o
cross join lateral jsonb_array_elements(o.inventory_items) x
left join public.products p on p.id=x->>'id'
where o.id=p_id and lower(trim(o.email))=lower(trim(p_email))
and o.status='Delivered' and not exists(select 1 from public.store_reviews r where r.order_id=o.id and r.product_id=x->>'id')
$$;
revoke all on function public.store_review_products(text,text) from public;
grant execute on function public.store_review_products(text,text) to anon,authenticated;
create or replace function public.submit_store_review(p_order text,p_email text,p_product text,p_name text,p_rating integer,p_review text)
returns void language plpgsql security definer set search_path='' as $$
begin
if not exists(select 1 from public.orders o where o.id=p_order and lower(trim(o.email))=lower(trim(p_email)) and o.status='Delivered' and exists(select 1 from jsonb_array_elements(o.inventory_items) x where x->>'id'=p_product)) then raise exception 'Review requires a matching shipped purchase'; end if;
insert into public.store_reviews(order_id,product_id,display_name,rating,review) values(p_order,p_product,trim(p_name),p_rating,trim(p_review));
end $$;
revoke all on function public.submit_store_review(text,text,text,text,integer,text) from public,anon,authenticated;
grant execute on function public.submit_store_review(text,text,text,text,integer,text) to service_role;
create or replace function public.queue_store_review_invitations()
returns void language plpgsql security definer set search_path='' as $$
declare qid bigint;
begin
for qid in
insert into public.store_notification_queue(order_id,event_name,payload)
select o.id,'review_invitation',jsonb_build_object('event','review_invitation','order',jsonb_build_object('id',o.id,'name',o.name,'email',o.email,'items',o.items,'total',o.total,'tracking',o.tracking))
from public.orders o
where o.status='Delivered' and o.email is not null and o.delivered_at<=now()-interval '2 days' and o.delivered_at>now()-interval '9 days'
and not exists(select 1 from public.store_reviews r where r.order_id=o.id)
on conflict(order_id,event_name) do nothing returning id
loop
begin perform public.dispatch_store_notification(qid); exception when others then raise warning 'Review invitation queued'; end;
end loop;
end $$;
revoke all on function public.queue_store_review_invitations() from public,anon,authenticated;
select cron.schedule('mandiiverse-review-invitations','0 * * * *','select public.queue_store_review_invitations()');

commit;