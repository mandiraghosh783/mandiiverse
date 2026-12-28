begin;
create or replace function public.store_review_products(p_id text,p_email text)
returns table(product_id text,product_name text)
language sql stable security definer set search_path='' as $$
select distinct x->>'id',coalesce(p.name,x->>'name','Handmade creation')
from public.orders o
cross join lateral jsonb_array_elements(o.inventory_items) x
left join public.products p on p.id=x->>'id'
where o.id=p_id and lower(trim(o.email))=lower(trim(p_email))
and o.status='Shipped' and not exists(select 1 from public.store_reviews r where r.order_id=o.id and r.product_id=x->>'id')
$$;
revoke all on function public.store_review_products(text,text) from public;
grant execute on function public.store_review_products(text,text) to anon,authenticated;
commit;
