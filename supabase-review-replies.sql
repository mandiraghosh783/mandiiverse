begin;
alter table public.store_reviews add column if not exists seller_reply text check(length(seller_reply)<=1000);
drop function if exists public.public_store_reviews();
create function public.public_store_reviews()
returns table(product_id text,display_name text,rating integer,review text,created_at timestamptz,seller_reply text)
language sql stable security definer set search_path='' as $$
select r.product_id,r.display_name,r.rating,r.review,r.created_at,r.seller_reply from public.store_reviews r where r.approved order by r.created_at desc limit 1000
$$;
revoke all on function public.public_store_reviews() from public;
grant execute on function public.public_store_reviews() to anon,authenticated;
commit;
