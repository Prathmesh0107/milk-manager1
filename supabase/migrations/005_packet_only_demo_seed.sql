-- Packet-only demo dataset. Forward-only: run AFTER 001-004. Changes no existing rows and no schema used by real data.
-- Loose-milk support is untouched; only what load_demo_data() creates is different.
-- An already loaded OLD batch is not replaced automatically: remove it in the app first, then load again.

-- 1. Anything created on top of a demo parent (payment, bill, delivery... recorded while demonstrating) is demo too,
--    otherwise remove_demo_data() would refuse after the first live demonstration.
--    Real parents have no demo tag, so real records are never tagged; a real record pointing at a demo PRODUCT still blocks removal.
create or replace function public.inherit_demo_batch() returns trigger language plpgsql security definer set search_path = public as $$
declare j jsonb := to_jsonb(new); v uuid;
begin
  if new.demo_batch_id is not null then return new; end if;
  case tg_table_name
    when 'payment_reversals' then select demo_batch_id into v from payments where id = (j->>'payment_id')::uuid;
    when 'monthly_bill_items' then select demo_batch_id into v from monthly_bills where id = (j->>'bill_id')::uuid;
    when 'delivery_items' then select demo_batch_id into v from delivery_records where id = (j->>'delivery_id')::uuid;
    when 'stock_entries' then select demo_batch_id into v from products where id = (j->>'product_id')::uuid;
    else select demo_batch_id into v from customers where id = (j->>'customer_id')::uuid;
  end case;
  new.demo_batch_id := v;
  return new;
end $$;
revoke all on function inherit_demo_batch() from public, anon, authenticated;

-- "t_zz_" fires AFTER the guard triggers, so a payment made in the app is still checked like a real one before it is tagged.
do $$ declare t text; begin
  foreach t in array array['payments','monthly_bills','monthly_bill_items','delivery_records','delivery_items',
                           'customer_product_plans','stock_entries','whatsapp_logs'] loop
    execute format('create trigger t_zz_demo before insert on %I for each row execute function inherit_demo_batch()', t);
  end loop; end $$;

-- 2. The new seed: 3 packet products, 9 fictional customers, last month + this month to date.
create or replace function public.load_demo_data(p_business uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid(); b uuid; d0 date := ist_today(); m0 date := date_trunc('month', ist_today())::date;
  pm date := (date_trunc('month', ist_today()) - interval '1 month')::date;
  members uuid[]; cid uuid; c record; res jsonb; v_bill uuid; total int; paid int;
  p_c5 uuid; p_b5 uuid; p_c1 uuid;
begin
  if uid is null or not is_owner(p_business) then raise exception 'Only the business owner can load demo data'; end if;
  insert into demo_batches(business_id, created_by) values (p_business, uid)
    on conflict (business_id) where removed_at is null do nothing returning id into b;
  if b is null then
    select id into b from demo_batches where business_id = p_business and removed_at is null;
    return jsonb_build_object('created', false, 'batch_id', b);
  end if;
  select coalesce(array_agg(user_id order by created_at, id), '{}') into members from business_members where business_id = p_business and active;
  if cardinality(members) = 0 then raise exception 'No active staff in this business'; end if;

  insert into products(business_id,name,category,unit,packet_ml,price_paise,demo_batch_id)
    values (p_business,'Demo: Cow Milk 500 ml Packet','Cow','packet',500,3000,b) returning id into p_c5;
  insert into products(business_id,name,category,unit,packet_ml,price_paise,demo_batch_id)
    values (p_business,'Demo: Buffalo Milk 500 ml Packet','Buffalo','packet',500,4000,b) returning id into p_b5;
  insert into products(business_id,name,category,unit,packet_ml,price_paise,demo_batch_id)
    values (p_business,'Demo: Cow Milk 1 Litre Packet','Cow','packet',1000,5800,b) returning id into p_c1;

  for c in select * from (values
    (1,'Rahul Sharma', 'Shivaji Nagar','en','monthly','actual',null::int, 2,0,0),
    (2,'Amit Patil',   'Gandhi Chowk', 'mr','monthly','actual',null,      0,1,0),
    (3,'Sneha Kulkarni','Ausa Road',   'hi','monthly','actual',null,      0,0,1),
    (4,'Vikram Deshmukh','Shivaji Nagar','mr','monthly','fixed',180000,   2,0,0),
    (5,'Priya Jadhav', 'Gandhi Chowk', 'hi','monthly','fixed', 120000,    0,1,0),
    (6,'Suresh Pawar', 'Ausa Road',    'mr','daily',  'actual',null,      1,1,0),
    (7,'Anita More',   'Shivaji Nagar','hi','daily',  'actual',null,      0,0,1),
    (8,'Rajesh Gaikwad','Gandhi Chowk','en','monthly','actual',null,      1,1,0),
    (9,'Kavita Shinde','Ausa Road',    'en','daily',  'actual',null,      1,0,0)
  ) as v(n,name,area,lang,cycle,method,fee,q_c5,q_b5,q_c1) order by n loop
    insert into customers(business_id,name,phone,whatsapp,address,area,landmark,language,billing_cycle,billing_method,fixed_fee_paise,assigned_worker,paused_from,created_by,demo_batch_id)
    values (p_business, c.name, '+91999990000'||c.n, '+91999990000'||c.n, 'Flat '||(100+c.n)||', '||c.area||', Latur', c.area, 'Demo address', c.lang,
      c.cycle, c.method, c.fee, members[1 + c.n % cardinality(members)], case when c.n = 9 then d0 - 3 end, uid, b) returning id into cid;
    insert into customer_product_plans(business_id,customer_id,product_id,daily_qty,price_paise,start_date,demo_batch_id)
      select p_business, cid, pr.id, q.qty, pr.price_paise, pm, b
      from (values (p_c5, c.q_c5), (p_b5, c.q_b5), (p_c1, c.q_c1)) q(pid, qty) join products pr on pr.id = q.pid where q.qty > 0;
  end loop;

  -- Past days are always finished (never PENDING), so last month can be billed. Today: 3 delivered, 5 pending, 1 paused.
  insert into delivery_records(business_id,customer_id,delivery_date,status,worker_id,delivered_at,marked_by,demo_batch_id)
  select p_business, x.id, x.d, x.st, x.assigned_worker,
         case when x.st = 'DELIVERED' then (x.d + time '06:30' + make_interval(mins => x.n)) at time zone 'Asia/Kolkata' end,
         case when x.st <> 'PENDING' then uid end, b
  from (select k.id, k.assigned_worker, right(k.phone,1)::int n, g::date d,
          case when k.paused_from is not null and g::date >= k.paused_from then 'PAUSED'
               when g::date = d0 then case when right(k.phone,1)::int in (1,2,6) then 'DELIVERED' else 'PENDING' end
               when (right(k.phone,1)::int * 5 + extract(day from g)::int) % 13 = 0 then 'ABSENT'
               when (right(k.phone,1)::int * 3 + extract(day from g)::int) % 17 = 0 then 'CUSTOMER_SKIP'
               else 'DELIVERED' end st
        from customers k, generate_series(pm::timestamp, d0::timestamp, interval '1 day') g where k.demo_batch_id = b) x;

  insert into delivery_items(business_id,delivery_id,product_id,planned_qty,actual_qty,rate_paise,unit,demo_batch_id)
  select p_business, r.id, pl.product_id, pl.daily_qty,
    case when r.status <> 'DELIVERED' then 0
         else pl.daily_qty + case when (right(k.phone,1)::int + extract(day from r.delivery_date)::int) % 11 = 0 then 1 else 0 end end,
    pl.price_paise, 'packet', b
  from delivery_records r join customers k on k.id = r.customer_id join customer_product_plans pl on pl.customer_id = k.id
  where r.demo_batch_id = b;

  -- loaded = everything needed + wastage + spare packets (2 today, 1 earlier), so remaining is never negative
  insert into stock_entries(business_id,entry_date,product_id,worker_id,opening_qty,loaded_qty,wastage_qty,notes,created_by,demo_batch_id)
  select p_business, x.d, x.product_id, members[1], 0, x.need + x.w + case when x.d = d0 then 2 else 1 end, x.w, 'Demo stock', uid, b
  from (select r.delivery_date d, i.product_id,
          coalesce(sum(greatest(i.planned_qty, i.actual_qty)) filter (where r.status <> 'PAUSED'), 0)::int need,
          case when r.delivery_date < d0 and extract(day from r.delivery_date)::int % 6 = 0 then 1 else 0 end w
        from delivery_records r join delivery_items i on i.delivery_id = r.id where r.demo_batch_id = b group by r.delivery_date, i.product_id) x;

  -- Last month's bills, computed by the same function the app uses. Rajesh (8) is left unbilled to generate live.
  -- Rahul/Priya fully paid, Amit/Vikram part paid, Sneha unpaid.
  for c in select id, billing_method, right(phone,1)::int n from customers where demo_batch_id = b and billing_cycle = 'monthly' and right(phone,1) <> '8' loop
    res := _compute_bill(c.id, pm); total := (res->>'total_paise')::int;
    insert into monthly_bills(business_id,customer_id,bill_month,method,total_paise,generated_by,delivered_days,absent_days,skip_days,subscription_paise,demo_batch_id)
    values (p_business, c.id, pm, c.billing_method, total, uid, (res->>'delivered_days')::int, (res->>'absent_days')::int, (res->>'skip_days')::int, (res->>'subscription_paise')::int, b)
    returning id into v_bill;
    insert into monthly_bill_items(business_id,bill_id,product_id,product_name,qty,rate_paise,unit,packet_ml,amount_paise,billed,demo_batch_id)
    select p_business, v_bill, l.product_id, l.product_name, l.qty, l.rate_paise, l.unit, l.packet_ml,
           case when c.billing_method = 'actual' then l.amount_paise else 0 end, c.billing_method = 'actual', b
    from jsonb_to_recordset(res->'lines') as l(product_id uuid, product_name text, qty int, rate_paise int, unit text, packet_ml int, amount_paise int);
    paid := case when c.n in (1,5) then total when c.n in (2,4) then (total / 200) * 100 else 0 end;
    if paid > 0 then
      insert into payments(business_id,customer_id,bill_id,amount_paise,method,paid_on,idempotency_key,recorded_by,demo_batch_id)
      values (p_business, c.id, v_bill, paid, case when c.n % 2 = 0 then 'upi' else 'cash' end, least(d0, m0 + 2), 'demo:'||b||':bill:'||v_bill, uid, b);
    end if;
  end loop;

  -- Daily customers pay as they go; only the last 3 days are still owed.
  insert into payments(business_id,customer_id,delivery_id,amount_paise,method,paid_on,idempotency_key,recorded_by,demo_batch_id)
  select p_business, r.customer_id, r.id, sum(i.actual_qty * i.rate_paise)::int, 'cash', r.delivery_date, 'demo:'||b||':del:'||r.id, uid, b
  from delivery_records r join customers k on k.id = r.customer_id join delivery_items i on i.delivery_id = r.id
  where r.demo_batch_id = b and r.status = 'DELIVERED' and k.billing_cycle = 'daily' and r.delivery_date <= d0 - 3
  group by r.id, r.customer_id, r.delivery_date;

  return jsonb_build_object('created', true, 'batch_id', b);
end $$;
revoke all on function load_demo_data(uuid) from public, anon;
grant execute on function load_demo_data(uuid) to authenticated;
