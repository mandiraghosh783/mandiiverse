-- Keep privileged implementations outside the Data API's exposed public schema.
-- The only client-facing RPCs are invoker wrappers; private schema grants are
-- limited to these two functions and no tables.
begin;
create schema mandiiverse_analytics_rpc;
revoke all on schema mandiiverse_analytics_rpc from public;
grant usage on schema mandiiverse_analytics_rpc to anon, authenticated;
alter function public.record_store_analytics(uuid,text,text) set schema mandiiverse_analytics_rpc;
alter function public.store_analytics_summary(integer) set schema mandiiverse_analytics_rpc;
revoke all on function mandiiverse_analytics_rpc.record_store_analytics(uuid,text,text) from public,anon,authenticated;
revoke all on function mandiiverse_analytics_rpc.store_analytics_summary(integer) from public,anon,authenticated;
grant execute on function mandiiverse_analytics_rpc.record_store_analytics(uuid,text,text) to anon,authenticated;
grant execute on function mandiiverse_analytics_rpc.store_analytics_summary(integer) to authenticated;
create function public.record_store_analytics(p_visitor uuid,p_event text,p_product_id text default null)
returns void language sql security invoker set search_path='' as $$
  select mandiiverse_analytics_rpc.record_store_analytics(p_visitor,p_event,p_product_id);
$$;
create function public.store_analytics_summary(p_days integer default 30)
returns jsonb language sql security invoker set search_path='' as $$
  select mandiiverse_analytics_rpc.store_analytics_summary(p_days);
$$;
revoke all on function public.record_store_analytics(uuid,text,text) from public,anon,authenticated;
revoke all on function public.store_analytics_summary(integer) from public,anon,authenticated;
grant execute on function public.record_store_analytics(uuid,text,text) to anon,authenticated;
grant execute on function public.store_analytics_summary(integer) to authenticated;
create policy analytics_visitors_private on mandiiverse_private.analytics_daily_visitors as restrictive for all to anon,authenticated using(false) with check(false);
create policy analytics_products_private on mandiiverse_private.analytics_product_views as restrictive for all to anon,authenticated using(false) with check(false);
create policy analytics_start_private on mandiiverse_private.analytics_start as restrictive for all to anon,authenticated using(false) with check(false);
commit;
