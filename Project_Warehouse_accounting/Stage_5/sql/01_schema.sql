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
    requires_order BOOLEAN NOT NULL DEFAULT false,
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

CREATE TABLE supply_item (                                              -- связь M:N «Поставка – Товар»
    supply_id      INTEGER NOT NULL,
    product_id     INTEGER NOT NULL,
    quantity       NUMERIC(12,3) NOT NULL,
    purchase_price NUMERIC(12,2) NOT NULL,
    expires_on     DATE,
    CONSTRAINT pk_supply_item          PRIMARY KEY (supply_id, product_id),
    CONSTRAINT fk_supply_item_supply   FOREIGN KEY (supply_id) REFERENCES supply
                                       ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_supply_item_product  FOREIGN KEY (product_id) REFERENCES product
                                       ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_supply_item_quantity CHECK (quantity > 0),                          -- Б6
    CONSTRAINT chk_supply_item_price    CHECK (purchase_price >= 0)
);
COMMENT ON TABLE supply_item IS 'Состав поставки: связь M:N Поставка – Товар с атрибутами количество, цена, срок';

CREATE TABLE product_location (                                         -- связь M:N «Товар – Зона хранения»
    product_id   INTEGER  NOT NULL,
    warehouse_id INTEGER  NOT NULL,
    zone_no      SMALLINT NOT NULL,
    cell         VARCHAR(20),
    CONSTRAINT pk_product_location         PRIMARY KEY (product_id, warehouse_id, zone_no),
    CONSTRAINT fk_product_location_product FOREIGN KEY (product_id) REFERENCES product
                                           ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_product_location_zone    FOREIGN KEY (warehouse_id, zone_no) REFERENCES storage_zone
                                           ON UPDATE CASCADE ON DELETE CASCADE
);
COMMENT ON TABLE product_location IS 'Размещение товара: в какой зоне и ячейке склада хранится товар';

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

CREATE TABLE order_item (                                               -- связь M:N «Заказ – Товар»
    order_id   INTEGER NOT NULL,
    product_id INTEGER NOT NULL,
    quantity   NUMERIC(12,3) NOT NULL,
    sale_price NUMERIC(12,2) NOT NULL,
    CONSTRAINT pk_order_item            PRIMARY KEY (order_id, product_id),
    CONSTRAINT fk_order_item_order      FOREIGN KEY (order_id) REFERENCES customer_order
                                        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_order_item_product    FOREIGN KEY (product_id) REFERENCES product
                                        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_order_item_quantity  CHECK (quantity > 0),                          -- Б6
    CONSTRAINT chk_order_item_price     CHECK (sale_price >= 0)
);
COMMENT ON TABLE order_item IS 'Состав заказа: связь M:N Заказ – Товар с атрибутами количество, цена';

CREATE TABLE stock_movement (
    movement_id        BIGINT GENERATED ALWAYS AS IDENTITY,
    product_id         INTEGER  NOT NULL,
    warehouse_id       INTEGER  NOT NULL,
    supply_id          INTEGER  NOT NULL,
    quantity           NUMERIC(12,3) NOT NULL,
    op_type_id         SMALLINT NOT NULL,
    op_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    employee_id        INTEGER  NOT NULL,
    order_id           INTEGER,
    paired_movement_id BIGINT,
    comment            TEXT,
    CONSTRAINT pk_stock_movement          PRIMARY KEY (movement_id),
    CONSTRAINT uq_movement_paired         UNIQUE (paired_movement_id),               -- Б16
    CONSTRAINT fk_movement_product        FOREIGN KEY (product_id) REFERENCES product
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_supply_item    FOREIGN KEY (supply_id, product_id) REFERENCES supply_item
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_warehouse      FOREIGN KEY (warehouse_id) REFERENCES warehouse
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_op_type        FOREIGN KEY (op_type_id) REFERENCES operation_type
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_employee       FOREIGN KEY (employee_id) REFERENCES employee
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_order_item     FOREIGN KEY (order_id, product_id) REFERENCES order_item
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_movement_paired         FOREIGN KEY (paired_movement_id) REFERENCES stock_movement
                                          ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_movement_quantity      CHECK (quantity <> 0)
);

-- ---------------------------------------------------------------------
-- Физическая денормализация (этап 4): текущий остаток товара каждой поставки на складе.
-- Ведётся только триггером на stock_movement, вручную не изменяется.
-- ---------------------------------------------------------------------
CREATE TABLE stock (
    supply_id    INTEGER NOT NULL,
    product_id   INTEGER NOT NULL,
    warehouse_id INTEGER NOT NULL,
    quantity     NUMERIC(12,3) NOT NULL,
    CONSTRAINT pk_stock              PRIMARY KEY (supply_id, product_id, warehouse_id),
    CONSTRAINT fk_stock_supply_item  FOREIGN KEY (supply_id, product_id) REFERENCES supply_item ON DELETE RESTRICT,
    CONSTRAINT fk_stock_wh           FOREIGN KEY (warehouse_id) REFERENCES warehouse ON DELETE RESTRICT,
    CONSTRAINT chk_stock_nonneg      CHECK (quantity >= 0)                            -- Б1
);
COMMENT ON TABLE stock IS 'Остаток = SUM(stock_movement.quantity) по (поставка, товар, склад); ведётся триггером';

-- ---------------------------------------------------------------------
-- Индексы (PK и UNIQUE индексируются автоматически)
-- ---------------------------------------------------------------------
-- П1, П3, П5: остатки по товару и складу; INCLUDE позволяет index-only scan
CREATE INDEX ix_stock_product_wh ON stock (product_id, warehouse_id) INCLUDE (quantity)
    WHERE quantity > 0;
-- П1: товары категории
CREATE INDEX ix_product_category ON product (category_id);
-- П1: поиск по части названия товара
CREATE INDEX ix_product_name_trgm ON product USING gin (name public.gin_trgm_ops);
-- Б5 (FIFO), история поступлений товара; FK supply_item.product_id
CREATE INDEX ix_supply_item_product ON supply_item (product_id);
-- П3: резерв считается только по незакрытым заказам (shipped_at IS NULL)
CREATE INDEX ix_order_open ON customer_order (warehouse_id) INCLUDE (status_id) WHERE shipped_at IS NULL;
CREATE INDEX ix_order_client ON customer_order (client_id);
CREATE INDEX ix_order_item_product ON order_item (product_id);
-- Журнал движений: история поступления (FK, Б1), отгрузки по заказу (FK, Б15)
CREATE INDEX ix_movement_supply_item ON stock_movement (supply_id, product_id);
CREATE INDEX ix_movement_order_item ON stock_movement (order_id, product_id) WHERE order_id IS NOT NULL;
-- П4: отчёт по движениям за период — журнал пишется по возрастанию времени
CREATE INDEX ix_movement_op_at_brin ON stock_movement USING brin (op_at);
-- Приёмки склада за период; FK supply.supplier_id уже покрыт UNIQUE (supplier_id, supply_no)
CREATE INDEX ix_supply_warehouse_date ON supply (warehouse_id, supply_date);

-- ---------------------------------------------------------------------
-- Хранение: запас места на странице для часто обновляемых таблиц
-- ---------------------------------------------------------------------
ALTER TABLE stock          SET (fillfactor = 85);   -- обновляется при каждом движении товара
ALTER TABLE customer_order SET (fillfactor = 90);   -- статус меняется 2–3 раза за жизнь заказа
