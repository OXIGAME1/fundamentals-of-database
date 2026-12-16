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

-- Физический остаток товара на складе (по таблице stock)
CREATE FUNCTION on_hand_qty(p_product INTEGER, p_warehouse INTEGER) RETURNS NUMERIC
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(SUM(quantity), 0) FROM stock
    WHERE product_id = p_product AND warehouse_id = p_warehouse AND quantity > 0
$$;

-- Резерв: позиции заказов, статус которых «резервирует»; p_except_order — не учитывать этот заказ
CREATE FUNCTION reserved_qty(p_product INTEGER, p_warehouse INTEGER, p_except_order INTEGER DEFAULT NULL)
RETURNS NUMERIC LANGUAGE sql STABLE AS $$
    SELECT COALESCE(SUM(l.quantity), 0)
    FROM customer_order o
    JOIN order_status s ON s.status_id = o.status_id AND s.reserves_stock
    JOIN order_item l ON l.order_id = o.order_id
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
        JOIN order_item l ON l.order_id = o.order_id
        WHERE o.warehouse_id = p_warehouse AND o.shipped_at IS NULL
        GROUP BY l.product_id
    )
    SELECT p.product_id, p.sku, p.name, st.on_hand, COALESCE(res.reserved, 0),
           st.on_hand - COALESCE(res.reserved, 0)
    FROM product p
    CROSS JOIN LATERAL (SELECT SUM(st.quantity) AS on_hand FROM stock st
                        WHERE st.product_id = p.product_id AND st.warehouse_id = p_warehouse
                          AND st.quantity > 0) st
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
-- Состав заказа: менять можно только у «нового» заказа (Б4); Б2 — резерв ≤ доступного
-- ---------------------------------------------------------------------
CREATE FUNCTION trg_order_item_check() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_order customer_order%ROWTYPE;
    v_avail NUMERIC;
BEGIN
    SELECT * INTO v_order FROM customer_order
    WHERE order_id = CASE WHEN TG_OP = 'DELETE' THEN OLD.order_id ELSE NEW.order_id END;

    IF v_order.status_id <> status_id('новый') THEN
        -- каскадное удаление позиций вместе с «новым» заказом сюда не попадает
        RAISE EXCEPTION 'Б4: состав заказа % можно менять только в статусе «новый»', v_order.order_no;
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;

    -- Б2: сериализуем резервирование одного товара на одном складе
    PERFORM pg_advisory_xact_lock(v_order.warehouse_id, NEW.product_id);
    v_avail := on_hand_qty(NEW.product_id, v_order.warehouse_id)
             - reserved_qty(NEW.product_id, v_order.warehouse_id, NEW.order_id);
    IF NEW.quantity > v_avail THEN
        RAISE EXCEPTION 'Б2: резерв % превышает доступный остаток % (товар %, склад %)',
            NEW.quantity, v_avail, NEW.product_id, v_order.warehouse_id;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER order_item_check BEFORE INSERT OR UPDATE OR DELETE ON order_item
    FOR EACH ROW EXECUTE FUNCTION trg_order_item_check();

-- ---------------------------------------------------------------------
-- Б4. Проведённая поставка и её состав неизменяемы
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

CREATE FUNCTION trg_supply_item_check() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_posted BOOLEAN;
BEGIN
    SELECT is_posted INTO v_posted FROM supply
    WHERE supply_id = CASE WHEN TG_OP = 'DELETE' THEN OLD.supply_id ELSE NEW.supply_id END;
    -- v_posted IS NULL: поставка уже удаляется (каскад ON DELETE CASCADE удаляет её состав)
    IF v_posted IS TRUE THEN
        RAISE EXCEPTION 'Б4: состав проведённой поставки изменять нельзя';
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
CREATE TRIGGER supply_item_check BEFORE INSERT OR UPDATE OR DELETE ON supply_item
    FOR EACH ROW EXECUTE FUNCTION trg_supply_item_check();

-- ---------------------------------------------------------------------
-- Журнал движений: проверки до вставки (Б12, Б14, Б15, Б16)
-- ---------------------------------------------------------------------
CREATE FUNCTION trg_movement_before() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    t operation_type%ROWTYPE;
    v_expires DATE;
    v_order_wh INTEGER;
BEGIN
    SELECT * INTO t FROM operation_type WHERE op_type_id = NEW.op_type_id;
    SELECT expires_on INTO v_expires FROM supply_item
    WHERE supply_id = NEW.supply_id AND product_id = NEW.product_id;

    -- Б14: знак количества
    IF t.sign <> 0 AND sign(NEW.quantity) <> t.sign THEN
        RAISE EXCEPTION 'Б14: для операции «%» количество должно быть %', t.name,
            CASE t.sign WHEN 1 THEN 'положительным' ELSE 'отрицательным' END;
    END IF;

    -- Б15: ссылка на позицию заказа обязательна ровно для операций «по заказу»
    IF t.requires_order <> (NEW.order_id IS NOT NULL) THEN
        RAISE EXCEPTION 'Б15: операция «%» % ссылки на заказ', t.name,
            CASE WHEN t.requires_order THEN 'требует' ELSE 'не допускает' END;
    END IF;
    IF NEW.order_id IS NOT NULL THEN
        -- товар совпадает с позицией заказа благодаря составному FK (order_id, product_id)
        SELECT warehouse_id INTO v_order_wh FROM customer_order WHERE order_id = NEW.order_id;
        IF v_order_wh <> NEW.warehouse_id THEN
            RAISE EXCEPTION 'Б15: склад движения не совпадает со складом заказа';
        END IF;
        -- Б12: просроченный товар не отгружается
        IF v_expires < current_date THEN
            RAISE EXCEPTION 'Б12: товар % из поставки % просрочен (годен до %)', NEW.product_id, NEW.supply_id, v_expires;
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

-- Б1: пересчёт остатка; CHECK (quantity >= 0) в stock не даёт уйти в минус.
-- SECURITY DEFINER — пользователи не получают прав на stock напрямую.
CREATE FUNCTION trg_movement_after() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = warehouse AS $$
BEGIN
    -- сначала UPDATE: у INSERT ... ON CONFLICT CHECK проверяется по вставляемой (отрицательной) строке
    UPDATE stock SET quantity = quantity + NEW.quantity
    WHERE supply_id = NEW.supply_id AND product_id = NEW.product_id AND warehouse_id = NEW.warehouse_id;
    IF NOT FOUND THEN
        INSERT INTO stock (supply_id, product_id, warehouse_id, quantity)
        VALUES (NEW.supply_id, NEW.product_id, NEW.warehouse_id, NEW.quantity);
    END IF;
    RETURN NULL;
EXCEPTION WHEN check_violation THEN
    RAISE EXCEPTION 'Б1: остаток товара % из поставки % на складе % стал бы отрицательным',
        NEW.product_id, NEW.supply_id, NEW.warehouse_id;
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
          AND p.supply_id = NEW.supply_id AND p.product_id = NEW.product_id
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
-- Приёмка: проведение поставки — приход по каждой позиции состава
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
    INSERT INTO stock_movement (product_id, warehouse_id, supply_id, quantity, op_type_id, op_at, employee_id, comment)
    SELECT i.product_id, s.warehouse_id, i.supply_id, i.quantity, op_type_id('приход'), s.supply_date, p_employee_id,
           'Приёмка по поставке ' || s.supply_no
    FROM supply_item i WHERE i.supply_id = p_supply_id ORDER BY i.product_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'В поставке % нет товаров', s.supply_no;
    END IF;
    UPDATE supply SET is_posted = true WHERE supply_id = p_supply_id;
END $$;

-- Отгрузка заказа: списание по FIFO — сначала товар самых ранних поставок (Б5), без просрочки (Б12)
CREATE FUNCTION ship_order(p_order_id INTEGER, p_employee_id INTEGER, p_at TIMESTAMPTZ DEFAULT now()) RETURNS VOID
LANGUAGE plpgsql AS $$
DECLARE
    o customer_order%ROWTYPE;
    l order_item%ROWTYPE;
    r RECORD;
    v_left NUMERIC; v_take NUMERIC;
BEGIN
    SELECT * INTO o FROM customer_order WHERE order_id = p_order_id FOR UPDATE;
    IF o.status_id <> status_id('собран') THEN
        RAISE EXCEPTION 'Б3: отгрузить можно только заказ в статусе «собран»';
    END IF;
    FOR l IN SELECT * FROM order_item WHERE order_id = p_order_id ORDER BY product_id LOOP
        v_left := l.quantity;
        FOR r IN
            SELECT st.supply_id, st.quantity
            FROM stock st
            JOIN supply_item i ON i.supply_id = st.supply_id AND i.product_id = st.product_id
            JOIN supply s ON s.supply_id = st.supply_id
            WHERE st.product_id = l.product_id AND st.warehouse_id = o.warehouse_id
              AND st.quantity > 0 AND (i.expires_on IS NULL OR i.expires_on >= current_date)
            ORDER BY s.supply_date, st.supply_id                              -- FIFO
            FOR UPDATE OF st
        LOOP
            EXIT WHEN v_left = 0;
            v_take := LEAST(v_left, r.quantity);
            INSERT INTO stock_movement (product_id, warehouse_id, supply_id, quantity, op_type_id,
                                        op_at, employee_id, order_id)
            VALUES (l.product_id, o.warehouse_id, r.supply_id, -v_take, op_type_id('отгрузка'),
                    p_at, p_employee_id, l.order_id);
            v_left := v_left - v_take;
        END LOOP;
        IF v_left > 0 THEN
            RAISE EXCEPTION 'Б1: не хватает % ед. товара % на складе %', v_left, l.product_id, o.warehouse_id;
        END IF;
    END LOOP;
    UPDATE customer_order SET status_id = status_id('отгружен'), shipped_at = p_at WHERE order_id = p_order_id;
END $$;

-- Перемещение товара между складами: по FIFO, на каждую поставку — пара движений (Б16).
-- Возвращает число перемещённых пар.
CREATE FUNCTION transfer_product(p_product_id INTEGER, p_from INTEGER, p_to INTEGER, p_qty NUMERIC,
                                 p_employee_id INTEGER, p_at TIMESTAMPTZ DEFAULT now()) RETURNS INTEGER
LANGUAGE plpgsql AS $$
DECLARE
    r RECORD;
    v_left NUMERIC := p_qty; v_take NUMERIC;
    v_out BIGINT; v_pairs INTEGER := 0;
BEGIN
    IF p_from = p_to OR p_qty <= 0 THEN
        RAISE EXCEPTION 'Перемещение: склады должны различаться, количество > 0';
    END IF;
    FOR r IN
        SELECT st.supply_id, st.quantity
        FROM stock st JOIN supply s ON s.supply_id = st.supply_id
        WHERE st.product_id = p_product_id AND st.warehouse_id = p_from AND st.quantity > 0
        ORDER BY s.supply_date, st.supply_id
        FOR UPDATE OF st
    LOOP
        EXIT WHEN v_left = 0;
        v_take := LEAST(v_left, r.quantity);
        INSERT INTO stock_movement (product_id, warehouse_id, supply_id, quantity, op_type_id, op_at, employee_id)
        VALUES (p_product_id, p_from, r.supply_id, -v_take, op_type_id('перемещение'), p_at, p_employee_id)
        RETURNING movement_id INTO v_out;
        INSERT INTO stock_movement (product_id, warehouse_id, supply_id, quantity, op_type_id, op_at, employee_id,
                                    paired_movement_id)
        VALUES (p_product_id, p_to, r.supply_id, v_take, op_type_id('перемещение'), p_at, p_employee_id, v_out);
        v_left := v_left - v_take;
        v_pairs := v_pairs + 1;
    END LOOP;
    IF v_left > 0 THEN
        RAISE EXCEPTION 'Б1: на складе % не хватает % ед. товара %', p_from, v_left, p_product_id;
    END IF;
    RETURN v_pairs;
END $$;

-- Все функции схемы работают с фиксированным search_path (защита от подмены объектов)
DO $$
DECLARE f regprocedure;
BEGIN
    FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'warehouse'::regnamespace LOOP
        EXECUTE format('ALTER FUNCTION %s SET search_path = warehouse', f);
    END LOOP;
END $$;
