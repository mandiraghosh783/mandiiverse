begin;
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('review-screenshots','review-screenshots',true,5242880,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=true,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
drop policy if exists "Seller review screenshot upload" on storage.objects;
create policy "Seller review screenshot upload" on storage.objects for insert to authenticated
with check (bucket_id='review-screenshots' and public.is_store_seller() and (storage.foldername(name))[1]='reviews');
drop policy if exists "Seller review screenshot read" on storage.objects;
create policy "Seller review screenshot read" on storage.objects for select to authenticated using (bucket_id='review-screenshots' and public.is_store_seller());
drop policy if exists "Seller review screenshot delete" on storage.objects;
create policy "Seller review screenshot delete" on storage.objects for delete to authenticated using (bucket_id='review-screenshots' and public.is_store_seller());
commit;
