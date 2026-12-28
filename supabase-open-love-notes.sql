begin;
alter table public.store_reviews alter column order_id drop not null, alter column product_id drop not null;
alter table public.store_reviews add column if not exists purchase_source text not null default 'website', add column if not exists purchased_item text, add column if not exists purchase_verified boolean not null default false;
update public.store_reviews set purchase_verified=true where order_id is not null;
create or replace function public.submit_store_review(p_source text,p_item text,p_name text,p_rating integer,p_review text,p_photos jsonb)
returns void language plpgsql security definer set search_path='' as $$
begin
if p_source is null or p_source not in ('website','instagram','direct') or p_rating is null or p_rating not between 1 and 5 or coalesce(length(trim(p_name)),0) not between 1 and 80 or coalesce(length(trim(p_item)),0) not between 1 and 160 or coalesce(length(trim(p_review)),0) not between 1 and 2000 then raise exception 'Invalid review'; end if;
if jsonb_typeof(p_photos) is distinct from 'array' then raise exception 'Invalid photos'; end if;
if jsonb_array_length(p_photos)>3 or exists(select 1 from jsonb_array_elements_text(p_photos) x where length(x)>400000 or x !~ '^data:image/jpeg;base64,/9j/[A-Za-z0-9+/=]+$') then raise exception 'Invalid photos'; end if;
insert into public.store_reviews(display_name,rating,review,photos,purchase_source,purchased_item,purchase_verified,approved) values(trim(p_name),p_rating,trim(p_review),p_photos,p_source,trim(p_item),false,false);
end $$;
revoke all on function public.submit_store_review(text,text,text,integer,text,jsonb) from public,anon,authenticated;
grant execute on function public.submit_store_review(text,text,text,integer,text,jsonb) to service_role;
create or replace function public.public_store_love_notes()
returns table(product_id text,display_name text,rating integer,review text,created_at timestamptz,seller_reply text,photos jsonb,purchase_source text,purchased_item text,purchase_verified boolean)
language sql stable security definer set search_path='' as $$
select r.product_id,r.display_name,r.rating,r.review,r.created_at,r.seller_reply,r.photos,r.purchase_source,r.purchased_item,(r.purchase_verified or r.order_id is not null) from public.store_reviews r where r.approved order by r.created_at desc limit 100
$$;
revoke all on function public.public_store_love_notes() from public;
grant execute on function public.public_store_love_notes() to anon,authenticated;
commit;