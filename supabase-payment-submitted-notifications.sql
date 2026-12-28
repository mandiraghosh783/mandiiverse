begin;
create or replace function public.notify_store_order()
returns trigger language plpgsql security definer set search_path='' as $$
declare ev text; qid bigint;
begin
if TG_OP='INSERT' then return NEW;
elsif NEW.status is distinct from OLD.status then ev:=case lower(NEW.status) when 'paid' then 'paid' when 'making' then 'making' when 'packed' then 'packed' when 'shipped' then 'shipped' when 'delivered' then 'delivered' when 'cancelled' then 'cancelled' end;
elsif lower(NEW.status)='pending payment' and NEW.payment_reference is distinct from OLD.payment_reference and nullif(btrim(NEW.payment_reference),'') is not null then ev:='payment_submitted';
end if;
if ev is null then return NEW; end if;
if ev='cancelled' and lower(OLD.status)='pending payment' then return NEW; end if;
insert into public.store_notification_queue(order_id,event_name,payload) values(NEW.id,ev,jsonb_build_object('event',ev,'order',jsonb_build_object('id',NEW.id,'name',NEW.name,'items',NEW.items,'total',NEW.total,'tracking',NEW.tracking,'email',NEW.email,'payment_reference',NEW.payment_reference))) on conflict(order_id,event_name) do nothing returning id into qid;
if qid is not null then
begin perform public.dispatch_store_notification(qid); exception when others then raise warning 'Notification dispatch failed; queued for review'; end;
end if;
return NEW;
end $$;

commit;