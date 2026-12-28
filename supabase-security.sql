begin;
create or replace function public.is_store_seller() returns boolean language sql stable set search_path='' as $$ select coalesce(auth.uid() = '3c446e2f-e429-4e1a-97da-9543b0142bd9'::uuid,false) $$;
drop policy if exists "Manage products" on public.products;
create policy "Manage products" on public.products for all to authenticated using (public.is_store_seller()) with check (public.is_store_seller());
drop policy if exists "Public insert orders" on public.orders;
drop policy if exists "Read orders" on public.orders;
drop policy if exists "Update orders" on public.orders;
create policy "Read orders" on public.orders for select to authenticated using (public.is_store_seller());
create policy "Update orders" on public.orders for update to authenticated using (public.is_store_seller()) with check (public.is_store_seller());
drop policy if exists "Manage site_settings" on public.site_settings;
create policy "Manage site_settings" on public.site_settings for all to authenticated using (public.is_store_seller()) with check (public.is_store_seller());
drop policy if exists "Upload product images" on storage.objects;
create policy "Upload product images" on storage.objects for insert to authenticated with check (bucket_id='product-images' and public.is_store_seller());
create or replace function public.place_store_order(p_id text,p_name text,p_contact text,p_addr text,p_note text,p_method text,p_ref text,p_coupon text,p_total integer,p_items jsonb) returns text language plpgsql security definer set search_path='' as $$
declare x jsonb; prod public.products%rowtype; q integer; subtotal integer:=0; final integer; summary text[]:=array[]::text[]; v text;
begin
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
 insert into public.orders(id,name,contact,addr,note,method,ref,total,items,status,tracking,coupon) values(p_id,p_name,p_contact,p_addr,p_note,p_method,p_ref,final,array_to_string(summary,', '),'Pending Payment','',coalesce(p_coupon,''));
 return p_id;
end $$;
revoke all on function public.place_store_order(text,text,text,text,text,text,text,text,integer,jsonb) from public;
grant execute on function public.place_store_order(text,text,text,text,text,text,text,text,integer,jsonb) to anon,authenticated;
commit;
