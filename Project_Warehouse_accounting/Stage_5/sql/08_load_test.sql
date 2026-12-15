-- =====================================================================
-- Файл 08 (дополнительно, к этапу 4): данные в объёме «5 лет» из оценки
-- этапа 1 и замер требований производительности П1–П5.
-- Запускать на отдельной базе после файлов 01–04:
--   createdb warehouse_load
--   psql -d warehouse_load -f 01_schema.sql -f 02_logic.sql -f 03_views_roles.sql -f 04_seed.sql -f 08_load_test.sql
-- Для скорости массовая загрузка идёт с отключёнными триггерами
-- (session_replication_role = replica), остатки batch_stock затем
-- пересчитываются из журнала одним запросом.
-- =====================================================================
SET search_path TO warehouse;
\timing off
SET session_replication_role = replica;
SELECT setseed(0.42);

-- Справочные данные: 80 категорий, 20 000 товаров, 8 складов, 80 зон, 300 поставщиков,
-- 50 000 клиентов, 25 сотрудников
INSERT INTO category (name) SELECT 'Категория ' || g FROM generate_series(7, 80) g;
INSERT INTO product (sku, name, category_id, unit_id, min_stock, shelf_life_days)
SELECT 'SKU-' || lpad(g::text, 6, '0'),
       (ARRAY['Кабель','Наушники','Чайник','Кофе','Шампунь','Лампа','Мышь','Фильтр'])[1 + g % 8] || ' модель ' || g,
       1 + g % 80, 1 + g % 3, 10 + g % 40, CASE WHEN g % 5 = 0 THEN 365 END
FROM generate_series(16, 20000) g;
INSERT INTO warehouse (name, address, capacity)
SELECT 'Склад №' || g, 'Город, ул. Складская, ' || g, 10000 FROM generate_series(4, 8) g;
INSERT INTO storage_zone SELECT w, z, 'Зона ' || z, 1 + z % 5 FROM generate_series(1, 8) w, generate_series(11, 18) z;
INSERT INTO supplier (name, inn) SELECT 'Поставщик ' || g, lpad((7700000000 + g)::text, 10, '0') FROM generate_series(7, 300) g;
INSERT INTO client (last_name, first_name, phone)
SELECT 'Клиент' || g, 'Имя', '+79' || lpad(g::text, 9, '0') FROM generate_series(14, 50000) g;
INSERT INTO employee (personnel_no, last_name, first_name, position_id, warehouse_id)
SELECT 'K-' || lpad(g::text, 3, '0'), 'Кладовщик' || g, 'Имя', 2, 1 + g % 8 FROM generate_series(10, 30) g;

-- 12 000 поставок × 10 позиций = 120 000 партий за 5 лет
INSERT INTO supply (supply_no, supply_date, supplier_id, warehouse_id, employee_id, is_posted)
SELECT 'L-' || g, date '2021-12-01' + (g * 1826 / 12000), 1 + g % 300, 1 + g % 8, 2, true
FROM generate_series(1, 12000) g;
INSERT INTO batch (supply_id, line_no, product_id, quantity, purchase_price, expires_on)
SELECT s.supply_id, l, 1 + abs(hashint4(s.supply_id * 10 + l)) % 20000, 1000, 100 + l, NULL
FROM supply s, generate_series(1, 10) l WHERE s.supply_no LIKE 'L-%';

-- 600 000 заказов, 1 500 000 строк; последние 300 заказов активные (новый/собран)
INSERT INTO customer_order (order_no, created_at, shipped_at, client_id, warehouse_id, employee_id, status_id)
SELECT 'O-' || g, ts, CASE WHEN g <= 599700 THEN ts + interval '1 day' END,
       1 + g % 50000, 1 + g % 8, 1,
       CASE WHEN g <= 599700 THEN status_id('отгружен') WHEN g % 2 = 0 THEN status_id('новый') ELSE status_id('собран') END
FROM (SELECT g, timestamptz '2021-12-01' + (g * interval '263 seconds') AS ts FROM generate_series(1, 600000) g) x;
INSERT INTO order_line (order_id, line_no, product_id, quantity, sale_price)
SELECT o.order_id, l, 1 + abs(hashint4(o.order_id * 3 + l)) % 20000, 1, 500
FROM customer_order o, generate_series(1, 3) l
WHERE o.order_no LIKE 'O-%' AND (l <= 2 OR o.order_id % 2 = 0)
ON CONFLICT DO NOTHING;                               -- редкие совпадения товара в одном заказе

-- Журнал: 120 000 приходов + отгрузки по строкам отгруженных заказов + корректировки ≈ 3 000 000
INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, op_at, employee_id, comment)
SELECT b.supply_id, b.line_no, s.warehouse_id, b.quantity, op_type_id('приход'), s.supply_date, 2, 'load'
FROM batch b JOIN supply s USING (supply_id) WHERE s.supply_no LIKE 'L-%';

-- отгрузка: каждая строка отгруженного заказа списывается из партии того же товара
WITH pb AS (SELECT DISTINCT ON (product_id) product_id, supply_id, line_no
            FROM batch WHERE supply_id > 10 ORDER BY product_id, supply_id)
INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, op_at, employee_id, order_id, order_line_no)
SELECT pb.supply_id, pb.line_no, o.warehouse_id, -l.quantity, op_type_id('отгрузка'), o.shipped_at, 2, l.order_id, l.line_no
FROM order_line l JOIN customer_order o USING (order_id) JOIN pb USING (product_id)
WHERE o.shipped_at IS NOT NULL
ORDER BY o.shipped_at;

INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, op_at, employee_id, comment)
SELECT b.supply_id, b.line_no, s.warehouse_id, -1, op_type_id('корректировка'),
       s.supply_date + (k || ' days')::interval, 2, 'инвентаризация'
FROM batch b JOIN supply s USING (supply_id), generate_series(1, 12) k
WHERE s.supply_no LIKE 'L-%';

SET session_replication_role = origin;

-- Остатки из журнала
TRUNCATE batch_stock;
INSERT INTO batch_stock (supply_id, line_no, warehouse_id, product_id, quantity)
SELECT m.supply_id, m.batch_line_no, m.warehouse_id, b.product_id, SUM(m.quantity)
FROM stock_movement m JOIN batch b ON b.supply_id = m.supply_id AND b.line_no = m.batch_line_no
GROUP BY m.supply_id, m.batch_line_no, m.warehouse_id, b.product_id
HAVING SUM(m.quantity) >= 0;
VACUUM ANALYZE;

SELECT 'Объёмы' AS "что", (SELECT count(*) FROM product) AS product, (SELECT count(*) FROM batch) AS batch,
       (SELECT count(*) FROM customer_order) AS orders, (SELECT count(*) FROM order_line) AS order_lines,
       (SELECT count(*) FROM stock_movement) AS movements, (SELECT count(*) FROM batch_stock) AS batch_stock;

-- ---------------------------------------------------------------------
-- Замеры (EXPLAIN ANALYZE, время выполнения в конце плана)
-- ---------------------------------------------------------------------
\echo '=== П1: доступные товары категории на складе'
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT * FROM find_available(17, 2);

\echo '=== П1: поиск по части названия'
EXPLAIN (ANALYZE, COSTS OFF)
SELECT * FROM find_available(17, 2, 'модель 1');

\echo '=== П3: доступный остаток товара на складе'
EXPLAIN (ANALYZE, COSTS OFF) SELECT available_qty(1234, 3);

\echo '=== П4: движения за квартал'
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT t.name, m.warehouse_id, count(*), SUM(m.quantity)
FROM stock_movement m JOIN operation_type t USING (op_type_id)
WHERE m.op_at >= '2025-01-01' AND m.op_at < '2025-04-01'
GROUP BY t.name, m.warehouse_id;

\echo '=== П5: товары с низким остатком'
EXPLAIN (ANALYZE, COSTS OFF) SELECT count(*) FROM v_low_stock;

\echo '=== Размеры'
SELECT relname, pg_size_pretty(pg_total_relation_size(oid)) AS total
FROM pg_class WHERE relnamespace = 'warehouse'::regnamespace AND relkind = 'r'
ORDER BY pg_total_relation_size(oid) DESC LIMIT 6;
