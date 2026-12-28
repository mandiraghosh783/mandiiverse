begin;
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
 else raise exception 'Invalid status transition';
 end if;
end $$;
revoke all on function public.manage_store_order(text,text,boolean) from public,anon;
grant execute on function public.manage_store_order(text,text,boolean) to authenticated;

commit;