-- =====================================================================
-- Файл 07: изменение данных (DML) в транзакциях (TCL) и выгрузка в CSV
-- Правило: перед каждым UPDATE/DELETE — контрольный SELECT с тем же
-- WHERE; взаимосвязанные операции — внутри BEGIN … COMMIT/ROLLBACK.
-- =====================================================================
SET search_path TO warehouse;
SET TIME ZONE 'Europe/Moscow';

-- @@ D1 | UPDATE с вычислением в SET | повысить минимальный остаток продуктов на 20 %
-- Задача: перед сезоном администратор увеличивает страховой запас категории «Продукты».
BEGIN;
SELECT p.sku, p.name, p.min_stock                       -- контрольный SELECT: какие строки изменятся
FROM product p JOIN category c ON c.category_id = p.category_id
WHERE c.name = 'Продукты'
ORDER BY p.sku;
UPDATE product p
SET min_stock = ROUND(p.min_stock * 1.2, 3)
FROM category c
WHERE c.category_id = p.category_id AND c.name = 'Продукты'
RETURNING p.sku, p.min_stock AS new_min_stock;
COMMIT;

-- @@ D2 | DELETE с каскадом | удалить черновик поставки П-1004 вместе с её позициями
-- Задача: поставка не состоялась — черновик удаляется, его состав удаляется по ON DELETE CASCADE.
BEGIN;
SELECT s.supply_no, s.is_posted, COUNT(i.product_id) AS items   -- контрольный SELECT
FROM supply s LEFT JOIN supply_item i ON i.supply_id = s.supply_id
WHERE s.supply_no = 'П-1004' AND NOT s.is_posted
GROUP BY s.supply_no, s.is_posted;
DELETE FROM supply WHERE supply_no = 'П-1004' AND NOT is_posted
RETURNING supply_no, supply_date;
SELECT COUNT(*) AS items_left FROM supply_item WHERE supply_id = 10;  -- позиции удалены каскадом
COMMIT;

-- @@ D3 | Откат транзакции | попытка удалить проведённую поставку
-- Задача: защита истории — проведённую поставку удалить нельзя (Б4), транзакция откатывается целиком.
BEGIN;
SELECT supply_no, is_posted FROM supply WHERE supply_no = 'П-1001';   -- контрольный SELECT
DELETE FROM supply WHERE supply_no = 'П-1001';
ROLLBACK;
SELECT supply_no, is_posted FROM supply WHERE supply_no = 'П-1001';   -- поставка на месте

-- @@ D4 | UPDATE статуса с RETURNING | отменить новый заказ З-0011 по просьбе клиента
-- Задача: «Отмена заказа» — резерв снимается автоматически, потому что статус «отменён» не резервирует товар.
BEGIN;
SELECT o.order_no, s.name AS status, reserved_qty(14, 1) AS lamp_reserved   -- контрольный SELECT
FROM customer_order o JOIN order_status s USING (status_id)
WHERE o.order_no = 'З-0011';
UPDATE customer_order SET status_id = status_id('отменён')
WHERE order_no = 'З-0011'
RETURNING order_no, status_id;
SELECT reserved_qty(14, 1) AS lamp_reserved_after;
COMMIT;

-- @@ D5 | Выгрузка в CSV для Excel | отчёт по остаткам (разделитель «;», UTF-8, заголовки)
-- Задача: «Формирование отчётов» — экспорт отчёта по остаткам из готового VIEW.
\copy (SELECT w.name AS "Склад", v.sku AS "Артикул", v.name AS "Товар", v.on_hand AS "Остаток", v.reserved AS "Резерв", v.available AS "Доступно" FROM v_product_stock v JOIN warehouse w USING (warehouse_id) ORDER BY w.name, v.sku) TO 'stock_report.csv' WITH (FORMAT csv, HEADER true, DELIMITER ';', ENCODING 'UTF8')
