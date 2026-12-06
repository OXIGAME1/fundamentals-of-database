-- =====================================================================
-- Файл 5/5: проверка бизнес-правил. Каждый тест печатает OK или FAIL.
-- Запуск после файлов 1–4: psql -f 05_tests.sql
-- =====================================================================
SET search_path TO warehouse;
SET client_min_messages TO notice;

-- Процедура: выполнить SQL и убедиться, что он отклонён с ожидаемым текстом
CREATE OR REPLACE PROCEDURE expect_error(p_rule TEXT, p_sql TEXT, p_msg TEXT) LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE p_sql;
        RAISE NOTICE 'FAIL %: операция выполнилась, а должна была быть отклонена', p_rule;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE '%' || p_msg || '%' THEN
            RAISE NOTICE 'OK   %: отклонено — %', p_rule, SQLERRM;
        ELSE
            RAISE NOTICE 'FAIL %: другая ошибка — %', p_rule, SQLERRM;
        END IF;
    END;
END $$;

CREATE OR REPLACE FUNCTION expect_true(p_rule TEXT, p_cond BOOLEAN, p_what TEXT) RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    RAISE NOTICE '% %: %', CASE WHEN p_cond THEN 'OK  ' ELSE 'FAIL' END, p_rule, p_what;
END $$;

-- id заказа по номеру (значения IDENTITY расходуются и неудачными вставками)
CREATE OR REPLACE FUNCTION oid_(p_no TEXT) RETURNS INTEGER LANGUAGE sql AS
$$ SELECT order_id FROM customer_order WHERE order_no = p_no $$;

\pset tuples_only on
\pset format unaligned

-- ---------- Остатки после приёмки ----------
SELECT expect_true('Приёмка', on_hand_qty(1, 1) = 70, 'наушники на Складе Север: 30 + 40 = 70');

-- ---------- Б6, Б8, Б9, Б10, Б11, Б13: декларативные ограничения ----------
INSERT INTO supply (supply_no, supply_date, supplier_id, warehouse_id, employee_id) VALUES ('П-1003', current_date, 1, 1, 2);  -- черновик
CALL expect_error('Б6',  $q$INSERT INTO batch (supply_id, line_no, product_id, quantity, purchase_price)
                           VALUES ((SELECT supply_id FROM supply WHERE supply_no = 'П-1003'), 1, 2, 0, 10)$q$, 'check');
CALL expect_error('Б8',  $q$INSERT INTO product (sku, name, category_id, unit_id) VALUES ('EL-001', 'Дубль', 1, 1)$q$, 'unique');
CALL expect_error('Б10', $q$INSERT INTO employee (personnel_no, last_name, first_name, position_id) VALUES ('M-001', 'X', 'Y', 1)$q$, 'unique');
CALL expect_error('Б13', $q$INSERT INTO supply (supply_no, supply_date, supplier_id, warehouse_id, employee_id) VALUES ('П-1001', current_date, 1, 1, 2)$q$, 'unique');
CALL expect_error('ИНН', $q$INSERT INTO supplier (name, inn) VALUES ('ООО Ошибка', '12345')$q$, 'check');

-- ---------- Б7: кладовщик без склада ----------
CALL expect_error('Б7', $q$INSERT INTO employee (personnel_no, last_name, first_name, position_id) VALUES ('K-009', 'Без', 'Склада', 2)$q$, 'Б7');

-- ---------- Б2: резерв не больше доступного ----------
INSERT INTO customer_order (order_no, client_id, warehouse_id, employee_id) VALUES ('З-0001', 1, 1, 1);
INSERT INTO order_line VALUES (oid_('З-0001'), 1, 1, 50, 2990.00);                      -- 50 из 70 наушников
SELECT expect_true('Б2', available_qty(1, 1) = 20, 'после резерва 50 доступно 20');
INSERT INTO customer_order (order_no, client_id, warehouse_id, employee_id) VALUES ('З-0002', 2, 1, 1);
CALL expect_error('Б2', $q$INSERT INTO order_line VALUES (oid_('З-0002'), 1, 1, 25, 2990.00)$q$, 'Б2');
INSERT INTO order_line VALUES (oid_('З-0002'), 1, 1, 20, 2990.00);                      -- ровно доступное — можно
CALL expect_error('Б9', $q$INSERT INTO customer_order (order_no, client_id, warehouse_id, employee_id) VALUES ('З-0001', 1, 1, 1)$q$, 'unique');

-- ---------- Б3: переходы статусов ----------
CALL expect_error('Б3', $q$SELECT ship_order(oid_('З-0001'), 2)$q$, 'Б3');                      -- заказ ещё «новый»
CALL expect_error('Б3', $q$UPDATE customer_order SET status_id = status_id('отгружен') WHERE order_no = 'З-0001'$q$, 'Б3');
UPDATE customer_order SET status_id = status_id('собран') WHERE order_no = 'З-0001';
CALL expect_error('Б4', $q$UPDATE order_line SET quantity = 1 WHERE order_id = oid_('З-0001')$q$, 'Б4');  -- собранный заказ не правится
CALL expect_error('Б17', $q$UPDATE customer_order SET shipped_at = now() WHERE order_no = 'З-0001'$q$, 'Б17');

-- ---------- Б11: дата отгрузки не раньше даты заказа ----------
INSERT INTO customer_order (order_no, client_id, warehouse_id, employee_id) VALUES ('З-0004', 1, 1, 1);
UPDATE customer_order SET status_id = status_id('собран') WHERE order_no = 'З-0004';
CALL expect_error('Б11', $q$UPDATE customer_order SET status_id = status_id('отгружен'), shipped_at = created_at - interval '1 day'
                          WHERE order_no = 'З-0004'$q$, 'check');

-- ---------- Б5: отгрузка по FIFO ----------
SELECT ship_order(oid_('З-0001'), 2);
SELECT expect_true('Б5', (SELECT quantity FROM batch_stock WHERE supply_id = 1 AND line_no = 1 AND warehouse_id = 1) = 0
                   AND (SELECT quantity FROM batch_stock WHERE supply_id = 2 AND line_no = 1 AND warehouse_id = 1) = 20,
     'старая партия (30) списана полностью, из новой взято 20');
SELECT expect_true('Б17', (SELECT shipped_at IS NOT NULL FROM customer_order WHERE order_no = 'З-0001'), 'дата отгрузки проставлена автоматически');

-- ---------- Б4: неизменяемость ----------
CALL expect_error('Б4', $q$UPDATE customer_order SET client_id = 2 WHERE order_no = 'З-0001'$q$, 'Б4');
CALL expect_error('Б4', $q$DELETE FROM stock_movement WHERE movement_id = 1$q$, 'Б4');
CALL expect_error('Б4', $q$UPDATE supply SET supply_date = current_date WHERE supply_id = 1$q$, 'Б4');
CALL expect_error('Б4', $q$UPDATE batch SET quantity = 999 WHERE supply_id = 1 AND line_no = 1$q$, 'Б4');

-- ---------- Б1: остаток не уходит в минус ----------
CALL expect_error('Б1', $q$INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, employee_id, comment)
                          VALUES (1, 2, 1, -51, op_type_id('списание'), 4, 'брак')$q$, 'Б1');
INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, employee_id, comment)
VALUES (1, 2, 1, -2, op_type_id('списание'), 4, 'Брак: повреждена упаковка');
SELECT expect_true('Списание', on_hand_qty(2, 1) = 48, 'зарядные устройства: 50 − 2 = 48');

-- ---------- Б14: знак количества ----------
CALL expect_error('Б14', $q$INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, employee_id)
                           VALUES (1, 2, 1, 5, op_type_id('списание'), 4)$q$, 'Б14');

-- ---------- Б15: отгрузка без заказа / приход с заказом ----------
CALL expect_error('Б15', $q$INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, employee_id)
                           VALUES (1, 2, 1, -1, op_type_id('отгрузка'), 2)$q$, 'Б15');
CALL expect_error('Б15', $q$INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, employee_id, order_id, order_line_no)
                           VALUES (1, 2, 1, -1, op_type_id('отгрузка'), 2, oid_('З-0002'), 1)$q$, 'Б15');   -- партия зарядок, строка — наушники

-- ---------- Б12: просроченный товар ----------
INSERT INTO customer_order (order_no, client_id, warehouse_id, employee_id) VALUES ('З-0003', 2, 1, 1);
CALL expect_error('Б12+Б5', $q$INSERT INTO order_line VALUES (oid_('З-0003'), 1, 3, 1, 1200.00);
                           UPDATE customer_order SET status_id = status_id('собран') WHERE order_no = 'З-0003';
                           SELECT ship_order(oid_('З-0003'), 2)$q$, 'Б1: не хватает');                  -- FIFO пропускает просроченную партию
CALL expect_error('Б12', $q$INSERT INTO order_line VALUES (oid_('З-0003'), 1, 3, 1, 1200.00);
                           UPDATE customer_order SET status_id = status_id('собран') WHERE order_no = 'З-0003';
                           INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, employee_id, order_id, order_line_no)
                           VALUES (3, 1, 1, -1, op_type_id('отгрузка'), 2, oid_('З-0003'), 1)$q$, 'Б12');

-- ---------- Б16: перемещение — парные движения ----------
SELECT 'Перемещение, движение №' || transfer_batch(1, 2::SMALLINT, 1, 2, 10, 2);
SELECT expect_true('Б16', on_hand_qty(2, 1) = 38 AND on_hand_qty(2, 2) = 10, 'перемещено 10 шт.: Север 38, Юг 10');
DO $$
BEGIN
    BEGIN
        INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, employee_id)
        VALUES (1, 2, 1, -1, op_type_id('перемещение'), 2);
        SET CONSTRAINTS movement_pair IMMEDIATE;               -- проверить пару сейчас, а не при COMMIT
        RAISE NOTICE 'FAIL Б16: одиночное перемещение принято';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'OK   Б16: отклонено — %', SQLERRM;
    END;
END $$;

-- ---------- Отмена заказа снимает резерв ----------
UPDATE customer_order SET status_id = status_id('отменён') WHERE order_no = 'З-0002';
SELECT expect_true('Отмена', reserved_qty(1, 1) = 0, 'резерв по отменённому заказу снят');

-- ---------- Роли: менеджер не вносит движения, кладовщик не правит справочники ----------
CALL expect_error('Роль менеджер', $q$SET LOCAL ROLE wh_manager;
    INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, employee_id)
    VALUES (1, 2, 1, -1, op_type_id('списание'), 1)$q$, 'permission denied');
CALL expect_error('Роль кладовщик', $q$SET LOCAL ROLE wh_storekeeper; UPDATE product SET min_stock = 0$q$, 'permission denied');
CALL expect_error('Остаток_партии', $q$SET LOCAL ROLE wh_admin; UPDATE batch_stock SET quantity = 1000$q$, 'permission denied');

SELECT expect_true('П1', (SELECT count(*) FROM find_available(1, 1)) = 2, 'find_available: 2 товара «Электроника» на Складе Север');

-- ---------- Итоговые отчёты ----------
\pset tuples_only off
\pset format aligned
SELECT sku, name, warehouse_id, on_hand, reserved, available FROM v_product_stock ORDER BY sku, warehouse_id;
SELECT sku, name, min_stock, on_hand FROM v_low_stock ORDER BY sku;
SELECT movement_id, operation, warehouse, sku, quantity, order_id FROM v_movement_journal ORDER BY movement_id;

-- Убрать вспомогательные объекты тестов
DROP PROCEDURE expect_error(TEXT, TEXT, TEXT);
DROP FUNCTION expect_true(TEXT, BOOLEAN, TEXT);
DROP FUNCTION oid_(TEXT);
