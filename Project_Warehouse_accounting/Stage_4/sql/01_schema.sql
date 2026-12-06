-- =====================================================================
-- Этап 4. Физическая модель: «Складской учёт интернет-магазина»
-- СУБД: PostgreSQL 16
-- Файл 1/5: схема, таблицы, ограничения, индексы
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
    unit_id  SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code     VARCHAR(10) NOT NULL UNIQUE,
    name     VARCHAR(50) NOT NULL UNIQUE
);
COMMENT ON TABLE unit IS 'Единица измерения';

CREATE TABLE zone_type (
    zone_type_id SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name         VARCHAR(50) NOT NULL UNIQUE,
    description  TEXT
);
COMMENT ON TABLE zone_type IS 'Тип зоны хранения';

CREATE TABLE position (
    position_id        SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name               VARCHAR(50) NOT NULL UNIQUE,
    requires_warehouse BOOLEAN NOT NULL DEFAULT false
);
COMMENT ON TABLE position IS 'Должность';

CREATE TABLE order_status (
    status_id      SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name           VARCHAR(30) NOT NULL UNIQUE,
    reserves_stock BOOLEAN NOT NULL,
    is_final       BOOLEAN NOT NULL
);
COMMENT ON TABLE order_status IS 'Статус заказа';

CREATE TABLE operation_type (
    op_type_id          SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name                VARCHAR(30) NOT NULL UNIQUE,
    sign                SMALLINT NOT NULL CHECK (sign IN (-1, 0, 1)),
    requires_order_line BOOLEAN NOT NULL DEFAULT false,
    is_paired           BOOLEAN NOT NULL DEFAULT false
);
COMMENT ON TABLE operation_type IS 'Тип операции движения товара; sign = 0 — знак любой';

-- ---------------------------------------------------------------------
-- Основные таблицы
-- ---------------------------------------------------------------------
CREATE TABLE category (
    category_id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(100) NOT NULL UNIQUE,
    description TEXT
);

CREATE TABLE product (
    product_id      INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sku             VARCHAR(32)  NOT NULL UNIQUE,                       -- Б8
    name            VARCHAR(200) NOT NULL,
    category_id     INTEGER  NOT NULL REFERENCES category ON UPDATE CASCADE ON DELETE RESTRICT,
    unit_id         SMALLINT NOT NULL REFERENCES unit     ON UPDATE CASCADE ON DELETE RESTRICT,
    min_stock       NUMERIC(12,3) NOT NULL DEFAULT 0 CHECK (min_stock >= 0),
    shelf_life_days INTEGER CHECK (shelf_life_days > 0)
);

CREATE TABLE warehouse (
    warehouse_id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name         VARCHAR(100) NOT NULL UNIQUE,
    address      VARCHAR(300) NOT NULL,
    capacity     INTEGER NOT NULL CHECK (capacity > 0)
);

CREATE TABLE storage_zone (                                             -- слабая сущность
    warehouse_id INTEGER  NOT NULL REFERENCES warehouse ON UPDATE CASCADE ON DELETE CASCADE,
    zone_no      SMALLINT NOT NULL CHECK (zone_no > 0),
    name         VARCHAR(50) NOT NULL,
    zone_type_id SMALLINT NOT NULL REFERENCES zone_type ON UPDATE CASCADE ON DELETE RESTRICT,
    PRIMARY KEY (warehouse_id, zone_no),
    UNIQUE (warehouse_id, name)
);

CREATE TABLE supplier (
    supplier_id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(200) NOT NULL UNIQUE,
    inn         VARCHAR(12)  NOT NULL UNIQUE CHECK (inn ~ '^[0-9]{10}([0-9]{2})?$'),
    contact     VARCHAR(200)
);

CREATE TABLE client (
    client_id   INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    last_name   VARCHAR(100) NOT NULL,
    first_name  VARCHAR(100) NOT NULL,
    middle_name VARCHAR(100),
    phone       VARCHAR(16)  NOT NULL CHECK (phone ~ '^\+7[0-9]{10}$'),
    email       VARCHAR(254) UNIQUE CHECK (position('@' IN email) > 1)
);

CREATE TABLE employee (
    employee_id  INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    personnel_no VARCHAR(20)  NOT NULL UNIQUE,                          -- Б10
    last_name    VARCHAR(100) NOT NULL,
    first_name   VARCHAR(100) NOT NULL,
    middle_name  VARCHAR(100),
    position_id  SMALLINT NOT NULL REFERENCES position  ON UPDATE CASCADE ON DELETE RESTRICT,
    warehouse_id INTEGER           REFERENCES warehouse ON UPDATE CASCADE ON DELETE RESTRICT,
    dismissed_on DATE
);

CREATE TABLE supply (
    supply_id    INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    supply_no    VARCHAR(30) NOT NULL,
    supply_date  DATE        NOT NULL,
    supplier_id  INTEGER NOT NULL REFERENCES supplier  ON UPDATE CASCADE ON DELETE RESTRICT,
    warehouse_id INTEGER NOT NULL REFERENCES warehouse ON UPDATE CASCADE ON DELETE RESTRICT,
    employee_id  INTEGER NOT NULL REFERENCES employee  ON UPDATE CASCADE ON DELETE RESTRICT,
    is_posted    BOOLEAN NOT NULL DEFAULT false,
    UNIQUE (supplier_id, supply_no)                                     -- Б13
);

CREATE TABLE batch (                                                    -- слабая сущность «Партия»
    supply_id         INTEGER  NOT NULL REFERENCES supply ON UPDATE CASCADE ON DELETE CASCADE,
    line_no           SMALLINT NOT NULL CHECK (line_no > 0),
    product_id        INTEGER  NOT NULL REFERENCES product ON UPDATE CASCADE ON DELETE RESTRICT,
    quantity          NUMERIC(12,3) NOT NULL CHECK (quantity > 0),          -- Б6
    purchase_price    NUMERIC(12,2) NOT NULL CHECK (purchase_price >= 0),
    expires_on        DATE,
    zone_warehouse_id INTEGER,
    zone_no           SMALLINT,
    cell              VARCHAR(20),
    PRIMARY KEY (supply_id, line_no),
    FOREIGN KEY (zone_warehouse_id, zone_no) REFERENCES storage_zone
        ON UPDATE CASCADE ON DELETE SET NULL,
    CHECK ((zone_warehouse_id IS NULL) = (zone_no IS NULL))
);

CREATE TABLE customer_order (                                           -- «order» — зарезервированное слово
    order_id     INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_no     VARCHAR(30) NOT NULL UNIQUE,                           -- Б9
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    shipped_at   TIMESTAMPTZ CHECK (shipped_at >= created_at),           -- Б11
    client_id    INTEGER  NOT NULL REFERENCES client       ON UPDATE CASCADE ON DELETE RESTRICT,
    warehouse_id INTEGER  NOT NULL REFERENCES warehouse    ON UPDATE CASCADE ON DELETE RESTRICT,
    employee_id  INTEGER  NOT NULL REFERENCES employee     ON UPDATE CASCADE ON DELETE RESTRICT,
    status_id    SMALLINT NOT NULL REFERENCES order_status ON UPDATE CASCADE ON DELETE RESTRICT
);

CREATE TABLE order_line (                                               -- слабая сущность
    order_id   INTEGER  NOT NULL REFERENCES customer_order ON UPDATE CASCADE ON DELETE CASCADE,
    line_no    SMALLINT NOT NULL CHECK (line_no > 0),
    product_id INTEGER  NOT NULL REFERENCES product ON UPDATE CASCADE ON DELETE RESTRICT,
    quantity   NUMERIC(12,3) NOT NULL CHECK (quantity > 0),                 -- Б6
    sale_price NUMERIC(12,2) NOT NULL CHECK (sale_price >= 0),
    PRIMARY KEY (order_id, line_no),
    UNIQUE (order_id, product_id)
);

CREATE TABLE stock_movement (
    movement_id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    supply_id          INTEGER  NOT NULL,
    batch_line_no      SMALLINT NOT NULL,
    warehouse_id       INTEGER  NOT NULL REFERENCES warehouse      ON UPDATE CASCADE ON DELETE RESTRICT,
    quantity           NUMERIC(12,3) NOT NULL CHECK (quantity <> 0),
    op_type_id         SMALLINT NOT NULL REFERENCES operation_type ON UPDATE CASCADE ON DELETE RESTRICT,
    op_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    employee_id        INTEGER  NOT NULL REFERENCES employee       ON UPDATE CASCADE ON DELETE RESTRICT,
    order_id           INTEGER,
    order_line_no      SMALLINT,
    paired_movement_id BIGINT UNIQUE REFERENCES stock_movement     ON UPDATE CASCADE ON DELETE RESTRICT,
    comment            TEXT,
    FOREIGN KEY (supply_id, batch_line_no) REFERENCES batch       ON UPDATE CASCADE ON DELETE RESTRICT,
    FOREIGN KEY (order_id, order_line_no)  REFERENCES order_line  ON UPDATE CASCADE ON DELETE RESTRICT,
    CHECK ((order_id IS NULL) = (order_line_no IS NULL))
);

-- ---------------------------------------------------------------------
-- Физическая денормализация: текущий остаток партии на складе.
-- Ведётся только триггером на stock_movement, вручную не изменяется.
-- ---------------------------------------------------------------------
CREATE TABLE batch_stock (
    supply_id    INTEGER  NOT NULL,
    line_no      SMALLINT NOT NULL,
    warehouse_id INTEGER  NOT NULL REFERENCES warehouse ON DELETE RESTRICT,
    product_id   INTEGER  NOT NULL REFERENCES product   ON DELETE RESTRICT,  -- копия batch.product_id для быстрых агрегатов
    quantity     NUMERIC(12,3) NOT NULL CHECK (quantity >= 0),              -- Б1
    PRIMARY KEY (supply_id, line_no, warehouse_id),
    FOREIGN KEY (supply_id, line_no) REFERENCES batch ON DELETE RESTRICT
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
-- П3: резерв считается только по незакрытым заказам (shipped_at IS NULL: новые, собранные, отменённые).
-- Частичный индекс содержит сотни строк из 600 000 и сообщает планировщику, что их мало.
CREATE INDEX ix_order_open ON customer_order (warehouse_id) INCLUDE (status_id) WHERE shipped_at IS NULL;
CREATE INDEX ix_order_client ON customer_order (client_id);
CREATE INDEX ix_order_line_product ON order_line (product_id);
-- Журнал движений: история партии (FK, Б1), отгрузки по заказу (FK, Б15)
CREATE INDEX ix_movement_batch ON stock_movement (supply_id, batch_line_no);
CREATE INDEX ix_movement_order_line ON stock_movement (order_id, order_line_no) WHERE order_id IS NOT NULL;
-- П4: отчёт по движениям за период — журнал пишется по возрастанию времени, BRIN компактен
CREATE INDEX ix_movement_op_at_brin ON stock_movement USING brin (op_at);
-- Приёмки склада за период; FK supply.supplier_id уже покрыт UNIQUE (supplier_id, supply_no)
CREATE INDEX ix_supply_warehouse_date ON supply (warehouse_id, supply_date);

-- ---------------------------------------------------------------------
-- Хранение: запас места на странице для часто обновляемых таблиц
-- (новая версия строки остаётся на той же странице, меньше разрастание таблицы)
-- ---------------------------------------------------------------------
ALTER TABLE batch_stock    SET (fillfactor = 85);   -- обновляется при каждом движении товара
ALTER TABLE customer_order SET (fillfactor = 90);   -- статус меняется 2–3 раза за жизнь заказа
