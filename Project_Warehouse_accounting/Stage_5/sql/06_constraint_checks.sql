-- =====================================================================
-- Файл 06: проверка ограничений. Каждый блок пытается нарушить одно
-- ограничение или бизнес-правило и должен завершиться ошибкой СУБД.
-- Блоки выполняются в транзакции с ROLLBACK — данные не меняются.
-- Запуск: psql -d warehouse -f 06_constraint_checks.sql
-- (ошибки — ожидаемый результат; psql по умолчанию продолжает работу после ошибки).
-- В pgAdmin выделяйте один блок (от BEGIN до ROLLBACK) и выполняйте его отдельно.
-- Формат заголовка: -- @@ Cn | вид | ограничение | ожидаемый результат
-- =====================================================================
SET search_path TO warehouse;

-- ===================== PRIMARY KEY =====================
-- @@ C1 | PK | pk_storage_zone | дубликат составного ключа (склад, № зоны)
BEGIN;
INSERT INTO storage_zone (warehouse_id, zone_no, name, zone_type_id) VALUES (1, 1, 'Дубль зоны', 1);
ROLLBACK;

-- @@ C2 | PK | pk_order_item | один товар дважды в одном заказе (составной ключ заказ + товар)
BEGIN;
INSERT INTO order_item (order_id, product_id, quantity, sale_price) VALUES (11, 14, 1, 3490);
ROLLBACK;

-- ===================== FOREIGN KEY =====================
-- @@ C3 | FK | fk_product_category | ссылка на несуществующую категорию
BEGIN;
INSERT INTO product (sku, name, category_id, unit_id) VALUES ('XX-001', 'Тест', 999, 1);
ROLLBACK;

-- @@ C4 | FK | fk_order_client | заказ несуществующего клиента
BEGIN;
INSERT INTO customer_order (order_no, client_id, warehouse_id, employee_id) VALUES ('З-9999', 999, 1, 1);
ROLLBACK;

-- @@ C5 | FK (ON DELETE RESTRICT) | fk_product_category | удаление категории, в которой есть товары
BEGIN;
DELETE FROM category WHERE name = 'Электроника';
ROLLBACK;

-- @@ C6 | FK (составной) | fk_movement_supply_item | движение товара, которого не было в поставке
BEGIN;
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id)
VALUES (1, 3, 1, 5, op_type_id('приход'), 3);
ROLLBACK;

-- ===================== UNIQUE =====================
-- @@ C7 | UNIQUE (Б8) | uq_product_sku | повторный артикул
BEGIN;
INSERT INTO product (sku, name, category_id, unit_id) VALUES ('EL-001', 'Дубль наушников', 1, 1);
ROLLBACK;

-- @@ C8 | UNIQUE (Б9) | uq_customer_order_no | повторный номер заказа
BEGIN;
INSERT INTO customer_order (order_no, client_id, warehouse_id, employee_id) VALUES ('З-0001', 1, 1, 1);
ROLLBACK;

-- @@ C9 | UNIQUE (Б10) | uq_employee_personnel_no | повторный табельный номер
BEGIN;
INSERT INTO employee (personnel_no, last_name, first_name, position_id) VALUES ('M-001', 'Тестов', 'Тест', 1);
ROLLBACK;

-- @@ C10 | UNIQUE (Б13) | uq_supply_no | повторный номер поставки у того же поставщика
BEGIN;
INSERT INTO supply (supply_no, supply_date, supplier_id, warehouse_id, employee_id)
VALUES ('П-1001', CURRENT_DATE, 1, 1, 3);
ROLLBACK;

-- @@ C11 | UNIQUE | uq_client_email | повторный email клиента
BEGIN;
INSERT INTO client (last_name, first_name, phone, email) VALUES ('Тестов', 'Тест', '+79990000000', 'ivanov@example.com');
ROLLBACK;

-- @@ C12 | PK | pk_product_location | товар повторно размещается в той же зоне
BEGIN;
INSERT INTO product_location (product_id, warehouse_id, zone_no, cell) VALUES (1, 1, 1, 'A-09-09');
ROLLBACK;

-- @@ C13 | UNIQUE | uq_storage_zone_name | повторное название зоны на складе
BEGIN;
INSERT INTO storage_zone (warehouse_id, zone_no, name, zone_type_id) VALUES (1, 9, 'Приёмка', 4);
ROLLBACK;

-- ===================== NOT NULL =====================
-- @@ C14 | NOT NULL | product.name | товар без названия
BEGIN;
INSERT INTO product (sku, name, category_id, unit_id) VALUES ('XX-002', NULL, 1, 1);
ROLLBACK;

-- ===================== CHECK =====================
-- @@ C15 | CHECK | chk_operation_type_sign | знак операции не из {−1, 0, 1}
BEGIN;
INSERT INTO operation_type (name, sign) VALUES ('возврат', 2);
ROLLBACK;

-- @@ C16 | CHECK | chk_product_min_stock | отрицательный минимальный остаток
BEGIN;
UPDATE product SET min_stock = -1 WHERE sku = 'EL-001';
ROLLBACK;

-- @@ C17 | CHECK | chk_product_shelf_life | нулевой срок годности
BEGIN;
UPDATE product SET shelf_life_days = 0 WHERE sku = 'FD-001';
ROLLBACK;

-- @@ C18 | CHECK | chk_warehouse_capacity | нулевая вместимость склада
BEGIN;
INSERT INTO warehouse (name, address, capacity) VALUES ('Склад Тест', 'Адрес', 0);
ROLLBACK;

-- @@ C19 | CHECK | chk_storage_zone_no | номер зоны 0
BEGIN;
INSERT INTO storage_zone (warehouse_id, zone_no, name, zone_type_id) VALUES (2, 0, 'Зона 0', 1);
ROLLBACK;

-- @@ C20 | CHECK | chk_supplier_inn | ИНН не из 10/12 цифр
BEGIN;
INSERT INTO supplier (name, inn) VALUES ('ООО «Ошибка»', '12345');
ROLLBACK;

-- @@ C21 | CHECK | chk_client_phone | телефон не в формате +7XXXXXXXXXX
BEGIN;
INSERT INTO client (last_name, first_name, phone) VALUES ('Тестов', 'Тест', '89001234567');
ROLLBACK;

-- @@ C22 | CHECK | chk_client_email | email без «@»
BEGIN;
INSERT INTO client (last_name, first_name, phone, email) VALUES ('Тестов', 'Тест', '+79990000001', 'mail.example.com');
ROLLBACK;

-- @@ C23 | FK (составной) | fk_product_location_zone | размещение в несуществующей зоне склада
BEGIN;
INSERT INTO product_location (product_id, warehouse_id, zone_no) VALUES (1, 1, 9);
ROLLBACK;

-- @@ C24 | CHECK (Б6) | chk_supply_item_quantity | количество товара в поставке 0 (черновик П-1004)
BEGIN;
INSERT INTO supply_item (supply_id, product_id, quantity, purchase_price) VALUES (10, 1, 0, 100);
ROLLBACK;

-- @@ C25 | CHECK | chk_supply_item_price | отрицательная цена закупки
BEGIN;
INSERT INTO supply_item (supply_id, product_id, quantity, purchase_price) VALUES (10, 1, 1, -1);
ROLLBACK;

-- @@ C26 | PK | pk_supply_item | один товар дважды в одной поставке
BEGIN;
INSERT INTO supply_item (supply_id, product_id, quantity, purchase_price) VALUES (10, 3, 5, 3150);
ROLLBACK;

-- @@ C27 | CHECK (Б11) | chk_order_shipped_after_created | дата отгрузки раньше даты заказа
BEGIN;
UPDATE customer_order SET status_id = status_id('отгружен'), shipped_at = created_at - INTERVAL '1 day'
WHERE order_no = 'З-0009';
ROLLBACK;

-- @@ C28 | FK (составной) | fk_movement_order_item | отгрузка товара, которого нет в заказе
BEGIN;
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id, order_id)
VALUES (1, 2, 1, -1, op_type_id('отгрузка'), 3, 9);
ROLLBACK;

-- @@ C29 | CHECK (Б6) | chk_order_item_quantity | количество товара в заказе 0
BEGIN;
INSERT INTO order_item (order_id, product_id, quantity, sale_price) VALUES (11, 12, 0, 1990);
ROLLBACK;

-- @@ C30 | CHECK | chk_order_item_price | отрицательная цена продажи
BEGIN;
INSERT INTO order_item (order_id, product_id, quantity, sale_price) VALUES (11, 12, 1, -5);
ROLLBACK;

-- @@ C31 | CHECK | chk_movement_quantity | движение с нулевым количеством
BEGIN;
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id)
VALUES (1, 2, 1, 0, op_type_id('корректировка'), 3);
ROLLBACK;

-- @@ C32 | NOT NULL | stock_movement.supply_id | движение без указания поставки (неизвестно, чей товар)
BEGIN;
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id)
VALUES (NULL, 2, 1, -1, op_type_id('списание'), 6);
ROLLBACK;

-- ===================== Бизнес-правила (триггеры) =====================
-- @@ C33 | Триггер (Б1) | chk_stock_nonneg | списание больше остатка
-- лампы настольной из поставки 6 на Складе Север осталось 8 шт.
BEGIN;
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id, comment)
VALUES (6, 14, 1, -9, op_type_id('списание'), 6, 'Брак');
ROLLBACK;

-- @@ C34 | Триггер (Б2) | order_item_check | заказ больше доступного остатка
BEGIN;
INSERT INTO order_item (order_id, product_id, quantity, sale_price) VALUES (11, 3, 100, 5990);
ROLLBACK;

-- @@ C35 | Триггер (Б3) | order_check | переход «новый» → «отгружен» без сборки
BEGIN;
UPDATE customer_order SET status_id = status_id('отгружен') WHERE order_no = 'З-0011';
ROLLBACK;

-- @@ C36 | Триггер (Б4) | supply_check | изменение проведённой поставки
BEGIN;
UPDATE supply SET supply_date = CURRENT_DATE WHERE supply_no = 'П-1001';
ROLLBACK;

-- @@ C37 | Триггер (Б4) | movement_immutable | удаление записи журнала движений
BEGIN;
DELETE FROM stock_movement WHERE movement_id = 1;
ROLLBACK;

-- @@ C38 | Триггер (Б4) | order_check | изменение отгруженного заказа
BEGIN;
UPDATE customer_order SET client_id = 2 WHERE order_no = 'З-0001';
ROLLBACK;

-- @@ C39 | Триггер (Б7) | employee_check | кладовщик без склада
BEGIN;
INSERT INTO employee (personnel_no, last_name, first_name, position_id) VALUES ('K-099', 'Тестов', 'Тест', 2);
ROLLBACK;

-- @@ C40 | Триггер (Б12) | movement_before | отгрузка просроченного товара
BEGIN;
INSERT INTO order_item (order_id, product_id, quantity, sale_price) VALUES (11, 6, 1, 1600);
UPDATE customer_order SET status_id = status_id('собран') WHERE order_no = 'З-0011';
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id, order_id)
VALUES (3, 6, 1, -1, op_type_id('отгрузка'), 3, 11);
ROLLBACK;

-- @@ C41 | Триггер (Б14) | movement_before | списание с положительным количеством
BEGIN;
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id)
VALUES (1, 2, 1, 5, op_type_id('списание'), 6);
ROLLBACK;

-- @@ C42 | Триггер (Б15) | movement_before | отгрузка без ссылки на заказ
BEGIN;
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id)
VALUES (1, 2, 1, -1, op_type_id('отгрузка'), 3);
ROLLBACK;

-- @@ C43 | Отложенный триггер (Б16) | movement_pair | перемещение без парного движения
BEGIN;
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id)
VALUES (1, 2, 1, -1, op_type_id('перемещение'), 3);
SET CONSTRAINTS movement_pair IMMEDIATE;
ROLLBACK;

-- @@ C44 | Триггер (Б17) | order_check | дата отгрузки у неотгруженного заказа
BEGIN;
UPDATE customer_order SET shipped_at = now() WHERE order_no = 'З-0009';
ROLLBACK;

-- ===================== Права (DCL) =====================
-- @@ C45 | GRANT/REVOKE | роль wh_manager | менеджер пытается внести движение товара
BEGIN;
SET LOCAL ROLE wh_manager;
INSERT INTO stock_movement (supply_id, product_id, warehouse_id, quantity, op_type_id, employee_id)
VALUES (1, 2, 1, -1, op_type_id('списание'), 1);
ROLLBACK;
