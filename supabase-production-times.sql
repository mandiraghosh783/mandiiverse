begin;
alter table public.products add column if not exists production_days integer not null default 21 check(production_days between 0 and 120);
alter table public.orders add column if not exists production_days integer not null default 21;
create or replace function public.snapshot_store_production()
returns trigger language plpgsql security definer set search_path='' as $$
begin
select coalesce(max(p.production_days),21) into NEW.production_days
from jsonb_array_elements(NEW.inventory_items) j(item)
join public.products p on p.id=j.item->>'id';
return NEW;
end;
$$;
drop trigger if exists store_production_snapshot on public.orders;
create trigger store_production_snapshot before insert on public.orders for each row execute function public.snapshot_store_production();
revoke all on function public.snapshot_store_production() from public,anon,authenticated;
commit;