-- =====================================================================
-- Файл 4/5: значения справочников и демонстрационные данные
-- =====================================================================
SET search_path TO warehouse;

INSERT INTO unit (code, name) VALUES
    ('шт', 'штука'), ('кг', 'килограмм'), ('л', 'литр'), ('м', 'метр'), ('упак', 'упаковка');

INSERT INTO zone_type (name, description) VALUES
    ('стеллаж',     'Стеллажное хранение штучного товара'),
    ('паллетная',   'Хранение на паллетах'),
    ('холодильная', 'Температурный режим +2…+6 °C'),
    ('приёмка',     'Зона приёмки поставок'),
    ('отгрузка',    'Зона комплектации и отгрузки');

INSERT INTO position (name, requires_warehouse) VALUES
    ('менеджер', false), ('кладовщик', true), ('администратор', false);

INSERT INTO order_status (name, reserves_stock, is_final) VALUES
    ('новый', true, false), ('собран', true, false), ('отгружен', false, true), ('отменён', false, true);

INSERT INTO operation_type (name, sign, requires_order_line, is_paired) VALUES
    ('приход',        1, false, false),
    ('отгрузка',     -1, true,  false),
    ('перемещение',   0, false, true),
    ('списание',     -1, false, false),
    ('корректировка', 0, false, false);

-- ---------------------------------------------------------------------
-- Демонстрационные данные
-- ---------------------------------------------------------------------
INSERT INTO category (name) VALUES ('Электроника'), ('Продукты'), ('Бытовая химия');

INSERT INTO product (sku, name, category_id, unit_id, min_stock, shelf_life_days) VALUES
    ('EL-001', 'Наушники беспроводные', 1, 1, 10, NULL),
    ('EL-002', 'Зарядное устройство USB-C', 1, 1, 20, NULL),
    ('FD-001', 'Кофе молотый', 2, 2, 5, 365),
    ('CH-001', 'Средство для мытья посуды', 3, 3, 15, 730);

INSERT INTO warehouse (name, address, capacity) VALUES
    ('Склад Север', 'Москва, ул. Складская, 1', 5000),
    ('Склад Юг',    'Москва, ул. Промышленная, 7', 3000);

INSERT INTO storage_zone (warehouse_id, zone_no, name, zone_type_id) VALUES
    (1, 1, 'A — стеллажи', 1), (1, 2, 'B — холодильник', 3), (2, 1, 'A — стеллажи', 1);

INSERT INTO supplier (name, inn, contact) VALUES
    ('ООО «ТехноПоставка»', '7701234567', 'sales@techno.example'),
    ('ООО «Кофейный двор»', '7709876543', '+74950000000');

INSERT INTO client (last_name, first_name, middle_name, phone, email) VALUES
    ('Иванов', 'Иван', 'Иванович', '+79001234567', 'ivanov@example.com'),
    ('Петрова', 'Анна', NULL, '+79007654321', NULL);

INSERT INTO employee (personnel_no, last_name, first_name, position_id, warehouse_id) VALUES
    ('M-001', 'Смирнова', 'Ольга', 1, NULL),   -- менеджер
    ('K-001', 'Кузнецов', 'Пётр', 2, 1),       -- кладовщик, Склад Север
    ('K-002', 'Соколов', 'Илья', 2, 2),        -- кладовщик, Склад Юг
    ('A-001', 'Попов', 'Андрей', 3, NULL);     -- администратор

-- Две поставки на «Склад Север»: сначала старая, потом новая (для проверки FIFO)
INSERT INTO supply (supply_no, supply_date, supplier_id, warehouse_id, employee_id) VALUES
    ('П-1001', current_date - 30, 1, 1, 2),
    ('П-1002', current_date - 5,  1, 1, 2),
    ('К-0001', current_date - 400, 2, 1, 2);

INSERT INTO batch (supply_id, line_no, product_id, quantity, purchase_price, expires_on) VALUES
    (1, 1, 1, 30, 1500.00, NULL),
    (1, 2, 2, 50,  400.00, NULL),
    (2, 1, 1, 40, 1450.00, NULL),
    (3, 1, 3, 10,  800.00, current_date - 35);   -- просроченный кофе

-- Проведение поставок кладовщиком K-001 (приход по каждой партии)
DO $$ BEGIN PERFORM post_supply(1, 2); PERFORM post_supply(2, 2); PERFORM post_supply(3, 2); END $$;

-- Размещение партии в зоне (разрешено и после проведения)
UPDATE batch SET zone_warehouse_id = 1, zone_no = 1, cell = 'A-01-03' WHERE supply_id = 1 AND line_no = 1;
