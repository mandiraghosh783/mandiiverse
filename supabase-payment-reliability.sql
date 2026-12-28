begin;
alter table public.orders add column if not exists payment_rejected_at timestamptz;
create or replace function public.resume_store_payment(p_id text,p_email text)
returns table(order_id text,total integer,reference_submitted boolean,rejected boolean)
language sql stable security definer set search_path='' as $$
select o.id,o.total,o.payment_reference is not null,o.payment_rejected_at is not null
from public.orders o where o.id=p_id and lower(trim(o.email))=lower(trim(p_email)) and o.status='Pending Payment' and o.method='UPI'
$$;
revoke all on function public.resume_store_payment(text,text) from public;
grant execute on function public.resume_store_payment(text,text) to anon,authenticated;
create or replace function public.reject_store_payment(p_id text)
returns void language plpgsql security definer set search_path='' as $$
begin
if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
update public.orders set payment_reference=null,ref='Reference rejected',payment_rejected_at=now() where id=p_id and status='Pending Payment' and payment_reference is not null;
if not found then raise exception 'No pending reference'; end if;
end $$;
revoke all on function public.reject_store_payment(text) from public,anon;
grant execute on function public.reject_store_payment(text) to authenticated;
create or replace function public.submit_store_payment(p_id text,p_email text,p_reference text)
returns void language plpgsql security definer set search_path='' as $$
begin
if p_reference is null or p_reference !~ '^[0-9]{12}$' then raise exception 'Enter a 12 digit UTR'; end if;
update public.orders set payment_reference=p_reference,ref=p_reference,payment_rejected_at=null
where id=p_id and lower(trim(email))=lower(trim(p_email)) and status='Pending Payment' and method='UPI' and (payment_reference is null or payment_reference=p_reference);
if not found then raise exception 'Order not pending or reference already submitted'; end if;
end $$;
revoke all on function public.submit_store_payment(text,text,text) from public;
grant execute on function public.submit_store_payment(text,text,text) to anon,authenticated;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as signature
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname='place_store_order' and p.prokind='f'
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.signature);
  end loop;
end $$;
revoke update on public.orders from public,anon,authenticated;
grant update(tracking) on public.orders to authenticated;
commit;