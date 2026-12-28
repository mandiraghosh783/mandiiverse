begin;
alter table public.orders add column if not exists inventory_items jsonb;
alter table public.orders add column if not exists paid_at timestamptz;
alter table public.orders add column if not exists payment_reference text;
alter table public.orders add column if not exists refunded_at timestamptz;
create or replace function public.place_store_order_v2(p_id text,p_name text,p_contact text,p_addr text,p_note text,p_method text,p_ref text,p_coupon text,p_total integer,p_items jsonb,p_email text,p_phone text,p_whatsapp_consent boolean) returns text language plpgsql security definer set search_path='' as $$
declare x jsonb; prod public.products%rowtype; q integer; subtotal integer:=0; final integer; summary text[]:=array[]::text[]; v text;
begin
 if p_email is null or length(p_email)>254 or p_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or p_phone is null or p_phone !~ '^[+]91[6-9][0-9]{9}$' then raise exception 'Invalid email or phone'; end if;
 if p_method is distinct from 'UPI' then raise exception 'Only UPI is supported'; end if;
 if p_id is null or length(p_id)>80 or coalesce(trim(p_name),'')='' or coalesce(trim(p_contact),'')='' or coalesce(trim(p_addr),'')='' or p_method is null or p_method not in ('UPI','CARD','NETBANKING') then raise exception 'Invalid order'; end if;
 if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items) not between 1 and 50 then raise exception 'Invalid bag'; end if;
 for x in select value from jsonb_array_elements(p_items) order by value->>'id' loop
 q := (x->>'qty')::integer;
 if q is null or q not between 1 and 100 then raise exception 'Invalid quantity'; end if;
 select * into prod from public.products where id=x->>'id' for update;
 if not found or prod.stock<q then raise exception 'Stock unavailable'; end if;
 v:=coalesce(nullif(x->>'variant',''),prod.variants->>0,'');
 if v<>'' and not (prod.variants ? v) then raise exception 'Invalid variant'; end if;
 subtotal:=subtotal+prod.price*q;
 summary:=array_append(summary,prod.name || case when v<>'' then ' [Color: '||v||']' else '' end || ' × '||q);
 update public.products set stock=stock-q where id=prod.id;
 end loop;
 final:=case coalesce(p_coupon,'') when 'FIRST10' then greatest(1,round(subtotal*0.9)::integer) when 'MANDII50' then greatest(1,subtotal-50) when 'FREESHIP' then subtotal when '' then subtotal else null end;
 if final is null or p_total is distinct from final then raise exception 'Price changed or invalid coupon'; end if;
 insert into public.orders(id,name,contact,addr,note,method,ref,total,items,status,tracking,coupon,email,phone,whatsapp_consent,inventory_items) values(p_id,p_name,p_contact,p_addr,p_note,p_method,p_ref,final,array_to_string(summary,', '),'Pending Payment','',coalesce(p_coupon,''),p_email,p_phone,coalesce(p_whatsapp_consent,false),p_items);
 return p_id;
end $$;
revoke all on function public.place_store_order_v2(text,text,text,text,text,text,text,text,integer,jsonb,text,text,boolean) from public;
grant execute on function public.place_store_order_v2(text,text,text,text,text,text,text,text,integer,jsonb,text,text,boolean) to anon,authenticated;
create or replace function public.submit_store_payment(p_id text,p_email text,p_reference text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if p_reference is null or p_reference !~ '^[0-9]{12}$' then raise exception 'Enter a 12 digit UTR'; end if;
 update public.orders set payment_reference=p_reference,ref=p_reference
 where id=p_id and lower(trim(email))=lower(trim(p_email)) and status='Pending Payment';
 if not found then raise exception 'Order not found or no longer pending'; end if;
end $$;
revoke all on function public.submit_store_payment(text,text,text) from public;
grant execute on function public.submit_store_payment(text,text,text) to anon,authenticated;

create or replace function public.manage_store_order(p_id text,p_status text,p_refund_confirmed boolean default false)
returns void language plpgsql security definer set search_path='' as $$
declare o public.orders%rowtype; x jsonb;
begin
 if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
 select * into o from public.orders where id=p_id for update;
 if not found then raise exception 'Order not found'; end if;
 if o.status=p_status then return; end if;
 if p_status='Cancelled' then
   if o.status not in ('Pending Payment','Paid','Packed') then raise exception 'Cannot cancel this order'; end if;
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
 elsif (o.status='Paid' and p_status='Packed') or (o.status='Packed' and p_status='Shipped') then
   update public.orders set status=p_status where id=p_id;
 else raise exception 'Invalid status transition';
 end if;
end $$;
revoke all on function public.manage_store_order(text,text,boolean) from public,anon;
grant execute on function public.manage_store_order(text,text,boolean) to authenticated;
create unique index if not exists store_verified_utr_unique on public.orders(payment_reference) where paid_at is not null and payment_reference is not null;

create table if not exists public.store_expenses (
 id bigint generated always as identity primary key,
 description text not null check(length(description) between 1 and 500),
 category text not null check(category in ('Materials','Packaging','Shipping','Other')),
 amount numeric(12,2) not null check(amount>0),
 expense_date date not null default current_date
);
alter table public.store_expenses enable row level security;
drop policy if exists seller_expenses on public.store_expenses;
create policy seller_expenses on public.store_expenses for all to authenticated using(public.is_store_seller()) with check(public.is_store_seller());
grant select,insert,update,delete on public.store_expenses to authenticated;
create table if not exists public.store_custom_requests (
 id bigint generated always as identity primary key,
 customer_name text not null,
 details text not null,
 quote numeric(12,2) check(quote>=0),
 status text not null default 'Enquiry' check(status in ('Enquiry','Quoted','Accepted','Making','Completed','Cancelled')),
 created_at timestamptz not null default now()
);
alter table public.store_custom_requests enable row level security;
drop policy if exists seller_custom_requests on public.store_custom_requests;
create policy seller_custom_requests on public.store_custom_requests for all to authenticated using(public.is_store_seller()) with check(public.is_store_seller());
grant select,insert,update,delete on public.store_custom_requests to authenticated;
commit;
