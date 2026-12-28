begin;
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('studio-videos','studio-videos',true,26214400,array['video/mp4','video/webm'])
on conflict (id) do update set public=true,file_size_limit=26214400,allowed_mime_types=array['video/mp4','video/webm'];
drop policy if exists "Studio seller video upload" on storage.objects;
create policy "Studio seller video upload" on storage.objects for insert to authenticated
with check (bucket_id='studio-videos' and public.is_store_seller() and (storage.foldername(name))[1]='reels');
commit;
