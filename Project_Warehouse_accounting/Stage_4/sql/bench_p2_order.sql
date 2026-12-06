\set p1 random(1, 20000)
\set wh random(1, 8)
BEGIN;
WITH o AS (INSERT INTO warehouse.customer_order (order_no, client_id, warehouse_id, employee_id)
           VALUES ('B-' || :client_id || '-' || random()::text, 1 + :p1 % 50000, :wh, 1) RETURNING order_id)
SELECT order_id FROM o \gset
SELECT warehouse.available_qty(:p1, :wh) AS av \gset
INSERT INTO warehouse.order_line SELECT :order_id, 1, :p1, 1, 500 WHERE :av >= 1;
COMMIT;
