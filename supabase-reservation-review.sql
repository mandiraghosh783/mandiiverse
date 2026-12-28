begin;
create or replace function public.list_stale_store_orders()
returns table(order_id text,created_at timestamptz,total integer,reference_submitted boolean)
language plpgsql security definer set search_path='' as $$
begin
 if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
 return query select o.id,o.created_at::timestamptz,o.total,coalesce(o.payment_reference,'')<>'' from public.orders o where o.status='Pending Payment' and o.created_at<now()-interval '24 hours' order by o.created_at limit 100;
end;
$$;
revoke all on function public.list_stale_store_orders() from public,anon;
grant execute on function public.list_stale_store_orders() to authenticated;
commit;