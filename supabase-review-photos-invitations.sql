begin;
alter table public.store_reviews add column if not exists photos jsonb not null default '[]'::jsonb;
create or replace function public.submit_store_review(p_order text,p_email text,p_product text,p_name text,p_rating integer,p_review text,p_photos jsonb)
returns void language plpgsql security definer set search_path='' as $$
begin
if jsonb_typeof(p_photos) is distinct from 'array' or jsonb_array_length(p_photos)>3 then raise exception 'Invalid photos'; end if;
if exists(select 1 from jsonb_array_elements_text(p_photos) x where length(x)>400000 or x !~ '^data:image/jpeg;base64,/9j/[A-Za-z0-9+/=]+$') then raise exception 'Invalid photo'; end if;
perform public.submit_store_review(p_order,p_email,p_product,p_name,p_rating,p_review);
update public.store_reviews set photos=p_photos where order_id=p_order and product_id=p_product;
end $$;
revoke all on function public.submit_store_review(text,text,text,text,integer,text,jsonb) from public,anon,authenticated;
grant execute on function public.submit_store_review(text,text,text,text,integer,text,jsonb) to service_role;
drop function public.public_store_reviews();
create function public.public_store_reviews()
returns table(product_id text,display_name text,rating integer,review text,created_at timestamptz,seller_reply text,photos jsonb)
language sql stable security definer set search_path='' as $$
select r.product_id,r.display_name,r.rating,r.review,r.created_at,r.seller_reply,r.photos from public.store_reviews r where r.approved order by r.created_at desc limit 100
$$;
revoke all on function public.public_store_reviews() from public;
grant execute on function public.public_store_reviews() to anon,authenticated;
create or replace function public.queue_store_review_invitations()
returns void language plpgsql security definer set search_path='' as $$
declare qid bigint;
begin
for qid in
insert into public.store_notification_queue(order_id,event_name,payload)
select o.id,'review_invitation',jsonb_build_object('event','review_invitation','order',jsonb_build_object('id',o.id,'name',o.name,'email',o.email,'items',o.items,'total',o.total,'tracking',o.tracking))
from public.orders o join public.store_notification_queue q on q.order_id=o.id and q.event_name='shipped'
where o.status='Shipped' and o.email is not null and q.created_at<=now()-interval '7 days' and q.created_at>now()-interval '8 days'
and not exists(select 1 from public.store_reviews r where r.order_id=o.id)
on conflict(order_id,event_name) do nothing returning id
loop
begin perform public.dispatch_store_notification(qid); exception when others then raise warning 'Review invitation queued'; end;
end loop;
end $$;
revoke all on function public.queue_store_review_invitations() from public,anon,authenticated;
select cron.schedule('mandiiverse-review-invitations','0 * * * *','select public.queue_store_review_invitations()');
commit;