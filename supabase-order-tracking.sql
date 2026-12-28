begin;
create or replace function public.track_store_order(p_id text,p_email text)
returns table(order_id text,status text,tracking text,created_at timestamptz)
language sql stable security definer set search_path='' as $$
 select o.id,o.status,o.tracking,o.created_at::timestamptz
 from public.orders o
 where o.id=p_id and p_id ~ '^MV-[0-9a-fA-F-]{36}$'
 and length(p_email) between 3 and 254
 and lower(trim(o.email))=lower(trim(p_email))
 limit 1
$$;
revoke all on function public.track_store_order(text,text) from public;
grant execute on function public.track_store_order(text,text) to anon,authenticated;
commit;
