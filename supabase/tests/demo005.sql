-- Packet-only demo seed (005): content, stock, billing, payments, account journey, cleanup. Runs after stage5.sql.
\o /dev/null
truncate t.log;   -- test-only log table
insert into auth.users(id,email) values ('44444444-4444-4444-4444-444444444444','demo-owner'),('55555555-5555-5555-5555-555555555555','demo-worker');
select t.as_user('44444444-4444-4444-4444-444444444444');
select create_business('Demo Dairy','Owner') as b \gset
select t.as_admin();
insert into business_members(business_id,user_id,full_name,role) values (:'b','55555555-5555-5555-5555-555555555555','Worker','worker');
select t.as_user('44444444-4444-4444-4444-444444444444');
-- a real loose-milk product and customer that must survive everything below
insert into products(business_id,name,unit,price_paise) values (:'b','Real loose','ml',6000);
insert into customers(business_id,name,phone,whatsapp,address,billing_cycle,billing_method,language) values (:'b','Real Person','+919876543210','+919876543210','x','monthly','actual','en');
select id as real from customers where name='Real Person' \gset
select to_char(date_trunc('month', ist_today()) - interval '1 month','YYYY-MM-DD') as pm \gset
select extract(year from :'pm'::date)::int as py, extract(month from :'pm'::date)::int as pmn \gset

select t.ok((load_demo_data(:'b')->>'created')::boolean, 'demo loads');
select t.ok(not (load_demo_data(:'b')->>'created')::boolean, 'second load is a no-op');
select t.ok((select count(*) from customers where demo_batch_id is not null)=9 and (select count(*) from products where demo_batch_id is not null)=3, '9 customers, 3 products, not duplicated');
select t.ok(not exists(select 1 from products where demo_batch_id is not null and unit<>'packet'), 'no loose demo products');
select t.ok(not exists(select 1 from customer_product_plans l join products p on p.id=l.product_id where l.demo_batch_id is not null and p.unit<>'packet'), 'no loose demo plans');
select t.ok(not exists(select 1 from delivery_items where demo_batch_id is not null and unit<>'packet'), 'no loose demo deliveries');
select t.ok(not exists(select 1 from stock_entries s join products p on p.id=s.product_id where s.demo_batch_id is not null and p.unit<>'packet'), 'no loose demo stock');
select t.ok(not exists(select 1 from monthly_bill_items where demo_batch_id is not null and unit<>'packet'), 'no loose demo bill lines');
select t.ok((select count(distinct status) from delivery_records where demo_batch_id is not null)=5, 'delivered, absent, skip, pending and paused present');
select t.ok((select count(*) from delivery_records where status='PENDING' and delivery_date=ist_today())=5, '5 pending today');
select t.ok(not exists(select 1 from delivery_records where status='PENDING' and delivery_date<ist_today()), 'no unfinished past days');
select t.ok(not exists(
  select 1 from stock_entries s where s.demo_batch_id is not null and s.loaded_qty - s.wastage_qty
    - (select coalesce(sum(i.actual_qty),0) from delivery_items i join delivery_records r on r.id=i.delivery_id where r.business_id=s.business_id and r.delivery_date=s.entry_date and i.product_id=s.product_id and r.status='DELIVERED') < 0), 'packet stock never negative');
select t.ok((select string_agg(payment_status, ',' order by c.phone) from monthly_bill_balances v join customers c on c.id=v.customer_id)='PAID,PARTIAL,UNPAID,PARTIAL,PAID', 'paid / part / unpaid bills');
select t.ok((select bool_and(m.total_paise = (select sum(i.actual_qty*i.rate_paise) from delivery_records r join delivery_items i on i.delivery_id=r.id
   where r.customer_id=m.customer_id and r.status='DELIVERED' and r.delivery_date >= m.bill_month and r.delivery_date < m.bill_month + interval '1 month')) from monthly_bills m where method='actual'), 'actual bills = delivered packets x saved rate');
select t.ok((select array_agg(total_paise order by total_paise) from monthly_bills where method='fixed')=array[120000,180000], 'fixed bills = agreed fee');

-- live demonstration: deliver, generate the missing bill, pay part of it
select id as raj from customers where name='Rajesh Gaikwad' \gset
select id as rec from delivery_records where status='PENDING' order by id limit 1 \gset
update delivery_records set status='DELIVERED', delivered_at=now() where id=:'rec';
update delivery_items set actual_qty=planned_qty where delivery_id=:'rec';
select generate_monthly_bill(:'raj', :py, :pmn)->>'bill_id' as nb \gset
select t.ok((select demo_batch_id is not null from monthly_bills where id=:'nb') and not exists(select 1 from monthly_bill_items where bill_id=:'nb' and demo_batch_id is null), 'bill generated live is tagged demo');
select t.fails(format($$select record_payment(%L, 100000000, 'cash', ist_today(), null, null, 'x0')$$, :'nb'), 'more than the outstanding', 'overpayment refused on a demo bill');
select record_payment(:'nb', 1000, 'cash', ist_today(), null, null, 'x1');
select t.ok((select balance_paise = total_paise - 1000 and payment_status='PARTIAL' from monthly_bill_balances where bill_id=:'nb'), 'live partial payment updates the balance');
select id as daily from customers where name='Anita More' \gset
insert into payments(business_id,customer_id,amount_paise,method,paid_on,idempotency_key) values (:'b', :'daily', 100, 'cash', ist_today(), 'x2');
select t.ok((select demo_batch_id is not null from payments where idempotency_key='x2'), 'payment for a demo customer is tagged demo');
insert into payments(business_id,customer_id,amount_paise,method,paid_on,idempotency_key) values (:'b', :'real', 100, 'cash', ist_today(), 'real-pay');
select t.ok((select demo_batch_id is null from payments where idempotency_key='real-pay'), 'payment for a real customer is never tagged');

select t.as_user('55555555-5555-5555-5555-555555555555');
select t.fails(format('select load_demo_data(%L)', :'b'), 'owner', 'worker cannot load demo data');
select t.fails(format('select remove_demo_data(%L)', :'b'), 'owner', 'worker cannot remove demo data');
select t.fails(format('select generate_monthly_bill(%L, %s, %s)', :'raj', :py, :pmn), 'Not allowed', 'worker cannot bill');
select t.as_user('44444444-4444-4444-4444-444444444444');

-- a real record that points at a demo product still blocks removal
select id as dp from products where demo_batch_id is not null limit 1 \gset
insert into customer_product_plans(business_id,customer_id,product_id,daily_qty,price_paise,start_date) values (:'b', :'real', :'dp', 1, 3000, ist_today());
select t.fails(format('select remove_demo_data(%L)', :'b'), 'Real records are linked', 'real plan on a demo product blocks removal');
select t.ok((select count(*) from customers where demo_batch_id is not null)=9, 'refusal deleted nothing');
delete from customer_product_plans where customer_id=:'real';
select t.as_admin(); delete from customer_product_plans where customer_id=:'real'; select t.as_user('44444444-4444-4444-4444-444444444444');
select t.ok((remove_demo_data(:'b')->>'removed')::boolean, 'removal succeeds after live demo activity');
select t.ok((select count(*) from customers)=1 and (select count(*) from products)=1 and (select count(*) from payments)=1 and (select count(*) from monthly_bills)=0
  and (select count(*) from delivery_records)=0 and (select count(*) from stock_entries)=0, 'only the real records remain');
select t.ok((load_demo_data(:'b')->>'created')::boolean, 'can be loaded again');
select t.as_admin();
\o
\pset tuples_only on
select 'DEMO SEED CHECKS PASSED: ' || count(*) from t.log;
