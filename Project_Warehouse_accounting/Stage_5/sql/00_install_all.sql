-- =====================================================================
-- «Складской учёт интернет-магазина» — установка базы одним файлом
-- Для pgAdmin: Query Tool → открыть этот файл → Execute (F5).
-- Создаёт схему warehouse со всеми таблицами, ограничениями, индексами,
-- триггерами, функциями, представлениями, ролями и загружает данные.
-- Можно запускать повторно: схема пересоздаётся с нуля.
-- Состав: 01_schema.sql + 02_logic.sql + 03_views_roles.sql + 04_seed.sql
-- =====================================================================


-- >>>>>>>>>>>>>>>>>>>> 01_schema.sql <<<<<<<<<<<<<<<<<<<<
-- =====================================================================
-- «Складской учёт интернет-магазина» — PostgreSQL 16
-- Файл 01: DDL — схема, таблицы, именованные ограничения, индексы
-- Выполняется сверху вниз на чистой БД: сначала справочники, затем
-- таблицы, которые на них ссылаются.
-- =====================================================================

SET client_min_messages = warning;
DROP SCHEMA IF EXISTS warehouse CASCADE;
CREATE SCHEMA warehouse;
SET search_path TO warehouse;

CREATE EXTENSION IF NOT EXISTS pg_trgm SCHEMA public;   -- поиск товара по части названия (П1)

-- ---------------------------------------------------------------------
-- Справочники
-- ---------------------------------------------------------------------
CREATE TABLE unit (
    unit_id  SMALLINT GENERATED ALWAYS AS IDENTITY,
    code     VARCHAR(10) NOT NULL,
    name     VARCHAR(50) NOT NULL,
    CONSTRAINT pk_unit      PRIMARY KEY (unit_id),
    CONSTRAINT uq_unit_code UNIQUE (code),
    CONSTRAINT uq_unit_name UNIQUE (name)
);
COMMENT ON TABLE unit IS 'Единица измерения';

CREATE TABLE zone_type (
    zone_type_id SMALLINT GENERATED ALWAYS AS IDENTITY,
    name         VARCHAR(50) NOT NULL,
    description  TEXT,
    CONSTRAINT pk_zone_type      PRIMARY KEY (zone_type_id),
    CONSTRAINT uq_zone_type_name UNIQUE (name)
);
COMMENT ON TABLE zone_type IS 'Тип зоны хранения';

CREATE TABLE position (
    position_id        SMALLINT GENERATED ALWAYS AS IDENTITY,
    name               VARCHAR(50) NOT NULL,
    requires_warehouse BOOLEAN NOT NULL DEFAULT false,
    CONSTRAINT pk_position      PRIMARY KEY (position_id),
    CONSTRAINT uq_position_name UNIQUE (name)
);
COMMENT ON TABLE position IS 'Должность; requires_warehouse — сотруднику обязателен склад (Б7)';

CREATE TABLE order_status (
    status_id      SMALLINT GENERATED ALWAYS AS IDENTITY,
    name           VARCHAR(30) NOT NULL,
    reserves_stock BOOLEAN NOT NULL,
    is_final       BOOLEAN NOT NULL,
    CONSTRAINT pk_order_status      PRIMARY KEY (status_id),
    CONSTRAINT uq_order_status_name UNIQUE (name)
);
COMMENT ON TABLE order_status IS 'Статус заказа';

CREATE TABLE operation_type (
    op_type_id          SMALLINT GENERATED ALWAYS AS IDENTITY,
    name                VARCHAR(30) NOT NULL,
    sign                SMALLINT NOT NULL,
    requires_order_line BOOLEAN NOT NULL DEFAULT false,
    is_paired           BOOLEAN NOT NULL DEFAULT false,
    CONSTRAINT pk_operation_type      PRIMARY KEY (op_type_id),
    CONSTRAINT uq_operation_type_name UNIQUE (name),
    CONSTRAINT chk_operation_type_sign CHECK (sign IN (-1, 0, 1))
);
COMMENT ON TABLE operation_type IS 'Тип операции движения товара; sign = 0 — знак любой';

-- ---------------------------------------------------------------------
-- Основные таблицы
-- ---------------------------------------------------------------------
CREATE TABLE category (
    category_id INTEGER GENERATED ALWAYS AS IDENTITY,
    name        VARCHAR(100) NOT NULL,
    description TEXT,
    CONSTRAINT pk_category      PRIMARY KEY (category_id),
    CONSTRAINT uq_category_name UNIQUE (name)
);

CREATE TABLE product (
    product_id      INTEGER GENERATED ALWAYS AS IDENTITY,
    sku             VARCHAR(32)  NOT NULL,
    name            VARCHAR(200) NOT NULL,
    category_id     INTEGER  NOT NULL,
    unit_id         SMALLINT NOT NULL,
    min_stock       NUMERIC(12,3) NOT NULL DEFAULT 0,
    shelf_life_days INTEGER,
    CONSTRAINT pk_product              PRIMARY KEY (product_id),
    CONSTRAINT uq_product_sku          UNIQUE (sku),                                   -- Б8
    CONSTRAINT fk_product_category     FOREIGN KEY (category_id) REFERENCES category
                                       ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_product_unit         FOREIGN KEY (unit_id) REFERENCES unit
                                       ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_product_min_stock   CHECK (min_stock >= 0),
    CONSTRAINT chk_product_shelf_life  CHECK (shelf_life_days > 0)
);

CREATE TABLE warehouse (
    warehouse_id INTEGER GENERATED ALWAYS AS IDENTITY,
    name         VARCHAR(100) NOT NULL,
    address      VARCHAR(300) NOT NULL,
    capacity     INTEGER NOT NULL,
    CONSTRAINT pk_warehouse          PRIMARY KEY (warehouse_id),
    CONSTRAINT uq_warehouse_name     UNIQUE (name),
    CONSTRAINT chk_warehouse_capacity CHECK (capacity > 0)
);

CREATE TABLE storage_zone (                                             -- слабая сущность
    warehouse_id INTEGER  NOT NULL,
    zone_no      SMALLINT NOT NULL,
    name         VARCHAR(50) NOT NULL,
    zone_type_id SMALLINT NOT NULL,
    CONSTRAINT pk_storage_zone         PRIMARY KEY (warehouse_id, zone_no),
    CONSTRAINT uq_storage_zone_name    UNIQUE (warehouse_id, name),
    CONSTRAINT fk_storage_zone_wh      FOREIGN KEY (warehouse_id) REFERENCES warehouse
                                       ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_storage_zone_type    FOREIGN KEY (zone_type_id) REFERENCES zone_type
                                       ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_storage_zone_no     CHECK (zone_no > 0)
);

CREATE TABLE supplier (
    supplier_id INTEGER GENERATED ALWAYS AS IDENTITY,
    name        VARCHAR(200) NOT NULL,
    inn         VARCHAR(12)  NOT NULL,
    contact     VARCHAR(200),
    CONSTRAINT pk_supplier       PRIMARY KEY (supplier_id),
    CONSTRAINT uq_supplier_name  UNIQUE (name),
    CONSTRAINT uq_supplier_inn   UNIQUE (inn),
    CONSTRAINT chk_supplier_inn  CHECK (inn ~ '^[0-9]{10}([0-9]{2})?$')
);

CREATE TABLE client (
    client_id   INTEGER GENERATED ALWAYS AS IDENTITY,
    last_name   VARCHAR(100) NOT NULL,
    first_name  VARCHAR(100) NOT NULL,
    middle_name VARCHAR(100),
    phone       VARCHAR(16)  NOT NULL,
    email       VARCHAR(254),
    CONSTRAINT pk_client        PRIMARY KEY (client_id),
    CONSTRAINT uq_client_email  UNIQUE (email),
    CONSTRAINT chk_client_phone CHECK (phone ~ '^\+7[0-9]{10}$'),
    CONSTRAINT chk_client_email CHECK (position('@' IN email) > 1)
);

CREATE TABLE employee (
    employee_id  INTEGER GENERATED ALWAYS AS IDENTITY,
    personnel_no VARCHAR(20)  NOT NULL,
    last_name    VARCHAR(100) NOT NULL,
    first_name   VARCHAR(100) NOT NULL,
    middle_name  VARCHAR(100),
    position_id  SMALLINT NOT NULL,
    warehouse_id INTEGER,
    dismissed_on DATE,
    CONSTRAINT pk_employee              PRIMARY KEY (employee_id),
    CONSTRAINT uq_employee_personnel_no UNIQUE (personnel_no),                     -- Б10
    CONSTRAINT fk_employee_position     FOREIGN KEY (position_id) REFERENCES position
                                        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_employee_warehouse    FOREIGN KEY (warehouse_id) REFERENCES warehouse
                                        ON UPDATE CASCADE ON DELETE RESTRICT
);

CREATE TABLE supply (
    supply_id    INTEGER GENERATED ALWAYS AS IDENTITY,
    supply_no    VARCHAR(30) NOT NULL,
    supply_date  DATE        NOT NULL,
    supplier_id  INTEGER NOT NULL,
    warehouse_id INTEGER NOT NULL,
    employee_id  INTEGER NOT NULL,
    is_posted    BOOLEAN NOT NULL DEFAULT false,
    CONSTRAINT pk_supply             PRIMARY KEY (supply_id),
    CONSTRAINT uq_supply_no          UNIQUE (supplier_id, supply_no),               -- Б13
    CONSTRAINT fk_supply_supplier    FOREIGN KEY (supplier_id) REFERENCES supplier
                                     ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_supply_warehouse   FOREIGN KEY (warehouse_id) REFERENCES warehouse
                                     ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_supply_employee    FOREIGN KEY (employee_id) REFERENCES employee
                                     ON UPDATE CASCADE ON DELETE RESTRICT
);

CREATE TABLE batch (                                                    -- слабая сущность «Партия»
    supply_id         INTEGER  NOT NULL,
    line_no           SMALLINT NOT NULL,
    product_id        INTEGER  NOT NULL,
    quantity          NUMERIC(12,3) NOT NULL,
    purchase_price    NUMERIC(12,2) NOT NULL,
    expires_on        DATE,
    zone_warehouse_id INTEGER,
    zone_no           SMALLINT,
    cell              VARCHAR(20),
    CONSTRAINT pk_batch            PRIMARY KEY (supply_id, line_no),
    CONSTRAINT fk_batch_supply     FOREIGN KEY (supply_id) REFERENCES supply
                                   ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_batch_product    FOREIGN KEY (product_id) REFERENCES product
                                   ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_batch_zone       FOREIGN KEY (zone_warehouse_id, zone_no) REFERENCES storage_zone
                                   ON UPDATE CASCADE ON DELETE SET NULL,
    CONSTRAINT chk_batch_line_no   CHECK (line_no > 0),
    CONSTRAINT chk_batch_quantity  CHECK (quantity > 0),                                -- Б6
    CONSTRAINT chk_batch_price     CHECK (purchase_price >= 0),
    CONSTRAINT chk_batch_zone_pair CHECK ((zone_warehouse_id IS NULL) = (zone_no IS NULL))
);

CREATE TABLE customer_order (                                           -- «order» — зарезервированное слово
    order_id     INTEGER GENERATED ALWAYS AS IDENTITY,
    order_no     VARCHAR(30) NOT NULL,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    shipped_at   TIMESTAMPTZ,
    client_id    INTEGER  NOT NULL,
    warehouse_id INTEGER  NOT NULL,
    employee_id  INTEGER  NOT NULL,
    status_id    SMALLINT NOT NULL,
    CONSTRAINT pk_customer_order        PRIMARY KEY (order_id),
    CONSTRAINT uq_customer_order_no     UNIQUE (order_no),                          -- Б9
    CONSTRAINT fk_order_client          FOREIGN KEY (client_id) REFERENCES client
                                        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_order_warehouse       FOREIGN KEY (warehouse_id) REFERENCES warehouse
                                        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_order_employee        FOREIGN KEY (employee_id) REFERENCES employee
                                        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_order_status          FOREIGN KEY (status_id) REFERENCES order_status
                                        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_order_shipped_after_created CHECK (shipped_at >= created_at)   -- Б11
);

CREATE TABLE order_line (                                               -- слабая сущность
    order_id   INTEGER  NOT NULL,
    line_no    SMALLINT NOT NULL,
    product_id INTEGER  NOT NULL,
    quantity   NUMERIC(12,3) NOT NULL,
    sale_price NUMERIC(12,2) NOT NULL,
    CONSTRAINT pk_order_line            PRIMARY KEY (order_id, line_no),
    CONSTRAINT uq_order_line_product    UNIQUE (order_id, product_id),
    CONSTRAINT fk_order_line_order      FOREIGN KEY (order_id) REFERENCES customer_order
                                        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_order_line_product    FOREIGN KEY (product_id) REFERENCES product
                                        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_order_line_no        CHECK (line_no > 0),
    CONSTRAINT chk_order_line_quantity  CHECK (quantity > 0),                         -- Б6
    CONSTRAINT chk_order_line_price     CHECK (sale_price >= 0)
);

CREATE TABLE stock_movement (
    movement_id        BIGINT GENERATED ALWAYS AS IDENTITY,
    supply_id          INTEGER  NOT NULL,
    batch_line_no      SMALLINT NOT NULL,
    warehouse_id       INTEGER  NOT NULL,
    quantity           NUMERIC(12,3) NOT NULL,
    op_type_id         SMALLINT NOT NULL,
    op_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    employee_id        INTEGER  NOT NULL,
    order_id           INTEGER,
    order_line_no      SMALLINT,
    paired_movement_id BIGINT,
    comment            TEXT,
    CONSTRAINT pk_stock_movement          PRIMARY KEY (movement_id),
    CONSTRAINT uq_movement_paired         UNIQUE (paired_movement_id),               -- Б16
    CONSTRAINT fk_movement_batch          FOREIGN KEY (supply_id, batch_line_no) REFERENCES batch
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_warehouse      FOREIGN KEY (warehouse_id) REFERENCES warehouse
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_op_type        FOREIGN KEY (op_type_id) REFERENCES operation_type
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_employee       FOREIGN KEY (employee_id) REFERENCES employee
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_order_line     FOREIGN KEY (order_id, order_line_no) REFERENCES order_line
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_paired         FOREIGN KEY (paired_movement_id) REFERENCES stock_movement
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_movement_quantity      CHECK (quantity <> 0),
    CONSTRAINT chk_movement_order_pair    CHECK ((order_id IS NULL) = (order_line_no IS NULL))
);

-- ---------------------------------------------------------------------
-- Физическая денормализация (этап 4): текущий остаток партии на складе.
-- Ведётся только триггером на stock_movement, вручную не изменяется.
-- ---------------------------------------------------------------------
CREATE TABLE batch_stock (
    supply_id    INTEGER  NOT NULL,
    line_no      SMALLINT NOT NULL,
    warehouse_id INTEGER  NOT NULL,
    product_id   INTEGER  NOT NULL,          -- копия batch.product_id для быстрых агрегатов
    quantity     NUMERIC(12,3) NOT NULL,
    CONSTRAINT pk_batch_stock          PRIMARY KEY (supply_id, line_no, warehouse_id),
    CONSTRAINT fk_batch_stock_batch    FOREIGN KEY (supply_id, line_no) REFERENCES batch ON DELETE RESTRICT,
    CONSTRAINT fk_batch_stock_wh       FOREIGN KEY (warehouse_id) REFERENCES warehouse ON DELETE RESTRICT,
    CONSTRAINT fk_batch_stock_product  FOREIGN KEY (product_id) REFERENCES product ON DELETE RESTRICT,
    CONSTRAINT chk_batch_stock_nonneg  CHECK (quantity >= 0)                          -- Б1
);
COMMENT ON TABLE batch_stock IS 'Остаток партии на складе = SUM(stock_movement.quantity); ведётся триггером';

-- ---------------------------------------------------------------------
-- Индексы (PK и UNIQUE индексируются автоматически)
-- ---------------------------------------------------------------------
-- П1, П3, П5: остатки по товару и складу; INCLUDE позволяет index-only scan
CREATE INDEX ix_batch_stock_product_wh ON batch_stock (product_id, warehouse_id) INCLUDE (quantity)
    WHERE quantity > 0;
-- П1: товары категории
CREATE INDEX ix_product_category ON product (category_id);
-- П1: поиск по части названия товара
CREATE INDEX ix_product_name_trgm ON product USING gin (name public.gin_trgm_ops);
-- Б5 (FIFO), история партий товара
CREATE INDEX ix_batch_product ON batch (product_id);
-- П3: резерв считается только по незакрытым заказам (shipped_at IS NULL)
CREATE INDEX ix_order_open ON customer_order (warehouse_id) INCLUDE (status_id) WHERE shipped_at IS NULL;
CREATE INDEX ix_order_client ON customer_order (client_id);
CREATE INDEX ix_order_line_product ON order_line (product_id);
-- Журнал движений: история партии (FK, Б1), отгрузки по заказу (FK, Б15)
CREATE INDEX ix_movement_batch ON stock_movement (supply_id, batch_line_no);
CREATE INDEX ix_movement_order_line ON stock_movement (order_id, order_line_no) WHERE order_id IS NOT NULL;
-- П4: отчёт по движениям за период — журнал пишется по возрастанию времени
CREATE INDEX ix_movement_op_at_brin ON stock_movement USING brin (op_at);
-- Приёмки склада за период; FK supply.supplier_id уже покрыт UNIQUE (supplier_id, supply_no)
CREATE INDEX ix_supply_warehouse_date ON supply (warehouse_id, supply_date);

-- ---------------------------------------------------------------------
-- Хранение: запас места на странице для часто обновляемых таблиц
-- ---------------------------------------------------------------------
ALTER TABLE batch_stock    SET (fillfactor = 85);   -- обновляется при каждом движении товара
ALTER TABLE customer_order SET (fillfactor = 90);   -- статус меняется 2–3 раза за жизнь заказа

-- >>>>>>>>>>>>>>>>>>>> 02_logic.sql <<<<<<<<<<<<<<<<<<<<
-- =====================================================================
-- Файл 02: функции и триггеры — реализация бизнес-правил Б1–Б17
-- =====================================================================
SET search_path TO warehouse;

-- ---------------------------------------------------------------------
-- Вспомогательные функции
-- ---------------------------------------------------------------------
CREATE FUNCTION status_id(p_name TEXT) RETURNS SMALLINT
LANGUAGE sql STABLE AS $$ SELECT status_id FROM order_status WHERE name = p_name $$;

CREATE FUNCTION op_type_id(p_name TEXT) RETURNS SMALLINT
LANGUAGE sql STABLE AS $$ SELECT op_type_id FROM operation_type WHERE name = p_name $$;

-- Физический остаток товара на складе (по таблице batch_stock)
CREATE FUNCTION on_hand_qty(p_product INTEGER, p_warehouse INTEGER) RETURNS NUMERIC
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(SUM(quantity), 0) FROM batch_stock
    WHERE product_id = p_product AND warehouse_id = p_warehouse AND quantity > 0
$$;

-- Резерв: строки заказов, статус которых «резервирует»; p_except_order — не учитывать этот заказ
CREATE FUNCTION reserved_qty(p_product INTEGER, p_warehouse INTEGER, p_except_order INTEGER DEFAULT NULL)
RETURNS NUMERIC LANGUAGE sql STABLE AS $$
    SELECT COALESCE(SUM(l.quantity), 0)
    FROM customer_order o
    JOIN order_status s ON s.status_id = o.status_id AND s.reserves_stock
    JOIN order_line  l ON l.order_id = o.order_id
    WHERE o.warehouse_id = p_warehouse AND l.product_id = p_product
      AND o.shipped_at IS NULL                       -- резервирующие статусы не бывают отгружены (Б17); для индекса ix_order_open
      AND o.order_id IS DISTINCT FROM p_except_order
$$;

-- П3: доступный остаток = остаток − резерв
CREATE FUNCTION available_qty(p_product INTEGER, p_warehouse INTEGER) RETURNS NUMERIC
LANGUAGE sql STABLE AS $$
    SELECT on_hand_qty(p_product, p_warehouse) - reserved_qty(p_product, p_warehouse)
$$;

-- П1: доступные товары категории на складе (с необязательным поиском по названию).
-- Идёт от товаров категории к индексу остатков, а не агрегирует весь склад.
CREATE FUNCTION find_available(p_category INTEGER, p_warehouse INTEGER, p_name TEXT DEFAULT NULL)
RETURNS TABLE (product_id INTEGER, sku VARCHAR, name VARCHAR, on_hand NUMERIC, reserved NUMERIC, available NUMERIC)
LANGUAGE sql STABLE AS $$
    WITH res AS (                 -- резерв склада: только незакрытые заказы (частичный индекс ix_order_open)
        SELECT l.product_id, SUM(l.quantity) AS reserved
        FROM customer_order o
        JOIN order_status s ON s.status_id = o.status_id AND s.reserves_stock
        JOIN order_line l ON l.order_id = o.order_id
        WHERE o.warehouse_id = p_warehouse AND o.shipped_at IS NULL
        GROUP BY l.product_id
    )
    SELECT p.product_id, p.sku, p.name, st.on_hand, COALESCE(res.reserved, 0),
           st.on_hand - COALESCE(res.reserved, 0)
    FROM product p
    CROSS JOIN LATERAL (SELECT SUM(bs.quantity) AS on_hand FROM batch_stock bs
                        WHERE bs.product_id = p.product_id AND bs.warehouse_id = p_warehouse
                          AND bs.quantity > 0) st
    LEFT JOIN res ON res.product_id = p.product_id
    WHERE p.category_id = p_category
      AND (p_name IS NULL OR p.name ILIKE '%' || p_name || '%')
      AND st.on_hand - COALESCE(res.reserved, 0) > 0
    ORDER BY p.name
$$;

-- ---------------------------------------------------------------------
-- Б7. Сотрудник на должности с признаком requires_warehouse закреплён за складом
-- ---------------------------------------------------------------------
CREATE FUNCTION trg_employee_check() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.warehouse_id IS NULL AND
       (SELECT requires_warehouse FROM position WHERE position_id = NEW.position_id) THEN
        RAISE EXCEPTION 'Б7: для этой должности обязателен склад (сотрудник %)', NEW.personnel_no;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER employee_check BEFORE INSERT OR UPDATE ON employee
    FOR EACH ROW EXECUTE FUNCTION trg_employee_check();

-- ---------------------------------------------------------------------
-- Заказ: Б3 (переходы статусов), Б4 (неизменяемость конечных), Б17 (дата отгрузки)
-- ---------------------------------------------------------------------
CREATE FUNCTION trg_order_check() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_old TEXT; v_new TEXT; v_old_final BOOLEAN;
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.status_id := COALESCE(NEW.status_id, status_id('новый'));
        IF NEW.status_id <> status_id('новый') OR NEW.shipped_at IS NOT NULL THEN
            RAISE EXCEPTION 'Новый заказ создаётся только в статусе «новый» без даты отгрузки';
        END IF;
        RETURN NEW;
    END IF;

    SELECT name, is_final INTO v_old, v_old_final FROM order_status WHERE status_id = OLD.status_id;

    IF TG_OP = 'DELETE' THEN
        IF v_old_final THEN
            RAISE EXCEPTION 'Б4: заказ % в конечном статусе «%» удалять нельзя', OLD.order_no, v_old;
        END IF;
        RETURN OLD;
    END IF;

    -- UPDATE
    IF v_old_final THEN
        RAISE EXCEPTION 'Б4: заказ % в конечном статусе «%» изменять нельзя', OLD.order_no, v_old;
    END IF;
    IF NEW.status_id <> OLD.status_id THEN
        SELECT name INTO v_new FROM order_status WHERE status_id = NEW.status_id;
        IF (v_old, v_new) NOT IN (('новый','собран'), ('новый','отменён'),
                                  ('собран','отгружен'), ('собран','отменён')) THEN
            RAISE EXCEPTION 'Б3: переход статуса «%» → «%» недопустим', v_old, v_new;
        END IF;
        IF v_new = 'отгружен' AND NEW.shipped_at IS NULL THEN
            NEW.shipped_at := now();
        END IF;
    ELSE
        v_new := v_old;
    END IF;
    IF (v_new = 'отгружен') <> (NEW.shipped_at IS NOT NULL) THEN
        RAISE EXCEPTION 'Б17: дата отгрузки заполняется только у отгруженного заказа';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER order_check BEFORE INSERT OR UPDATE OR DELETE ON customer_order
    FOR EACH ROW EXECUTE FUNCTION trg_order_check();

-- ---------------------------------------------------------------------
-- Строки заказа: менять можно только у «нового» заказа (Б4); Б2 — резерв ≤ доступного
-- ---------------------------------------------------------------------
CREATE FUNCTION trg_order_line_check() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_order customer_order%ROWTYPE;
    v_avail NUMERIC;
BEGIN
    SELECT * INTO v_order FROM customer_order
    WHERE order_id = CASE WHEN TG_OP = 'DELETE' THEN OLD.order_id ELSE NEW.order_id END;

    IF v_order.status_id <> status_id('новый') THEN
        -- каскадное удаление строк вместе с «новым» заказом сюда не попадает
        RAISE EXCEPTION 'Б4: строки заказа % можно менять только в статусе «новый»', v_order.order_no;
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;

    -- Б2: сериализуем резервирование одного товара на одном складе
    PERFORM pg_advisory_xact_lock(v_order.warehouse_id, NEW.product_id);
    v_avail := on_hand_qty(NEW.product_id, v_order.warehouse_id)
             - reserved_qty(NEW.product_id, v_order.warehouse_id, NEW.order_id)
             - COALESCE((SELECT SUM(quantity) FROM order_line
                         WHERE order_id = NEW.order_id AND product_id = NEW.product_id
                           AND line_no <> NEW.line_no), 0);
    IF NEW.quantity > v_avail THEN
        RAISE EXCEPTION 'Б2: резерв % превышает доступный остаток % (товар %, склад %)',
            NEW.quantity, v_avail, NEW.product_id, v_order.warehouse_id;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER order_line_check BEFORE INSERT OR UPDATE OR DELETE ON order_line
    FOR EACH ROW EXECUTE FUNCTION trg_order_line_check();

-- ---------------------------------------------------------------------
-- Б4. Проведённая поставка неизменяема; у её партий меняется только размещение
-- ---------------------------------------------------------------------
CREATE FUNCTION trg_supply_check() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.is_posted THEN
        RAISE EXCEPTION 'Б4: поставка % проведена, изменять и удалять её нельзя', OLD.supply_no;
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
CREATE TRIGGER supply_check BEFORE UPDATE OR DELETE ON supply
    FOR EACH ROW EXECUTE FUNCTION trg_supply_check();

CREATE FUNCTION trg_batch_check() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_posted BOOLEAN;
BEGIN
    SELECT is_posted INTO v_posted FROM supply
    WHERE supply_id = CASE WHEN TG_OP = 'DELETE' THEN OLD.supply_id ELSE NEW.supply_id END;
    -- v_posted IS NULL: поставка уже удаляется (каскад ON DELETE CASCADE удаляет её позиции)
    IF v_posted IS NOT TRUE THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;
    IF TG_OP = 'UPDATE' AND
       (NEW.supply_id, NEW.line_no, NEW.product_id, NEW.quantity, NEW.purchase_price, NEW.expires_on)
       IS NOT DISTINCT FROM
       (OLD.supply_id, OLD.line_no, OLD.product_id, OLD.quantity, OLD.purchase_price, OLD.expires_on) THEN
        RETURN NEW;                                   -- размещение: меняются только зона и ячейка
    END IF;
    RAISE EXCEPTION 'Б4: партии проведённой поставки изменять нельзя (можно только размещать)';
END $$;
CREATE TRIGGER batch_check BEFORE INSERT OR UPDATE OR DELETE ON batch
    FOR EACH ROW EXECUTE FUNCTION trg_batch_check();

-- ---------------------------------------------------------------------
-- Журнал движений: проверки до вставки (Б12, Б14, Б15, Б16)
-- ---------------------------------------------------------------------
CREATE FUNCTION trg_movement_before() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    t operation_type%ROWTYPE;
    b batch%ROWTYPE;
    v_line_product INTEGER;
    v_order_wh INTEGER;
BEGIN
    SELECT * INTO t FROM operation_type WHERE op_type_id = NEW.op_type_id;
    SELECT * INTO b FROM batch WHERE supply_id = NEW.supply_id AND line_no = NEW.batch_line_no;

    -- Б14: знак количества
    IF t.sign <> 0 AND sign(NEW.quantity) <> t.sign THEN
        RAISE EXCEPTION 'Б14: для операции «%» количество должно быть %', t.name,
            CASE t.sign WHEN 1 THEN 'положительным' ELSE 'отрицательным' END;
    END IF;

    -- Б15: ссылка на строку заказа обязательна ровно для операций «по заказу»
    IF t.requires_order_line <> (NEW.order_id IS NOT NULL) THEN
        RAISE EXCEPTION 'Б15: операция «%» % ссылки на строку заказа', t.name,
            CASE WHEN t.requires_order_line THEN 'требует' ELSE 'не допускает' END;
    END IF;
    IF NEW.order_id IS NOT NULL THEN
        SELECT l.product_id, o.warehouse_id INTO v_line_product, v_order_wh
        FROM order_line l JOIN customer_order o USING (order_id)
        WHERE l.order_id = NEW.order_id AND l.line_no = NEW.order_line_no;
        IF v_line_product <> b.product_id OR v_order_wh <> NEW.warehouse_id THEN
            RAISE EXCEPTION 'Б15: товар партии или склад не совпадают со строкой заказа';
        END IF;
        -- Б12: просроченный товар не отгружается
        IF b.expires_on < current_date THEN
            RAISE EXCEPTION 'Б12: партия %/% просрочена (годен до %)', b.supply_id, b.line_no, b.expires_on;
        END IF;
    END IF;

    -- Б16: ссылка на парное движение только у парных операций
    IF NOT t.is_paired AND NEW.paired_movement_id IS NOT NULL THEN
        RAISE EXCEPTION 'Б16: операция «%» не бывает парной', t.name;
    END IF;

    -- приход — только на склад поставки
    IF t.name = 'приход' AND NEW.warehouse_id <> (SELECT warehouse_id FROM supply WHERE supply_id = NEW.supply_id) THEN
        RAISE EXCEPTION 'Приход оформляется только на склад поставки';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER movement_before BEFORE INSERT ON stock_movement
    FOR EACH ROW EXECUTE FUNCTION trg_movement_before();

-- Б1: пересчёт остатка партии; CHECK (quantity >= 0) в batch_stock не даёт уйти в минус.
-- SECURITY DEFINER — пользователи не получают прав на batch_stock напрямую.
CREATE FUNCTION trg_movement_after() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = warehouse AS $$
BEGIN
    -- сначала UPDATE: у INSERT ... ON CONFLICT CHECK проверяется по вставляемой (отрицательной) строке
    UPDATE batch_stock SET quantity = quantity + NEW.quantity
    WHERE supply_id = NEW.supply_id AND line_no = NEW.batch_line_no AND warehouse_id = NEW.warehouse_id;
    IF NOT FOUND THEN
        INSERT INTO batch_stock (supply_id, line_no, warehouse_id, product_id, quantity)
        SELECT NEW.supply_id, NEW.batch_line_no, NEW.warehouse_id, b.product_id, NEW.quantity
        FROM batch b WHERE b.supply_id = NEW.supply_id AND b.line_no = NEW.batch_line_no;
    END IF;
    RETURN NULL;
EXCEPTION WHEN check_violation THEN
    RAISE EXCEPTION 'Б1: остаток партии %/% на складе % стал бы отрицательным',
        NEW.supply_id, NEW.batch_line_no, NEW.warehouse_id;
END $$;
CREATE TRIGGER movement_after AFTER INSERT ON stock_movement
    FOR EACH ROW EXECUTE FUNCTION trg_movement_after();

-- Б4: журнал неизменяем. Разрешено только один раз проставить ссылку на парное движение.
CREATE FUNCTION trg_movement_immutable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.paired_movement_id IS NULL
       AND (to_jsonb(NEW) - 'paired_movement_id') = (to_jsonb(OLD) - 'paired_movement_id') THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION 'Б4: журнал движений не изменяется; исправление — корректирующим движением';
END $$;
CREATE TRIGGER movement_immutable BEFORE UPDATE OR DELETE ON stock_movement
    FOR EACH ROW EXECUTE FUNCTION trg_movement_immutable();

-- Б16: проверка пары в конце транзакции (отложенный триггер)
CREATE FUNCTION trg_movement_pair() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NOT (SELECT is_paired FROM operation_type WHERE op_type_id = NEW.op_type_id) THEN
        RETURN NULL;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM stock_movement p
        WHERE (p.paired_movement_id = NEW.movement_id OR p.movement_id = NEW.paired_movement_id)
          AND p.op_type_id = NEW.op_type_id
          AND p.supply_id = NEW.supply_id AND p.batch_line_no = NEW.batch_line_no
          AND p.quantity = -NEW.quantity AND p.warehouse_id <> NEW.warehouse_id) THEN
        RAISE EXCEPTION 'Б16: у движения % нет парного движения на другом складе', NEW.movement_id;
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER movement_pair AFTER INSERT ON stock_movement
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION trg_movement_pair();

-- ---------------------------------------------------------------------
-- Операции склада (процессы этапа 1)
-- ---------------------------------------------------------------------
-- Приёмка: проведение поставки — приход по каждой партии
CREATE FUNCTION post_supply(p_supply_id INTEGER, p_employee_id INTEGER) RETURNS VOID
LANGUAGE plpgsql AS $$
DECLARE
    s supply%ROWTYPE;
BEGIN
    SELECT * INTO s FROM supply WHERE supply_id = p_supply_id FOR UPDATE;
    IF s.is_posted THEN
        RAISE EXCEPTION 'Поставка % уже проведена', s.supply_no;
    END IF;
    -- приход датируется днём поставки
    INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, op_at, employee_id, comment)
    SELECT b.supply_id, b.line_no, s.warehouse_id, b.quantity, op_type_id('приход'), s.supply_date, p_employee_id,
           'Приёмка по поставке ' || s.supply_no
    FROM batch b WHERE b.supply_id = p_supply_id ORDER BY b.line_no;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'В поставке % нет позиций', s.supply_no;
    END IF;
    UPDATE supply SET is_posted = true WHERE supply_id = p_supply_id;
END $$;

-- Отгрузка заказа: списание по FIFO (Б5), без просроченных партий (Б12)
CREATE FUNCTION ship_order(p_order_id INTEGER, p_employee_id INTEGER, p_at TIMESTAMPTZ DEFAULT now()) RETURNS VOID
LANGUAGE plpgsql AS $$
DECLARE
    o customer_order%ROWTYPE;
    l order_line%ROWTYPE;
    r RECORD;
    v_left NUMERIC; v_take NUMERIC;
BEGIN
    SELECT * INTO o FROM customer_order WHERE order_id = p_order_id FOR UPDATE;
    IF o.status_id <> status_id('собран') THEN
        RAISE EXCEPTION 'Б3: отгрузить можно только заказ в статусе «собран»';
    END IF;
    FOR l IN SELECT * FROM order_line WHERE order_id = p_order_id ORDER BY line_no LOOP
        v_left := l.quantity;
        FOR r IN
            SELECT bs.supply_id, bs.line_no, bs.quantity
            FROM batch_stock bs
            JOIN batch  b ON b.supply_id = bs.supply_id AND b.line_no = bs.line_no
            JOIN supply s ON s.supply_id = bs.supply_id
            WHERE bs.product_id = l.product_id AND bs.warehouse_id = o.warehouse_id
              AND bs.quantity > 0 AND (b.expires_on IS NULL OR b.expires_on >= current_date)
            ORDER BY s.supply_date, bs.supply_id, bs.line_no                 -- FIFO
            FOR UPDATE OF bs
        LOOP
            EXIT WHEN v_left = 0;
            v_take := LEAST(v_left, r.quantity);
            INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id,
                                        op_at, employee_id, order_id, order_line_no)
            VALUES (r.supply_id, r.line_no, o.warehouse_id, -v_take, op_type_id('отгрузка'),
                    p_at, p_employee_id, l.order_id, l.line_no);
            v_left := v_left - v_take;
        END LOOP;
        IF v_left > 0 THEN
            RAISE EXCEPTION 'Б1: не хватает % ед. товара % на складе %', v_left, l.product_id, o.warehouse_id;
        END IF;
    END LOOP;
    UPDATE customer_order SET status_id = status_id('отгружен'), shipped_at = p_at WHERE order_id = p_order_id;
END $$;

-- Перемещение партии между складами: два парных движения (Б16)
CREATE FUNCTION transfer_batch(p_supply_id INTEGER, p_line_no SMALLINT, p_from INTEGER, p_to INTEGER,
                               p_qty NUMERIC, p_employee_id INTEGER, p_at TIMESTAMPTZ DEFAULT now()) RETURNS BIGINT
LANGUAGE plpgsql AS $$
DECLARE
    v_out BIGINT; v_in BIGINT;
BEGIN
    IF p_from = p_to OR p_qty <= 0 THEN
        RAISE EXCEPTION 'Перемещение: склады должны различаться, количество > 0';
    END IF;
    INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, op_at, employee_id)
    VALUES (p_supply_id, p_line_no, p_from, -p_qty, op_type_id('перемещение'), p_at, p_employee_id)
    RETURNING movement_id INTO v_out;
    INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, op_at, employee_id,
                                paired_movement_id)
    VALUES (p_supply_id, p_line_no, p_to, p_qty, op_type_id('перемещение'), p_at, p_employee_id, v_out)
    RETURNING movement_id INTO v_in;
    RETURN v_in;
END $$;

-- Все функции схемы работают с фиксированным search_path (защита от подмены объектов)
DO $$
DECLARE f regprocedure;
BEGIN
    FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'warehouse'::regnamespace LOOP
        EXECUTE format('ALTER FUNCTION %s SET search_path = warehouse', f);
    END LOOP;
END $$;

-- >>>>>>>>>>>>>>>>>>>> 03_views_roles.sql <<<<<<<<<<<<<<<<<<<<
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

-- >>>>>>>>>>>>>>>>>>>> 04_seed.sql <<<<<<<<<<<<<<<<<<<<
-- =====================================================================
-- Файл 04: начальные данные (DML)
-- Порядок вставки: справочники → независимые таблицы → документы →
-- строки документов → операции склада. Движения товара не вставляются
-- «готовыми»: их создают функции приёмки, отгрузки и перемещения, а
-- остатки batch_stock считает триггер.
-- Покрытие: все значения справочников, NULL (отчество, email, срок
-- годности, зона, склад у сотрудника), граничные значения (цена 0,
-- min_stock 0, дробное количество, просроченная и скоро истекающая
-- партия), черновик поставки, все статусы заказа и все типы операций.
-- =====================================================================
SET search_path TO warehouse;
SET TIME ZONE 'Europe/Moscow';

-- ---------- Справочники: все значения перечислений ----------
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

-- ---------- Каталог: 6 категорий (одна пустая), 15 товаров ----------
INSERT INTO category (name, description) VALUES
    ('Электроника', 'Гаджеты и электроника'),
    ('Аксессуары', NULL),
    ('Продукты', 'Товары со сроком годности'),
    ('Бытовая химия', NULL),
    ('Товары для дома', NULL),
    ('Канцелярия', 'Новая категория, товаров пока нет');

INSERT INTO product (sku, name, category_id, unit_id, min_stock, shelf_life_days) VALUES
    ('EL-001', 'Наушники беспроводные',          1, 1,  10, NULL),
    ('EL-002', 'Зарядное устройство USB-C',      1, 1,  20, NULL),
    ('EL-003', 'Умная колонка',                  1, 1,   5, NULL),
    ('AC-001', 'Чехол для смартфона',            2, 1, 100, NULL),
    ('AC-002', 'Кабель витая пара, на отрез',    2, 4, 100, NULL),
    ('FD-001', 'Кофе молотый',                   3, 2,   5, 365),
    ('FD-002', 'Чай зелёный',                    3, 5,  10, 540),
    ('FD-003', 'Мёд цветочный',                  3, 2,   2, 730),
    ('CH-001', 'Средство для мытья посуды',      4, 3,  15, 730),
    ('CH-002', 'Стиральный порошок',             4, 2,  20, 1095),
    ('CH-003', 'Освежитель воздуха',             4, 1,   0, 1095),   -- граница: min_stock = 0
    ('HM-001', 'Плед флисовый',                  5, 1,   3, NULL),
    ('HM-002', 'Набор кухонных полотенец',       5, 5,   5, NULL),
    ('HM-003', 'Лампа настольная',               5, 1,  20, NULL),
    ('FD-004', 'Молоко ультрапастеризованное',   3, 3,  10, 180);

-- ---------- Склады и зоны (все типы зон) ----------
INSERT INTO warehouse (name, address, capacity) VALUES
    ('Склад Север',  'Москва, ул. Складская, 1',        5000),
    ('Склад Юг',     'Москва, ул. Промышленная, 7',     3000),
    ('Склад Восток', 'Казань, ул. Логистическая, 15',   2000);

INSERT INTO storage_zone (warehouse_id, zone_no, name, zone_type_id) VALUES
    (1, 1, 'A — стеллажи',   1), (1, 2, 'B — паллеты', 2), (1, 3, 'C — холодильник', 3),
    (1, 4, 'Приёмка',        4), (1, 5, 'Отгрузка',    5),
    (2, 1, 'A — стеллажи',   1), (2, 2, 'C — холодильник', 3),
    (3, 1, 'A — стеллажи',   1), (3, 2, 'B — паллеты', 2);

-- ---------- Поставщики (ИНН из 10 и 12 цифр, контакт может быть NULL) ----------
INSERT INTO supplier (name, inn, contact) VALUES
    ('ООО «ТехноПоставка»',   '7701234567',   'sales@techno.example'),
    ('ООО «Кофейный двор»',   '7709876543',   '+74950000000'),
    ('АО «ХимПром»',          '5003012345',   'opt@himprom.example'),
    ('ИП Соколова А. В.',     '770512345678', NULL),
    ('ООО «Уютный дом»',      '1655098765',   'zakaz@uyut.example'),
    ('ООО «Молочная ферма»',  '5029112233',   'milk@ferma.example');

-- ---------- Клиенты: 13 (отчество и email могут быть NULL; №13 без заказов) ----------
INSERT INTO client (last_name, first_name, middle_name, phone, email) VALUES
    ('Иванов',    'Иван',      'Иванович',     '+79001234567', 'ivanov@example.com'),
    ('Петрова',   'Анна',      NULL,           '+79007654321', NULL),
    ('Сидоров',   'Павел',     'Андреевич',    '+79161112233', 'sidorov@example.com'),
    ('Кузнецова', 'Мария',     'Олеговна',     '+79162223344', 'm.kuz@example.com'),
    ('Морозов',   'Кирилл',    NULL,           '+79163334455', NULL),
    ('Лебедева',  'Юлия',      'Андреевна',    '+79164445566', 'lebedeva@example.com'),
    ('Новиков',   'Артём',     'Сергеевич',    '+79165556677', 'novikov@example.com'),
    ('Фёдорова',  'Елена',     NULL,           '+79166667788', 'fedorova@example.com'),
    ('Гусев',     'Максим',    'Ильич',        '+79167778899', NULL),
    ('Титова',    'Ольга',     'Петровна',     '+79168889900', 'titova@example.com'),
    ('Ершов',     'Николай',   NULL,           '+79169990011', 'ershov@example.com'),
    ('Ковалёва',  'Дарья',     'Викторовна',   '+79170001122', 'kovaleva@example.com'),
    ('Григорьев', 'Степан',    NULL,           '+79171112233', NULL);

-- ---------- Сотрудники: все должности; админ/менеджеры без склада; один уволен ----------
INSERT INTO employee (personnel_no, last_name, first_name, middle_name, position_id, warehouse_id, dismissed_on) VALUES
    ('M-001', 'Смирнова', 'Ольга',  'Игоревна',    1, NULL, NULL),
    ('M-002', 'Орлов',    'Денис',  NULL,          1, NULL, NULL),
    ('K-001', 'Кузнецов', 'Пётр',   'Алексеевич',  2, 1,    NULL),
    ('K-002', 'Соколов',  'Илья',   NULL,          2, 2,    NULL),
    ('K-003', 'Волкова',  'Марина', 'Сергеевна',   2, 3,    NULL),
    ('A-001', 'Попов',    'Андрей', 'Викторович',  3, NULL, NULL),
    ('K-004', 'Зайцев',   'Роман',  NULL,          2, 1,    '2026-10-31'),
    ('M-003', 'Белова',   'Ирина',  NULL,          1, NULL, NULL),
    ('K-005', 'Никитин',  'Олег',   'Павлович',    2, 1,    NULL);

-- ---------- Поставки: 10 (последняя — черновик, не проведена) ----------
INSERT INTO supply (supply_no, supply_date, supplier_id, warehouse_id, employee_id) VALUES
    ('П-1001', '2026-10-05', 1, 1, 3),
    ('П-1002', '2026-11-10', 1, 1, 3),
    ('К-0001', '2025-10-01', 2, 1, 7),      -- старая поставка кофе: партия просрочена
    ('Х-0101', '2026-10-20', 3, 1, 9),
    ('Х-0102', '2026-11-05', 3, 2, 4),
    ('Д-0050', '2026-11-12', 5, 1, 3),
    ('М-0007', '2026-11-28', 6, 1, 9),
    ('П-1003', '2026-11-15', 1, 2, 4),
    ('С-0001', '2026-11-20', 4, 3, 5),
    ('П-1004', '2026-12-05', 1, 3, 5);      -- черновик

-- ---------- Партии: 23 (дробные количества, цена 0, NULL и разные сроки годности) ----------
INSERT INTO batch (supply_id, line_no, product_id, quantity, purchase_price, expires_on) VALUES
    (1, 1,  1,  30,     1500.00, NULL),
    (1, 2,  2,  50,      400.00, NULL),
    (1, 3,  4, 100,      150.00, NULL),
    (2, 1,  1,  40,     1450.00, NULL),
    (2, 2,  3,  15,     3200.00, NULL),
    (3, 1,  6,  10,      800.00, current_date - 35),     -- просрочена
    (3, 2,  7,  20,      250.00, current_date + 200),
    (4, 1,  9,  60,      120.00, current_date + 600),
    (4, 2, 10,  80,       90.00, current_date + 900),
    (4, 3, 11,  40,        0.00, current_date + 900),    -- граница: бесплатные образцы
    (5, 1,  9,  30,      118.00, current_date + 620),
    (5, 2, 10,  25.500,   92.00, current_date + 900),    -- дробное количество, кг
    (6, 1, 12,  20,      900.00, NULL),
    (6, 2, 13,  35,      300.00, NULL),
    (6, 3, 14,   8,     1700.00, NULL),
    (7, 1, 15,  48,       75.00, current_date + 5),      -- скоро истекает
    (7, 2,  8,  12.750,  600.00, current_date + 700),
    (8, 1,  2,  30,      410.00, NULL),
    (8, 2,  5, 500,       25.00, NULL),
    (9, 1,  6,  15.500,  820.00, current_date + 300),
    (9, 2, 12,  10,      880.00, NULL),
    (10, 1, 3,  10,     3150.00, NULL),
    (10, 2, 14,  5,     1650.00, NULL);

-- ---------- Приёмка: проведение поставок 1–9 (создаёт движения «приход») ----------
DO $$
BEGIN
    PERFORM post_supply(1, 3); PERFORM post_supply(2, 3); PERFORM post_supply(3, 3);
    PERFORM post_supply(4, 9); PERFORM post_supply(5, 4); PERFORM post_supply(6, 3);
    PERFORM post_supply(7, 9); PERFORM post_supply(8, 4); PERFORM post_supply(9, 5);
END $$;

-- ---------- Размещение партий по зонам (часть остаётся неразмещённой: NULL) ----------
UPDATE batch SET zone_warehouse_id = 1, zone_no = 1, cell = 'A-01-03' WHERE (supply_id, line_no) IN ((1,1), (2,1), (2,2));
UPDATE batch SET zone_warehouse_id = 1, zone_no = 2, cell = 'B-02-01' WHERE (supply_id, line_no) IN ((4,1), (4,2), (6,1));
UPDATE batch SET zone_warehouse_id = 1, zone_no = 3, cell = 'C-01-01' WHERE (supply_id, line_no) IN ((7,1), (7,2));
UPDATE batch SET zone_warehouse_id = 2, zone_no = 1, cell = 'A-03-02' WHERE (supply_id, line_no) IN ((8,1), (8,2));

-- ---------- Перемещение, списание, инвентаризация ----------
DO $$
BEGIN
    PERFORM transfer_batch(1, 2::SMALLINT, 1, 3, 10, 3, '2026-11-14 11:00+03');   -- зарядки: Север → Восток
    PERFORM transfer_batch(4, 1::SMALLINT, 1, 2, 15, 9, '2026-11-18 15:30+03');   -- средство: Север → Юг
END $$;
INSERT INTO stock_movement (supply_id, batch_line_no, warehouse_id, quantity, op_type_id, op_at, employee_id, comment) VALUES
    (1, 2, 1, -2,   op_type_id('списание'),      '2026-11-16 10:00+03', 6, 'Брак: повреждена упаковка'),
    (6, 1, 1, -1,   op_type_id('списание'),      '2026-11-19 12:30+03', 6, 'Брак: дефект ткани'),
    (4, 2, 1, -1.5, op_type_id('корректировка'), '2026-11-30 18:00+03', 9, 'Инвентаризация: недостача'),
    (6, 2, 1,  1,   op_type_id('корректировка'), '2026-11-30 18:10+03', 3, 'Инвентаризация: излишек');

-- ---------- Заказы: 15 (все статусы) ----------
INSERT INTO customer_order (order_no, created_at, client_id, warehouse_id, employee_id) VALUES
    ('З-0001', '2026-11-20 10:15+03',  1, 1, 1),
    ('З-0002', '2026-11-21 12:40+03',  2, 1, 1),
    ('З-0003', '2026-11-22 09:05+03',  3, 1, 2),
    ('З-0004', '2026-11-23 16:30+03',  4, 2, 2),
    ('З-0005', '2026-11-25 11:00+03',  5, 1, 8),
    ('З-0006', '2026-11-26 14:20+03',  6, 1, 1),
    ('З-0007', '2026-11-27 10:45+03',  7, 2, 2),
    ('З-0008', '2026-11-29 13:10+03',  1, 3, 8),
    ('З-0009', '2026-12-01 09:30+03',  8, 1, 1),
    ('З-0010', '2026-12-02 15:15+03',  9, 1, 2),
    ('З-0011', '2026-12-03 11:50+03', 10, 1, 8),
    ('З-0012', '2026-12-04 10:05+03', 11, 2, 2),
    ('З-0013', '2026-12-04 17:25+03',  3, 1, 1),
    ('З-0014', '2026-12-05 12:00+03', 12, 1, 1),
    ('З-0015', '2026-12-06 18:40+03',  2, 3, 8);

-- ---------- Строки заказов: 24 (резерв проверяется триггером, Б2) ----------
INSERT INTO order_line (order_id, line_no, product_id, quantity, sale_price) VALUES
    (1, 1,  1,  2,    2990.00), (1, 2,  2,  1,     990.00),
    (2, 1,  1, 35,    2900.00),                                      -- FIFO через две партии
    (3, 1,  9,  3,     250.00), (3, 2, 10,  5,     180.00), (3, 3, 11, 2, 199.00),
    (4, 1,  9,  4,     260.00), (4, 2, 10,  2.500, 185.00),
    (5, 1, 12,  2,    1990.00), (5, 2, 13,  3,     590.00),
    (6, 1,  4, 10,     490.00),
    (7, 1,  5, 120,     60.00), (7, 2,  2,  3,    1050.00),
    (8, 1,  6,  2.500, 1600.00),
    (9, 1,  3,  1,    5990.00), (9, 2,  1,  1,    2990.00),
    (10, 1, 15, 6,     120.00), (10, 2, 8,  1.500, 1100.00),
    (11, 1, 14, 1,    3490.00),
    (12, 1,  2, 2,    1000.00),
    (13, 1,  7, 2,     450.00),
    (14, 1, 13, 1,     590.00), (14, 2, 12, 1,    1990.00),
    (15, 1, 12, 1,    1950.00);

-- ---------- Жизненный цикл заказов ----------
UPDATE customer_order SET status_id = status_id('собран')
WHERE order_no IN ('З-0001','З-0002','З-0003','З-0004','З-0005','З-0006','З-0007','З-0008','З-0009','З-0010','З-0014');

DO $$
BEGIN
    -- отгрузка кладовщиком своего склада: списание по FIFO
    PERFORM ship_order(1, 3, '2026-11-21 09:00+03'); PERFORM ship_order(2, 3, '2026-11-22 10:30+03');
    PERFORM ship_order(3, 3, '2026-11-23 11:15+03'); PERFORM ship_order(4, 4, '2026-11-24 09:40+03');
    PERFORM ship_order(5, 3, '2026-11-26 14:00+03'); PERFORM ship_order(6, 3, '2026-11-27 10:20+03');
    PERFORM ship_order(7, 4, '2026-11-28 16:00+03'); PERFORM ship_order(8, 5, '2026-11-30 12:00+03');
END $$;

UPDATE customer_order SET status_id = status_id('отменён') WHERE order_no IN ('З-0013', 'З-0014');
-- Итог: отгружено 8, собрано 2 (З-0009, З-0010), новых 3 (З-0011, З-0012, З-0015), отменено 2

-- Для удобства в pgAdmin и psql: новые подключения к этой базе сразу видят схему
-- warehouse (запросы из 05_queries.sql можно выполнять по одному) и московское время.
DO $$ BEGIN
    EXECUTE format('ALTER DATABASE %I SET search_path = warehouse, public', current_database());
    EXECUTE format('ALTER DATABASE %I SET timezone = %L', current_database(), 'Europe/Moscow');
END $$;

-- Готово. Проверка: сколько строк в основных таблицах
SELECT 'товары' AS таблица, COUNT(*) AS строк FROM warehouse.product
UNION ALL SELECT 'клиенты', COUNT(*) FROM warehouse.client
UNION ALL SELECT 'поставки', COUNT(*) FROM warehouse.supply
UNION ALL SELECT 'партии', COUNT(*) FROM warehouse.batch
UNION ALL SELECT 'заказы', COUNT(*) FROM warehouse.customer_order
UNION ALL SELECT 'строки заказов', COUNT(*) FROM warehouse.order_line
UNION ALL SELECT 'движения товара', COUNT(*) FROM warehouse.stock_movement;
