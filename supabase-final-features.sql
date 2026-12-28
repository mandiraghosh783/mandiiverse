begin;
create or replace function public.submit_custom_enquiry(p_name text,p_details text)
returns bigint language plpgsql security definer set search_path='' as $$
declare result bigint;
begin
if coalesce(length(trim(p_name)),0) not between 1 and 100 or coalesce(length(trim(p_details)),0) not between 1 and 2000 then raise exception 'Invalid enquiry'; end if;
insert into public.store_custom_requests(customer_name,details) values(trim(p_name),trim(p_details)) returning id into result;
return result;
end $$;
revoke all on function public.submit_custom_enquiry(text,text) from public;
grant execute on function public.submit_custom_enquiry(text,text) to anon,authenticated;
create table if not exists public.store_notification_queue(
 id bigint generated always as identity primary key,
 order_id text not null,
 event_name text not null,
 payload jsonb not null,
 created_at timestamptz not null default now(),
 attempts integer not null default 0,
 request_id bigint,
 last_attempt timestamptz,
 unique(order_id,event_name)
);
alter table public.store_notification_queue enable row level security;
revoke all on public.store_notification_queue from public,anon,authenticated;
create or replace function public.dispatch_store_notification(p_queue_id bigint)
returns void language plpgsql security definer set search_path='' as $$
declare q public.store_notification_queue%rowtype; endpoint text; token text; req bigint;
begin
select * into q from public.store_notification_queue where id=p_queue_id for update;
if not found or q.attempts>=5 or (q.last_attempt is not null and q.last_attempt>now()-interval '5 minutes') then return; end if;
select decrypted_secret into endpoint from vault.decrypted_secrets where name='notification_url' limit 1;
select decrypted_secret into token from vault.decrypted_secrets where name='notification_secret' limit 1;
if endpoint is null or token is null then raise exception 'Notification configuration missing'; end if;
select net.http_post(url:=endpoint,headers:='{"Content-Type":"application/json"}'::jsonb,body:=q.payload||jsonb_build_object('secret',token,'event_id',q.order_id||':'||q.event_name),timeout_milliseconds:=15000) into req;
update public.store_notification_queue set attempts=attempts+1,request_id=req,last_attempt=now() where id=q.id;
end $$;
revoke all on function public.dispatch_store_notification(bigint) from public,anon,authenticated;
create or replace function public.notify_store_order()
returns trigger language plpgsql security definer set search_path='' as $$
declare ev text; qid bigint;
begin
if TG_OP='INSERT' then ev:='new_order';
elsif NEW.status is distinct from OLD.status then ev:=case lower(NEW.status) when 'paid' then 'paid' when 'packed' then 'packed' when 'shipped' then 'shipped' when 'cancelled' then 'cancelled' end;
end if;
if ev is null then return NEW; end if;
insert into public.store_notification_queue(order_id,event_name,payload) values(NEW.id,ev,jsonb_build_object('event',ev,'order',jsonb_build_object('id',NEW.id,'name',NEW.name,'items',NEW.items,'total',NEW.total,'tracking',NEW.tracking,'email',NEW.email))) on conflict(order_id,event_name) do nothing returning id into qid;
if qid is not null then
begin perform public.dispatch_store_notification(qid); exception when others then raise warning 'Notification dispatch failed; queued for review'; end;
end if;
return NEW;
end $$;
create or replace function public.list_store_notifications()
returns table(queue_id bigint,order_id text,event_name text,attempts integer,last_attempt timestamptz,http_status integer,transport_error text)
language plpgsql security definer set search_path='' as $$
begin
if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
return query select q.id,q.order_id,q.event_name,q.attempts,q.last_attempt,r.status_code,r.error_msg from public.store_notification_queue q left join net._http_response r on r.id=q.request_id order by q.created_at desc limit 100;
end $$;
revoke all on function public.list_store_notifications() from public,anon;
grant execute on function public.list_store_notifications() to authenticated;
create or replace function public.retry_store_notification(p_queue_id bigint)
returns void language plpgsql security definer set search_path='' as $$
begin
if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
perform public.dispatch_store_notification(p_queue_id);
end $$;
revoke all on function public.retry_store_notification(bigint) from public,anon;
grant execute on function public.retry_store_notification(bigint) to authenticated;
commit;