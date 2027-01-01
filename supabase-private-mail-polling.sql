-- Stage a private Apps Script worker; the live sender is unchanged until enabled.
begin;
create schema mandiiverse_mail_rpc;
revoke all on schema mandiiverse_mail_rpc from public;
grant usage on schema mandiiverse_mail_rpc to anon;
create table mandiiverse_private.mail_worker_config (
 singleton boolean primary key default true check (singleton),
 token_hash text check (token_hash is null or token_hash ~ '^[0-9a-f]{64}$'),
 enabled boolean not null default false,
 cutover_queue_id bigint,
 enabled_at timestamptz,
 last_poll_at timestamptz
);
insert into mandiiverse_private.mail_worker_config(singleton) values(true);
create table mandiiverse_private.mail_poll_jobs (
 id uuid primary key default gen_random_uuid(),
 queue_id bigint unique references public.store_notification_queue(id),
 test_only boolean not null default false,
 check ((test_only and queue_id is null) or (not test_only and queue_id is not null)),
 state text not null default 'queued' check(state in ('queued','leased','sent','failed')),
 attempts integer not null default 0 check(attempts>=0),
 last_attempt timestamptz,
 next_attempt timestamptz not null default now(),
 lease_id uuid,
 lease_until timestamptz,
 last_error text,
 sent_count integer,
 skipped_count integer,
 created_at timestamptz not null default now(),
 sent_at timestamptz
);
create index mail_poll_jobs_ready on mandiiverse_private.mail_poll_jobs(state,next_attempt,created_at);
alter table mandiiverse_private.mail_worker_config enable row level security;
alter table mandiiverse_private.mail_poll_jobs enable row level security;
revoke all on mandiiverse_private.mail_worker_config,mandiiverse_private.mail_poll_jobs from public,anon,authenticated;
create policy mail_worker_config_private on mandiiverse_private.mail_worker_config as restrictive for all to anon,authenticated using(false) with check(false);
create policy mail_poll_jobs_private on mandiiverse_private.mail_poll_jobs as restrictive for all to anon,authenticated using(false) with check(false);

-- The only worker credential is a 256-bit random token held in Apps Script
-- properties. Supabase stores its SHA-256 verifier; callers cannot read either table.
create function mandiiverse_mail_rpc.worker_token_valid(p_token text)
returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(length(p_token)=64 and p_token ~ '^[0-9a-f]{64}$'
   and exists(select 1 from mandiiverse_private.mail_worker_config
     where singleton and token_hash=encode(extensions.digest(p_token,'sha256'),'hex')),false);
$$;
revoke all on function mandiiverse_mail_rpc.worker_token_valid(text) from public,anon,authenticated;
create function mandiiverse_mail_rpc.claim(p_token text,p_limit integer default 5)
returns jsonb language plpgsql security definer set search_path='' as $$
declare cfg mandiiverse_private.mail_worker_config%rowtype; result jsonb;
begin
 if not mandiiverse_mail_rpc.worker_token_valid(p_token) then raise exception 'Unauthorized worker' using errcode='42501'; end if;
 select * into cfg from mandiiverse_private.mail_worker_config where singleton for update;
 update mandiiverse_private.mail_worker_config set last_poll_at=now() where singleton;
 -- Backfill events if the trigger could not enqueue at checkout; only new events after cutover.
 if cfg.enabled then
   insert into mandiiverse_private.mail_poll_jobs(queue_id)
   select q.id from public.store_notification_queue q where q.id>cfg.cutover_queue_id
   on conflict(queue_id) do nothing;
 end if;
 update mandiiverse_private.mail_poll_jobs
 set state='failed',last_error='lease_expired',lease_id=null,lease_until=null
 where state='leased' and lease_until<now() and attempts>=5;
 with ready as (
   select j.id from mandiiverse_private.mail_poll_jobs j
   where (j.test_only or cfg.enabled) and j.attempts<5
     and ((j.state in ('queued','failed') and j.next_attempt<=now())
       or (j.state='leased' and j.lease_until<now()))
   order by j.created_at,j.id for update skip locked
   limit greatest(1,least(coalesce(p_limit,5),5))
 ), claimed as (
   update mandiiverse_private.mail_poll_jobs j
   set state='leased',lease_id=gen_random_uuid(),lease_until=now()+interval '10 minutes',attempts=j.attempts+1,last_attempt=now()
   from ready where j.id=ready.id returning j.*
 )
 select coalesce(jsonb_agg(jsonb_build_object(
   'job_id',j.id,'lease_id',j.lease_id,
   'payload',case when j.test_only then jsonb_build_object('event','delivery_test','event_id','private-mail-test:'||j.id::text)
   else jsonb_build_object(
      'event',q.payload->>'event','event_id','queue:'||q.id::text,
      'seller_only',coalesce(q.payload->'seller_only','false'::jsonb),
      'refund_confirmed',coalesce(q.payload->'refund_confirmed','false'::jsonb),
      'order',jsonb_build_object('id',q.payload->'order'->'id','name',q.payload->'order'->'name',
        'email',q.payload->'order'->'email','items',q.payload->'order'->'items',
        'total',q.payload->'order'->'total','tracking',q.payload->'order'->'tracking','rating',q.payload->'order'->'rating')
   ) end)), '[]'::jsonb) into result
 from claimed j left join public.store_notification_queue q on q.id=j.queue_id;
 return result;
end;
$$;
create function mandiiverse_mail_rpc.finish(p_token text,p_job_id uuid,p_lease_id uuid,p_ok boolean,p_sent integer default 0,p_skipped integer default 0,p_error text default null)
returns boolean language plpgsql security definer set search_path='' as $$
declare affected integer;
begin
 if not mandiiverse_mail_rpc.worker_token_valid(p_token) then raise exception 'Unauthorized worker' using errcode='42501'; end if;
 if p_ok is null or p_sent is null or p_skipped is null or p_sent<0 or p_sent>2 or p_skipped<0 or p_skipped>2 or p_sent+p_skipped>2 then raise exception 'Invalid delivery result'; end if;
 update mandiiverse_private.mail_poll_jobs
 set state=case when p_ok then 'sent' else 'failed' end,
     sent_count=case when p_ok then p_sent else null end,skipped_count=case when p_ok then p_skipped else null end,
     sent_at=case when p_ok then now() else null end,
     last_error=case when p_ok then null when p_error in ('quota','invalid_payload','send_failed','lease_expired') then p_error else 'send_failed' end,
     next_attempt=now()+interval '15 minutes',
     lease_id=null,lease_until=null
 where id=p_job_id and lease_id=p_lease_id and state='leased';
 get diagnostics affected=row_count;
 return affected=1;
end;
$$;
revoke all on function mandiiverse_mail_rpc.claim(text,integer),mandiiverse_mail_rpc.finish(text,uuid,uuid,boolean,integer,integer,text) from public,anon,authenticated;
grant execute on function mandiiverse_mail_rpc.claim(text,integer),mandiiverse_mail_rpc.finish(text,uuid,uuid,boolean,integer,integer,text) to anon;
create function public.claim_mandiiverse_mail(p_token text,p_limit integer default 5)
returns jsonb language sql security invoker set search_path='' as $$
 select mandiiverse_mail_rpc.claim(p_token,p_limit)
$$;
create function public.finish_mandiiverse_mail(p_token text,p_job_id uuid,p_lease_id uuid,p_ok boolean,p_sent integer default 0,p_skipped integer default 0,p_error text default null)
returns boolean language sql security invoker set search_path='' as $$
 select mandiiverse_mail_rpc.finish(p_token,p_job_id,p_lease_id,p_ok,p_sent,p_skipped,p_error)
$$;
revoke all on function public.claim_mandiiverse_mail(text,integer),public.finish_mandiiverse_mail(text,uuid,uuid,boolean,integer,integer,text) from public,anon,authenticated;
grant execute on function public.claim_mandiiverse_mail(text,integer),public.finish_mandiiverse_mail(text,uuid,uuid,boolean,integer,integer,text) to anon;

-- Keep the old service active during staging; even on rollback, jobs already
-- registered with the private worker never fall back to the old sender.
create or replace function public.dispatch_store_notification(p_queue_id bigint)
returns void language plpgsql security definer set search_path='' as $$
declare q public.store_notification_queue%rowtype; endpoint text; token text; req bigint; cfg mandiiverse_private.mail_worker_config%rowtype;
begin
 select * into q from public.store_notification_queue where id=p_queue_id for update;
 if not found then return; end if;
 select * into cfg from mandiiverse_private.mail_worker_config where singleton;
 if cfg.enabled then
   if q.id>cfg.cutover_queue_id then insert into mandiiverse_private.mail_poll_jobs(queue_id) values(q.id) on conflict(queue_id) do nothing; end if;
   return;
 end if;
 if exists(select 1 from mandiiverse_private.mail_poll_jobs where queue_id=q.id) then return; end if;
 if q.attempts>=5 or (q.last_attempt is not null and q.last_attempt>now()-interval '5 minutes') then return; end if;
 select decrypted_secret into endpoint from vault.decrypted_secrets where name='notification_url' limit 1;
 select decrypted_secret into token from vault.decrypted_secrets where name='notification_secret' limit 1;
 if endpoint is null or token is null then raise exception 'Notification configuration missing'; end if;
 select net.http_post(url:=endpoint,headers:='{"Content-Type":"application/json"}'::jsonb,body:=q.payload||jsonb_build_object('secret',token,'event_id',q.order_id||':'||q.event_name),timeout_milliseconds:=15000) into req;
 update public.store_notification_queue set attempts=attempts+1,request_id=req,last_attempt=now() where id=q.id;
end $$;
revoke all on function public.dispatch_store_notification(bigint) from public,anon,authenticated;

create or replace function public.retry_pending_store_notifications()
returns void language plpgsql security definer set search_path='' as $$
declare q record;
begin
 if exists(select 1 from mandiiverse_private.mail_worker_config where singleton and enabled) then return; end if;
 for q in
  select n.id from public.store_notification_queue n left join net._http_response r on r.id=n.request_id
  where not exists(select 1 from mandiiverse_private.mail_poll_jobs j where j.queue_id=n.id)
    and n.attempts<5 and (n.last_attempt is null or n.last_attempt<now()-interval '15 minutes')
    and (n.request_id is null or r.timed_out is true or r.error_msg is not null
     or r.status_code in (408,429) or r.status_code>=500
     or (n.payload->>'notification_version'='2' and r.status_code=200 and r.content ~ '"success"[[:space:]]*:[[:space:]]*false')
     or (r.id is null and n.payload->>'notification_version'='2' and n.created_at>now()-interval '24 hours'))
   order by n.created_at limit 20
 loop
  begin perform public.dispatch_store_notification(q.id); exception when others then raise warning 'Notification retry dispatch failed'; end;
 end loop;
end $$;
revoke all on function public.retry_pending_store_notifications() from public,anon,authenticated;

create or replace function public.retry_store_notification(p_queue_id bigint)
returns void language plpgsql security definer set search_path='' as $$
declare cfg mandiiverse_private.mail_worker_config%rowtype; j mandiiverse_private.mail_poll_jobs%rowtype; q public.store_notification_queue%rowtype;
begin
 if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
 select * into cfg from mandiiverse_private.mail_worker_config where singleton;
 if not cfg.enabled then perform public.dispatch_store_notification(p_queue_id); return; end if;
 select * into q from public.store_notification_queue where id=p_queue_id for update;
 if not found then raise exception 'Notification not found'; end if;
 select * into j from mandiiverse_private.mail_poll_jobs where queue_id=p_queue_id for update;
 if found then
   if j.state='sent' then raise exception 'This notification was already accepted by Gmail'; end if;
   if j.state='leased' and j.lease_until>=now() then raise exception 'Notification is currently being sent'; end if;
   update mandiiverse_private.mail_poll_jobs set state='queued',attempts=0,next_attempt=now(),lease_id=null,lease_until=null,last_error=null where id=j.id;
 else
   if q.id<=cfg.cutover_queue_id and q.attempts>0 then raise exception 'Historical notification was attempted before the migration; automatic resend is disabled to prevent duplicate customer emails'; end if;
   insert into mandiiverse_private.mail_poll_jobs(queue_id) values(q.id) on conflict(queue_id) do nothing;
 end if;
end $$;
revoke all on function public.retry_store_notification(bigint) from public,anon,authenticated;
grant execute on function public.retry_store_notification(bigint) to authenticated;

create or replace function public.list_store_notifications()
returns table(queue_id bigint,order_id text,event_name text,attempts integer,last_attempt timestamptz,http_status integer,transport_error text)
language plpgsql security definer set search_path='' as $$
begin
 if not public.is_store_seller() then raise exception 'Unauthorized'; end if;
 return query select q.id,q.order_id,q.event_name,coalesce(j.attempts,q.attempts),coalesce(j.last_attempt,q.last_attempt),
   case when j.state='sent' then 200 when j.state='failed' then 500 when j.id is not null then null else r.status_code end,
   case when j.state='sent' then 'Mandiiverse Gmail accepted the email(s)'
        when j.state='queued' then 'Queued for private mail sender'
        when j.state='leased' then 'Claimed by private mail sender'
        when j.state='failed' then case when j.attempts>=5 then 'Private sender: retries exhausted' else 'Private sender: will retry' end||coalesce(' ('||j.last_error||')','')
        else r.error_msg end
 from public.store_notification_queue q
 left join mandiiverse_private.mail_poll_jobs j on j.queue_id=q.id
 left join net._http_response r on r.id=q.request_id
 order by q.created_at desc limit 100;
end $$;
revoke all on function public.list_store_notifications() from public,anon,authenticated;
grant execute on function public.list_store_notifications() to authenticated;
commit;
