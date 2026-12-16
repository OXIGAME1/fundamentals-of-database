-- =====================================================================
-- Файл 05: каталог запросов (DQL) — решение задач из ТЗ (этап 1)
-- Каждый запрос начинается со строки «-- @@ Qn | название» и
-- комментария «-- Задача:», который объясняет, что он решает.
-- =====================================================================
SET search_path TO warehouse;
SET TIME ZONE 'Europe/Moscow';

-- @@ Q1 | Поиск доступных товаров категории на складе (П1)
-- Задача: «Поиск товара» — клиент/менеджер выбирает категорию и склад и видит,
-- сколько товара можно заказать прямо сейчас (остаток − резерв > 0).
-- Приёмы: CTE, INNER JOIN, LEFT JOIN, COALESCE, фильтр и сортировка.
WITH on_hand AS (
    SELECT product_id, warehouse_id, SUM(quantity) AS on_hand
    FROM stock
    WHERE quantity > 0
    GROUP BY product_id, warehouse_id
), reserve AS (
    SELECT l.product_id, o.warehouse_id, SUM(l.quantity) AS reserved
    FROM customer_order o
    JOIN order_status s ON s.status_id = o.status_id AND s.reserves_stock
    JOIN order_item  l ON l.order_id  = o.order_id
    WHERE o.shipped_at IS NULL
    GROUP BY l.product_id, o.warehouse_id
)
SELECT p.sku, p.name, u.code AS unit,
       st.on_hand, COALESCE(r.reserved, 0) AS reserved,
       st.on_hand - COALESCE(r.reserved, 0) AS available
FROM product p
JOIN unit  u  ON u.unit_id = p.unit_id
JOIN on_hand st ON st.product_id = p.product_id
LEFT JOIN reserve r ON r.product_id = p.product_id AND r.warehouse_id = st.warehouse_id
WHERE p.category_id = (SELECT category_id FROM category WHERE name = 'Электроника')
  AND st.warehouse_id = (SELECT warehouse_id FROM warehouse WHERE name = 'Склад Север')
  AND st.on_hand - COALESCE(r.reserved, 0) > 0
ORDER BY p.name;

-- @@ Q2 | Проверка доступного остатка перед заказом (П3, Б2)
-- Задача: при оформлении заказа менеджер проверяет, хватает ли товара на складе.
-- Приёмы: функции БД on_hand_qty / reserved_qty / available_qty, CASE.
SELECT p.sku, p.name, w.name AS warehouse,
       on_hand_qty(p.product_id, w.warehouse_id)   AS on_hand,
       reserved_qty(p.product_id, w.warehouse_id)  AS reserved,
       available_qty(p.product_id, w.warehouse_id) AS available,
       CASE WHEN available_qty(p.product_id, w.warehouse_id) >= 5 THEN 'можно заказать 5'
            ELSE 'недостаточно для 5' END AS check_5_units
FROM product p CROSS JOIN warehouse w
WHERE p.sku IN ('EL-001', 'EL-003') AND w.name = 'Склад Север'
ORDER BY p.sku;

-- @@ Q3 | Отчёт по остаткам: категории × склады
-- Задача: «Формирование отчётов» — отчёт по остаткам (20 раз в день).
-- Пустая категория тоже должна попасть в отчёт, поэтому LEFT JOIN.
-- Приёмы: LEFT JOIN по 4 таблицам, GROUP BY, COUNT(DISTINCT), SUM, COALESCE.
SELECT c.name AS category,
       COALESCE(w.name, '—') AS warehouse,
       COUNT(DISTINCT st.product_id) AS products,
       COALESCE(SUM(st.quantity * i.purchase_price), 0)::NUMERIC(12,2) AS stock_value_rub
FROM category c
LEFT JOIN product p      ON p.category_id = c.category_id
LEFT JOIN stock st       ON st.product_id = p.product_id AND st.quantity > 0
LEFT JOIN supply_item i  ON i.supply_id = st.supply_id AND i.product_id = st.product_id
LEFT JOIN warehouse w    ON w.warehouse_id = st.warehouse_id
GROUP BY c.name, w.name
ORDER BY c.name, w.name;

-- @@ Q4 | Товары с низким остатком (П5)
-- Задача: дашборд для менеджеров — какие товары пора пополнить.
-- Приёмы: LEFT JOIN, GROUP BY + HAVING, CASE для уровня срочности.
SELECT p.sku, p.name, p.min_stock,
       COALESCE(SUM(st.quantity), 0) AS on_hand,
       CASE WHEN COALESCE(SUM(st.quantity), 0) = 0 THEN 'нет в наличии'
            WHEN COALESCE(SUM(st.quantity), 0) < p.min_stock / 2 THEN 'срочно'
            ELSE 'пополнить' END AS urgency
FROM product p
LEFT JOIN stock st ON st.product_id = p.product_id AND st.quantity > 0
GROUP BY p.product_id, p.sku, p.name, p.min_stock
HAVING COALESCE(SUM(st.quantity), 0) < p.min_stock
ORDER BY COALESCE(SUM(st.quantity), 0) / NULLIF(p.min_stock, 0);  -- псевдоним нельзя использовать внутри выражения

-- @@ Q5 | Движения за период по складам и типам операций (П4)
-- Задача: «Отчёт по движениям за период» — сколько операций и какой объём.
-- Приёмы: фильтр по диапазону дат (>= и <), JOIN, GROUP BY, COUNT, SUM, FILTER.
SELECT w.name AS warehouse, t.name AS operation,
       COUNT(*) AS movements,
       SUM(m.quantity) FILTER (WHERE m.quantity > 0) AS qty_in,
       SUM(m.quantity) FILTER (WHERE m.quantity < 0) AS qty_out
FROM stock_movement m
JOIN warehouse w      ON w.warehouse_id = m.warehouse_id
JOIN operation_type t ON t.op_type_id   = m.op_type_id
WHERE m.op_at >= DATE '2026-10-01' AND m.op_at < DATE '2027-01-01'
GROUP BY w.name, t.name
ORDER BY w.name, t.name;

-- @@ Q6 | История поступления: журнал и остаток нарастающим итогом (Б5, FIFO)
-- Задача: «откуда и куда ушёл товар» — история движений наушников из
-- первой поставки; видно, что отгрузки по FIFO сначала исчерпали её.
-- Приёмы: оконные функции SUM() OVER и ROW_NUMBER() OVER.
SELECT ROW_NUMBER() OVER (ORDER BY m.op_at, m.movement_id) AS n,
       to_char(m.op_at, 'DD.MM.YYYY') AS op_date,
       t.name AS operation, m.quantity,
       SUM(m.quantity) OVER (ORDER BY m.op_at, m.movement_id) AS balance,
       m.order_id
FROM stock_movement m
JOIN operation_type t ON t.op_type_id = m.op_type_id
WHERE m.supply_id = 1 AND m.product_id = 1
ORDER BY n;

-- @@ Q7 | Топ-5 товаров по выручке
-- Задача: отчёт для администратора — самые продаваемые товары (только отгруженные заказы).
-- Приёмы: JOIN по 3 таблицам, SUM(количество × цена), ORDER BY + LIMIT.
SELECT p.sku, p.name,
       SUM(l.quantity) AS sold_qty,
       SUM(l.quantity * l.sale_price)::NUMERIC(12,2) AS revenue
FROM order_item l
JOIN customer_order o ON o.order_id = l.order_id
JOIN order_status s   ON s.status_id = o.status_id AND s.name = 'отгружен'
JOIN product p        ON p.product_id = l.product_id
GROUP BY p.product_id, p.sku, p.name
ORDER BY revenue DESC
LIMIT 5;

-- @@ Q8 | Работа менеджеров: число заказов и средний чек
-- Задача: статистика по менеджерам — сколько заказов оформлено и какой средний чек.
-- Приёмы: CTE с суммой заказа, LEFT JOIN, COUNT, AVG, ROUND, COUNT FILTER.
WITH order_total AS (
    SELECT order_id, SUM(quantity * sale_price) AS total
    FROM order_item GROUP BY order_id
)
SELECT e.last_name || ' ' || e.first_name AS manager,
       COUNT(o.order_id) AS orders,
       COUNT(o.order_id) FILTER (WHERE s.name = 'отгружен') AS shipped,
       ROUND(AVG(ot.total), 2) AS avg_check,
       COALESCE(SUM(ot.total) FILTER (WHERE s.name = 'отгружен'), 0)::NUMERIC(12,2) AS shipped_revenue
FROM employee e
JOIN position ps         ON ps.position_id = e.position_id AND ps.name = 'менеджер'
LEFT JOIN customer_order o ON o.employee_id = e.employee_id
LEFT JOIN order_status s   ON s.status_id = o.status_id
LEFT JOIN order_total ot   ON ot.order_id = o.order_id
GROUP BY e.employee_id, e.last_name, e.first_name
ORDER BY orders DESC;

-- @@ Q9 | Клиенты без заказов и клиенты с отменёнными заказами
-- Задача: работа с клиентской базой — кого пригласить к первой покупке и с кем
-- связаться из-за отмены.
-- Приёмы: NOT EXISTS, EXISTS (коррелированные подзапросы), UNION ALL.
SELECT 'без заказов' AS segment, c.last_name || ' ' || c.first_name AS client, c.phone
FROM client c
WHERE NOT EXISTS (SELECT 1 FROM customer_order o WHERE o.client_id = c.client_id)
UNION ALL
SELECT 'есть отменённый заказ', c.last_name || ' ' || c.first_name, c.phone
FROM client c
WHERE EXISTS (SELECT 1 FROM customer_order o
              JOIN order_status s ON s.status_id = o.status_id
              WHERE o.client_id = c.client_id AND s.name = 'отменён')
ORDER BY segment, client;

-- @@ Q10 | Сроки годности товара на складах (Б12)
-- Задача: контроль просрочки — товар каких поставок нельзя отгружать и что скоро истечёт.
-- Приёмы: арифметика дат, CASE, JOIN по 5 таблицам, фильтр IS NOT NULL.
SELECT w.name AS warehouse, p.name AS product, s.supply_no,
       st.quantity, i.expires_on - CURRENT_DATE AS days_left,
       CASE WHEN i.expires_on < CURRENT_DATE THEN 'просрочен'
            WHEN i.expires_on < CURRENT_DATE + 30 THEN 'истекает < 30 дн.'
            ELSE 'в норме' END AS state
FROM stock st
JOIN supply_item i ON i.supply_id = st.supply_id AND i.product_id = st.product_id
JOIN supply s      ON s.supply_id = st.supply_id
JOIN product p     ON p.product_id = st.product_id
JOIN warehouse w   ON w.warehouse_id = st.warehouse_id
WHERE st.quantity > 0 AND i.expires_on IS NOT NULL
ORDER BY i.expires_on
LIMIT 8;

-- @@ Q11 | Заказы в работе: состав, сумма, ответственные
-- Задача: экран кладовщика — незакрытые заказы склада, которые нужно собрать/отгрузить.
-- Приёмы: JOIN по 5 таблицам, IN, GROUP BY, string_agg, ORDER BY.
SELECT o.order_no, s.name AS status, w.name AS warehouse,
       c.last_name || ' ' || c.first_name AS client,
       string_agg(p.sku || ' × ' || l.quantity, ', ' ORDER BY p.sku) AS items,
       SUM(l.quantity * l.sale_price)::NUMERIC(12,2) AS total
FROM customer_order o
JOIN order_status s ON s.status_id = o.status_id
JOIN warehouse w    ON w.warehouse_id = o.warehouse_id
JOIN client c       ON c.client_id = o.client_id
JOIN order_item l   ON l.order_id = o.order_id
JOIN product p      ON p.product_id = l.product_id
WHERE s.name IN ('новый', 'собран')
GROUP BY o.order_id, o.order_no, s.name, w.name, c.last_name, c.first_name
ORDER BY s.name DESC, o.order_no;

-- @@ Q12 | Единый журнал документов за неделю: поставки и заказы
-- Задача: сводка для администратора — все документы периода в одном списке.
-- Приёмы: UNION ALL двух разных таблиц, приведение типов, сортировка по дате.
SELECT supply_date::timestamp AS doc_date, 'поставка' AS doc_type, supply_no AS doc_no,
       CASE WHEN is_posted THEN 'проведена' ELSE 'черновик' END AS state
FROM supply
WHERE supply_date >= DATE '2026-11-28' AND supply_date < DATE '2026-12-07'
UNION ALL
SELECT date_trunc('minute', o.created_at)::timestamp, 'заказ', o.order_no, s.name
FROM customer_order o JOIN order_status s ON s.status_id = o.status_id
WHERE o.created_at >= DATE '2026-11-28' AND o.created_at < DATE '2026-12-07'
ORDER BY doc_date;

-- @@ Q13 | Товары с остатком, не размещённые в зонах склада
-- Задача: «Размещение товара» — кладовщику показываются товары, которые лежат
-- на складе, но не закреплены ни за одной зоной хранения.
-- Приёмы: агрегат по остаткам, NOT EXISTS по таблице-связке M:N, сортировка.
SELECT w.name AS warehouse, p.sku, p.name AS product, SUM(st.quantity) AS on_hand
FROM stock st
JOIN product p   ON p.product_id = st.product_id
JOIN warehouse w ON w.warehouse_id = st.warehouse_id
WHERE st.quantity > 0
  AND NOT EXISTS (SELECT 1 FROM product_location pl
                  WHERE pl.product_id = st.product_id AND pl.warehouse_id = st.warehouse_id)
GROUP BY w.name, p.sku, p.name
ORDER BY w.name, p.sku;

-- @@ Q14 | Рейтинг поставщиков по сумме закупок
-- Задача: отчёт по закупкам — у кого закупаем больше всего и какая доля.
-- Приёмы: подзапрос в FROM (derived table), оконные RANK() и SUM() OVER () для доли.
SELECT supplier, supplies, purchase_sum,
       RANK() OVER (ORDER BY purchase_sum DESC) AS place,
       ROUND(100.0 * purchase_sum / SUM(purchase_sum) OVER (), 1) AS share_pct
FROM (
    SELECT sp.name AS supplier, COUNT(DISTINCT s.supply_id) AS supplies,
           SUM(i.quantity * i.purchase_price)::NUMERIC(12,2) AS purchase_sum
    FROM supplier sp
    JOIN supply s      ON s.supplier_id = sp.supplier_id AND s.is_posted
    JOIN supply_item i ON i.supply_id = s.supply_id
    GROUP BY sp.name
) t
ORDER BY place;

-- @@ Q15 | Отчёт по остаткам через представление (VIEW)
-- Задача: приложение берёт готовый VIEW v_product_stock и накладывает свой фильтр.
-- Приёмы: SELECT из VIEW, WHERE поверх VIEW, сортировка.
SELECT sku, name, on_hand, reserved, available
FROM v_product_stock
WHERE warehouse_id = 1 AND reserved > 0
ORDER BY sku;
