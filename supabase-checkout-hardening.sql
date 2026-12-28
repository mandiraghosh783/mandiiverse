begin;
alter table public.orders add column if not exists shipping_charge integer not null default 0;
alter table public.orders add column if not exists delivery_pin text;
create or replace function public.place_store_order_v3(p_id text,p_name text,p_contact text,p_addr text,p_note text,p_method text,p_ref text,p_coupon text,p_total integer,p_items jsonb,p_email text,p_phone text,p_whatsapp_consent boolean,p_pin text) returns text language plpgsql security definer set search_path='' as $$
declare x jsonb; prod public.products%rowtype; q integer; subtotal integer:=0; final integer; summary text[]:=array[]::text[]; v text; shipping integer;
begin
 if p_email is null or length(p_email)>254 or p_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or p_phone is null or p_phone !~ '^[+]91[6-9][0-9]{9}$' then raise exception 'Invalid email or phone'; end if;
 if p_method is distinct from 'UPI' then raise exception 'Only UPI is supported'; end if;
 if p_id is null or length(p_id)>80 or coalesce(trim(p_name),'')='' or coalesce(trim(p_contact),'')='' or coalesce(trim(p_addr),'')='' or p_method is null or p_method not in ('UPI','CARD','NETBANKING') then raise exception 'Invalid order'; end if;
 if p_id !~ '^MV-[0-9a-fA-F-]{36} or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items) not between 1 and 50 then raise exception 'Invalid bag'; end if;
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
 if p_pin is null or p_pin !~ '^[1-9][0-9]{5}$' then raise exception 'Invalid delivery PIN'; end if;
 shipping:=case when final>=1499 or p_coupon='FREESHIP' then 0 when left(p_pin,3)='560' then 60 when left(p_pin,2) in ('56','57','58','59') then 80 else 100 end;
 final:=final+shipping;
 if final is null or p_total is distinct from final then raise exception 'Price changed or invalid coupon'; end if;
 insert into public.orders(id,name,contact,addr,note,method,ref,total,items,status,tracking,coupon,email,phone,whatsapp_consent,inventory_items,shipping_charge,delivery_pin) values(p_id,p_name,p_contact,p_addr,p_note,p_method,p_ref,final,array_to_string(summary,', '),'Pending Payment','',coalesce(p_coupon,''),p_email,p_phone,coalesce(p_whatsapp_consent,false),(select jsonb_agg(x.item || jsonb_build_object('unit_price',p.price,'category',p.category,'name',p.name)) from jsonb_array_elements(p_items) x(item) join public.products p on p.id=x.item->>'id'),shipping,p_pin);
 return p_id;
end $$;
revoke all on function public.place_store_order_v3(text,text,text,text,text,text,text,text,integer,jsonb,text,text,boolean,text) from public;
grant execute on function public.place_store_order_v3(text,text,text,text,text,text,text,text,integer,jsonb,text,text,boolean,text) to anon,authenticated;

do $$
declare f record;
begin
for f in select p.oid::regprocedure as signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('place_store_order','place_store_order_v2')
loop execute format('revoke execute on function %s from public,anon,authenticated',f.signature); end loop;
end $;
commit; or length(p_name)>100 or length(p_addr)>1000 or length(coalesce(p_note,''))>1000 then raise exception 'Invalid order details'; end if;
 perform pg_advisory_xact_lock(hashtextextended(lower(trim(p_email)),0));
 if (select count(*) from public.orders where lower(email)=lower(trim(p_email)) and status='Pending Payment')>=3 then raise exception 'Too many pending orders; resume payment or contact the store'; end if;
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
 if p_pin is null or p_pin !~ '^[1-9][0-9]{5}$' then raise exception 'Invalid delivery PIN'; end if;
 shipping:=case when final>=1499 or p_coupon='FREESHIP' then 0 when left(p_pin,3)='560' then 60 when left(p_pin,2) in ('56','57','58','59') then 80 else 100 end;
 final:=final+shipping;
 if final is null or p_total is distinct from final then raise exception 'Price changed or invalid coupon'; end if;
 insert into public.orders(id,name,contact,addr,note,method,ref,total,items,status,tracking,coupon,email,phone,whatsapp_consent,inventory_items,shipping_charge,delivery_pin) values(p_id,p_name,p_contact,p_addr,p_note,p_method,p_ref,final,array_to_string(summary,', '),'Pending Payment','',coalesce(p_coupon,''),p_email,p_phone,coalesce(p_whatsapp_consent,false),(select jsonb_agg(j.item || jsonb_build_object('unit_price',p.price,'category',p.category,'name',p.name)) from jsonb_array_elements(p_items) j(item) join public.products p on p.id=j.item->>'id'),shipping,p_pin);
 return p_id;
end $$;
revoke all on function public.place_store_order_v3(text,text,text,text,text,text,text,text,integer,jsonb,text,text,boolean,text) from public;
grant execute on function public.place_store_order_v3(text,text,text,text,text,text,text,text,integer,jsonb,text,text,boolean,text) to anon,authenticated;

do $block$
declare f record;
begin
 for f in select p.oid::regprocedure as signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('place_store_order','place_store_order_v2')
 loop execute format('revoke execute on function %s from public,anon,authenticated',f.signature); end loop;
end;
$block$;
commit;