begin;
create table if not exists public.store_reviews(
 id bigint generated always as identity primary key,
 order_id text not null,
 product_id text not null,
 display_name text not null check(length(display_name) between 1 and 60),
 rating integer not null check(rating between 1 and 5),
 review text not null check(length(review) between 1 and 1000),
 approved boolean not null default false,
 created_at timestamptz not null default now(),
 unique(order_id,product_id)
);
alter table public.store_reviews enable row level security;
revoke all on public.store_reviews from public,anon,authenticated;
grant select,update,delete on public.store_reviews to authenticated;
drop policy if exists seller_reviews on public.store_reviews;
create policy seller_reviews on public.store_reviews for all to authenticated using(public.is_store_seller()) with check(public.is_store_seller());
create or replace function public.submit_store_review(p_order text,p_email text,p_product text,p_name text,p_rating integer,p_review text)
returns void language plpgsql security definer set search_path='' as $$
begin
if not exists(select 1 from public.orders o where o.id=p_order and lower(trim(o.email))=lower(trim(p_email)) and o.status='Shipped' and exists(select 1 from jsonb_array_elements(o.inventory_items) x where x->>'id'=p_product)) then raise exception 'Review requires a matching shipped purchase'; end if;
insert into public.store_reviews(order_id,product_id,display_name,rating,review) values(p_order,p_product,trim(p_name),p_rating,trim(p_review));
end $$;
revoke all on function public.submit_store_review(text,text,text,text,integer,text) from public;
grant execute on function public.submit_store_review(text,text,text,text,integer,text) to anon,authenticated;
create or replace function public.public_store_reviews()
returns table(product_id text,display_name text,rating integer,review text,created_at timestamptz)
language sql stable security definer set search_path='' as $$
select r.product_id,r.display_name,r.rating,r.review,r.created_at from public.store_reviews r where r.approved order by r.created_at desc limit 1000
$$;
revoke all on function public.public_store_reviews() from public;
grant execute on function public.public_store_reviews() to anon,authenticated;
commit;