create extension if not exists pg_net;
alter table public.orders add column if not exists email text;
alter table public.orders add column if not exists phone text;
alter table public.orders add column if not exists whatsapp_consent boolean not null default false;

create or replace function public.notify_store_order()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare endpoint text; token text; event_name text;
begin
  if TG_OP = 'INSERT' then event_name := 'new_order';
  elsif NEW.status is distinct from OLD.status then
    event_name := case lower(NEW.status) when 'paid' then 'paid' when 'packed' then 'packed' when 'shipped' then 'shipped' when 'cancelled' then 'cancelled' else null end;
  end if;
  if event_name is null then return NEW; end if;
  select decrypted_secret into endpoint from vault.decrypted_secrets where name='notification_url' limit 1;
  select decrypted_secret into token from vault.decrypted_secrets where name='notification_secret' limit 1;
  if endpoint is null or token is null then return NEW; end if;
  perform net.http_post(url:=endpoint, headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('secret',token,'event',event_name,'order',jsonb_build_object('id',NEW.id,'name',NEW.name,'items',NEW.items,'total',NEW.total,'tracking',NEW.tracking,'email',NEW.email)), timeout_milliseconds:=15000);
  return NEW;
exception when others then
  raise warning 'Order notification enqueue failed';
  return NEW;
end;
$$;
revoke all on function public.notify_store_order() from public, anon, authenticated;
drop trigger if exists mandiiverse_order_notification on public.orders;
create trigger mandiiverse_order_notification after insert or update of status on public.orders for each row execute function public.notify_store_order();
