-- =====================================================================
-- Файл 03: представления для отчётов (VIEW) и роли пользователей (DCL)
-- =====================================================================
SET search_path TO warehouse;

-- П1, П3: остаток, резерв и доступное количество по товару и складу
CREATE VIEW v_product_stock AS
WITH stock AS (
    SELECT product_id, warehouse_id, SUM(quantity) AS on_hand
    FROM batch_stock WHERE quantity > 0
    GROUP BY product_id, warehouse_id
), reserve AS (
    SELECT l.product_id, o.warehouse_id, SUM(l.quantity) AS reserved
    FROM customer_order o
    JOIN order_status s ON s.status_id = o.status_id AND s.reserves_stock
    JOIN order_line l ON l.order_id = o.order_id
    WHERE o.shipped_at IS NULL
    GROUP BY l.product_id, o.warehouse_id
)
SELECT p.product_id, p.sku, p.name, p.category_id, st.warehouse_id,
       st.on_hand, COALESCE(r.reserved, 0) AS reserved,
       st.on_hand - COALESCE(r.reserved, 0) AS available
FROM stock st
JOIN product p USING (product_id)
LEFT JOIN reserve r USING (product_id, warehouse_id);

-- П5: товары с остатком ниже минимального (по всем складам)
CREATE VIEW v_low_stock AS
SELECT p.product_id, p.sku, p.name, p.min_stock,
       COALESCE(SUM(bs.quantity), 0) AS on_hand
FROM product p
LEFT JOIN batch_stock bs ON bs.product_id = p.product_id AND bs.quantity > 0
GROUP BY p.product_id
HAVING COALESCE(SUM(bs.quantity), 0) < p.min_stock;

-- Сумма заказа — производный атрибут
CREATE VIEW v_order_total AS
SELECT o.order_id, o.order_no, s.name AS status, SUM(l.quantity * l.sale_price) AS total
FROM customer_order o
JOIN order_status s USING (status_id)
JOIN order_line l USING (order_id)
GROUP BY o.order_id, o.order_no, s.name;

-- П4: читаемый журнал движений
CREATE VIEW v_movement_journal AS
SELECT m.movement_id, m.op_at, t.name AS operation, w.name AS warehouse,
       p.sku, p.name AS product, m.quantity, u.code AS unit,
       m.supply_id, m.batch_line_no, m.order_id, m.order_line_no,
       e.last_name || ' ' || e.first_name AS employee, m.comment
FROM stock_movement m
JOIN operation_type t USING (op_type_id)
JOIN warehouse w USING (warehouse_id)
JOIN batch b ON b.supply_id = m.supply_id AND b.line_no = m.batch_line_no
JOIN product p ON p.product_id = b.product_id
JOIN unit u ON u.unit_id = p.unit_id
JOIN employee e ON e.employee_id = m.employee_id;

-- ---------------------------------------------------------------------
-- Роли (по ролям пользователей этапа 1)
-- ---------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'wh_manager')     THEN CREATE ROLE wh_manager NOLOGIN; END IF;
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'wh_storekeeper') THEN CREATE ROLE wh_storekeeper NOLOGIN; END IF;
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'wh_admin')       THEN CREATE ROLE wh_admin NOLOGIN; END IF;
END $$;

GRANT USAGE ON SCHEMA warehouse TO wh_manager, wh_storekeeper, wh_admin;
GRANT SELECT ON ALL TABLES IN SCHEMA warehouse TO wh_manager, wh_storekeeper, wh_admin;
-- batch_stock меняет только триггер (SECURITY DEFINER), прав на запись нет ни у одной роли

-- Менеджер: клиенты и заказы; движений не вносит
GRANT INSERT, UPDATE ON client TO wh_manager;
GRANT INSERT, UPDATE, DELETE ON customer_order, order_line TO wh_manager;

-- Кладовщик: приёмка, размещение, отгрузка, перемещение, инвентаризация
GRANT INSERT, UPDATE, DELETE ON supply, batch TO wh_storekeeper;
GRANT INSERT ON stock_movement TO wh_storekeeper;
GRANT UPDATE (paired_movement_id) ON stock_movement TO wh_storekeeper;
GRANT UPDATE (status_id, shipped_at) ON customer_order TO wh_storekeeper;

-- Администратор: справочники, сотрудники, списание
GRANT INSERT, UPDATE, DELETE ON unit, zone_type, position, order_status, operation_type,
      category, product, warehouse, storage_zone, supplier, employee TO wh_admin;
GRANT INSERT ON stock_movement TO wh_admin;

-- Функции операций
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA warehouse FROM PUBLIC;
GRANT EXECUTE ON FUNCTION status_id(TEXT), op_type_id(TEXT), on_hand_qty(INTEGER, INTEGER),
      find_available(INTEGER, INTEGER, TEXT),
      reserved_qty(INTEGER, INTEGER, INTEGER), available_qty(INTEGER, INTEGER)
      TO wh_manager, wh_storekeeper, wh_admin;
GRANT EXECUTE ON FUNCTION post_supply(INTEGER, INTEGER), ship_order(INTEGER, INTEGER, TIMESTAMPTZ),
      transfer_batch(INTEGER, SMALLINT, INTEGER, INTEGER, NUMERIC, INTEGER, TIMESTAMPTZ) TO wh_storekeeper;
GRANT EXECUTE ON FUNCTION trg_employee_check(), trg_order_check(), trg_order_line_check(),
      trg_supply_check(), trg_batch_check(), trg_movement_before(), trg_movement_after(),
      trg_movement_immutable(), trg_movement_pair() TO wh_manager, wh_storekeeper, wh_admin;
