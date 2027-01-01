-- First-party, daily browser analytics. No customer information or cross-day identifier.
begin;
create table mandiiverse_private.analytics_daily_visitors (
  day date not null,
  visitor_key uuid not null,
  checkout_opened boolean not null default false,
  order_created boolean not null default false,
  primary key (day, visitor_key)
);
create table mandiiverse_private.analytics_product_views (
  day date not null,
  visitor_key uuid not null,
  product_id text not null,
  product_name text not null,
  primary key (day, visitor_key, product_id)
);
create table mandiiverse_private.analytics_start (
  singleton boolean primary key default true check (singleton),
  started_at timestamptz not null
);
alter table mandiiverse_private.analytics_daily_visitors enable row level security;
alter table mandiiverse_private.analytics_product_views enable row level security;
alter table mandiiverse_private.analytics_start enable row level security;
revoke all on mandiiverse_private.analytics_daily_visitors, mandiiverse_private.analytics_product_views, mandiiverse_private.analytics_start from public, anon, authenticated;

-- Only accepts known event names, a random daily token and (for product views)
-- an existing product ID. No arbitrary writes or customer/order identifiers.
create function public.record_store_analytics(p_visitor uuid, p_event text, p_product_id text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_day date := (pg_catalog.now() at time zone 'Asia/Kolkata')::date;
  v_name text;
begin
  if p_visitor is null or p_event is null or p_event not in ('visit','product','checkout_opened','order_created') then
    return;
  end if;
  if public.is_store_seller() then return; end if;
  if p_event = 'product' then
    if p_product_id is null or char_length(p_product_id)>200 then return; end if;
    select name into v_name from public.products where id=p_product_id;
    if not found then return; end if;
  end if;
  insert into mandiiverse_private.analytics_start(singleton,started_at)
  values(true,pg_catalog.now()) on conflict(singleton) do nothing;
  insert into mandiiverse_private.analytics_daily_visitors(day,visitor_key,checkout_opened,order_created)
  values(v_day,p_visitor,p_event in ('checkout_opened','order_created'),p_event='order_created')
  on conflict(day,visitor_key) do update set
    checkout_opened=analytics_daily_visitors.checkout_opened or excluded.checkout_opened,
    order_created=analytics_daily_visitors.order_created or excluded.order_created
  where (excluded.checkout_opened and not analytics_daily_visitors.checkout_opened)
     or (excluded.order_created and not analytics_daily_visitors.order_created);
  if p_event='product' then
    insert into mandiiverse_private.analytics_product_views(day,visitor_key,product_id,product_name)
    values(v_day,p_visitor,p_product_id,left(v_name,300)) on conflict do nothing;
  end if;
end;
$$;
revoke all on function public.record_store_analytics(uuid,text,text) from public, anon, authenticated;
grant execute on function public.record_store_analytics(uuid,text,text) to anon, authenticated;

create function public.store_analytics_summary(p_days integer default 30)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_today date := (pg_catalog.now() at time zone 'Asia/Kolkata')::date;
  v_from date;
  v_started timestamptz;
  v_since timestamptz;
  v_result jsonb;
begin
  if not coalesce(public.is_store_seller(),false) then
    raise exception 'Seller access required' using errcode='42501';
  end if;
  if p_days is null or p_days not in (7,30,90) then p_days:=30; end if;
  v_from:=v_today-(p_days-1);
  select started_at into v_started from mandiiverse_private.analytics_start where singleton;
  if v_started is null then
    return jsonb_build_object('started_at',null,'daily','[]'::jsonb,'top_products','[]'::jsonb,
      'visits',0,'checkout_visits',0,'unfinished_checkout_visits',0,'orders',0,'paid',0,'unpaid_abandoned',0,
      'visitor_conversion',null,'checkout_conversion',null);
  end if;
  v_from:=greatest(v_from,(v_started at time zone 'Asia/Kolkata')::date);
  v_since:=greatest(v_started,v_from::timestamp at time zone 'Asia/Kolkata');
  with date_series as (
    select g::date as day from generate_series(v_from::timestamp,v_today::timestamp,interval '1 day') g
  ), visit_days as (
    select day,count(*) visits,
      count(*) filter (where checkout_opened) checkout_visits,
      count(*) filter (where day<v_today and checkout_opened and not order_created) unfinished
    from mandiiverse_private.analytics_daily_visitors where day between v_from and v_today group by day
  ), order_days as (
    select (created_at at time zone 'Asia/Kolkata')::date as day,count(*) orders,
      count(*) filter (where paid_at is not null) paid,
      count(*) filter (where paid_at is null and payment_proof_at is null and nullif(btrim(payment_reference),'') is null
       and status in ('Pending Payment','Cancelled') and created_at <= pg_catalog.now()-interval '24 hours') unpaid
    from public.orders
    where inventory_items is not null and created_at>=v_since and created_at<((v_today+1)::timestamp at time zone 'Asia/Kolkata')
    group by 1
  ), daily as (
    select d.day,coalesce(v.visits,0) visits,coalesce(v.checkout_visits,0) checkout_visits,
      coalesce(v.unfinished,0) unfinished,coalesce(o.orders,0) orders,coalesce(o.paid,0) paid,
      coalesce(o.unpaid,0) unpaid
    from date_series d left join visit_days v using(day) left join order_days o using(day)
  ), totals as (
    select coalesce(sum(visits),0) visits,coalesce(sum(checkout_visits),0) checkout_visits,
      coalesce(sum(unfinished),0) unfinished,coalesce(sum(orders),0) orders,
      coalesce(sum(paid),0) paid,coalesce(sum(unpaid),0) unpaid from daily
  ), ranked as (
    select v.product_id,coalesce(max(p.name),max(v.product_name)) name,count(*) views
    from mandiiverse_private.analytics_product_views v left join public.products p on p.id=v.product_id
    where v.day between v_from and v_today
    group by v.product_id order by views desc, name, v.product_id limit 15
  )
  select jsonb_build_object(
    'started_at',v_started,'from',v_from,'to',v_today,
    'visits',t.visits,'checkout_visits',t.checkout_visits,'unfinished_checkout_visits',t.unfinished,
    'orders',t.orders,'paid',t.paid,'unpaid_abandoned',t.unpaid,
    'visitor_conversion',round(t.paid*100.0/nullif(t.visits,0),2),
    'checkout_conversion',round(t.paid*100.0/nullif(t.orders,0),2),
    'daily',(select coalesce(jsonb_agg(to_jsonb(d) order by d.day),'[]'::jsonb) from daily d),
    'top_products',(select coalesce(jsonb_agg(to_jsonb(r) order by r.views desc,r.name,r.product_id),'[]'::jsonb) from ranked r)
  ) into v_result from totals t;
  return v_result;
end;
$$;
revoke all on function public.store_analytics_summary(integer) from public, anon, authenticated;
grant execute on function public.store_analytics_summary(integer) to authenticated;
commit;
