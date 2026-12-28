begin;
do $lockdown$
declare f record;
begin
 for f in select p.oid::regprocedure as signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('place_store_order','place_store_order_v2','place_store_order_v3','submit_custom_enquiry','submit_store_review')
 loop
 execute format('revoke execute on function %s from public, anon, authenticated',f.signature);
 execute format('grant execute on function %s to service_role',f.signature);
 end loop;
end
$lockdown$;
commit;