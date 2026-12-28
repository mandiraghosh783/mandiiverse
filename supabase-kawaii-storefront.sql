begin;
alter table public.products add column if not exists craft_effort text, add column if not exists craft_materials text, add column if not exists craft_size text, add column if not exists craft_care text;
commit;
