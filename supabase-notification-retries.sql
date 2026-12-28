begin;
create extension if not exists pg_cron;
create or replace function public.retry_pending_store_notifications()
returns void language plpgsql security definer set search_path='' as $$
declare q record;
begin
for q in
 select n.id from public.store_notification_queue n
 left join net._http_response r on r.id=n.request_id
 where n.attempts<5
 and (n.last_attempt is null or n.last_attempt<now()-interval '15 minutes')
 and (n.request_id is null or r.timed_out is true or r.error_msg is not null or r.status_code in (408,429) or r.status_code>=500)
 order by n.created_at limit 20
loop
 begin
 perform public.dispatch_store_notification(q.id);
 exception when others then
 raise warning 'Notification retry dispatch failed';
 end;
end loop;
end $$;
revoke all on function public.retry_pending_store_notifications() from public,anon,authenticated;
select cron.schedule('mandiiverse-notification-retries','*/15 * * * *','select public.retry_pending_store_notifications();');
commit;