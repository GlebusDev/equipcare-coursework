CREATE VIEW planning.due_status AS
SELECT c.id AS cycle_id, c.equipment_id, c.version_id, v.title, c.due_on, c.due_hours,
       r.hours AS latest_hours, r.measured_at,
       CASE WHEN c.due_hours IS NOT NULL AND r.id IS NOT NULL
            THEN greatest(r.hours - c.due_hours, 0) END AS excess_hours,
       CASE WHEN r.id IS NOT NULL THEN now() - r.measured_at > interval '7 days' END AS reading_stale,
       CASE WHEN c.due_on < (now() AT TIME ZONE 'Europe/Moscow')::date THEN 'overdue'
            WHEN c.due_on = (now() AT TIME ZONE 'Europe/Moscow')::date THEN 'due'
            WHEN c.due_on IS NOT NULL THEN 'upcoming'
            WHEN r.hours > c.due_hours THEN 'exceeded' WHEN r.hours = c.due_hours THEN 'due'
            WHEN r.id IS NULL OR now() - r.measured_at > interval '7 days' THEN 'unknown'
            ELSE 'upcoming' END AS due_status
FROM planning.cycle c JOIN planning.rule_version v ON v.id = c.version_id
JOIN assets.equipment e ON e.id = c.equipment_id
LEFT JOIN LATERAL (SELECT * FROM assets.current_reading WHERE equipment_id = c.equipment_id
                   AND measured_at <= now() ORDER BY measured_at DESC LIMIT 1) r ON true
WHERE c.completed_at IS NULL AND e.retired_on IS NULL;

CREATE VIEW analytics.work_cost_line AS
SELECT l.order_id, 'labor/' || l.id AS line_key, 'labor'::text AS category, e.full_name::text AS label,
       extract(epoch FROM l.ends_at - l.starts_at) / 3600 AS quantity, l.hourly_rate AS price,
       NULL::bigint AS included_service_id, l.note::text AS note
FROM repairs.labor l JOIN core.employee e ON e.id = l.employee_id
UNION ALL
SELECT m.order_id, 'material/' || m.id, 'material', m.name_snapshot, m.quantity, m.unit_price,
       m.included_service_id, m.note FROM repairs.material m
UNION ALL
SELECT s.order_id, 'service/' || s.id, 'service', s.description, 1, s.amount, NULL, s.basis
FROM repairs.external_service s;

CREATE TABLE analytics.cost_revision (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL REFERENCES repairs.acceptance (order_id),
    revision integer NOT NULL CHECK (revision > 0),
    approved_by bigint NOT NULL REFERENCES core.employee,
    approved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    reason core.nonblank,
    lines jsonb NOT NULL CHECK (jsonb_typeof(lines) = 'array'),
    labor_total numeric(16,2) NOT NULL,
    material_total numeric(16,2) NOT NULL,
    service_total numeric(16,2) NOT NULL,
    total numeric(16,2) GENERATED ALWAYS AS (labor_total + material_total + service_total) STORED,
    UNIQUE (order_id, revision),
    CHECK (revision = 1 OR reason IS NOT NULL)
);
CREATE VIEW analytics.current_cost AS
SELECT DISTINCT ON (order_id) * FROM analytics.cost_revision ORDER BY order_id, revision DESC;

CREATE FUNCTION analytics.confirm_costs(p_order bigint, p_actor bigint, p_expected_revision integer DEFAULT 0,
    p_reason core.nonblank DEFAULT NULL, p_prices jsonb DEFAULT '{}')
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    job planning.work_order;
    prior analytics.cost_revision;
    snapshot jsonb;
    new_id bigint;
BEGIN
    SELECT * INTO STRICT job FROM planning.work_order WHERE id = p_order FOR UPDATE;
    IF job.status NOT IN ('accepted','closed') THEN RAISE EXCEPTION 'Затраты подтверждают после технической приёмки' USING ERRCODE = '23514'; END IF;
    SELECT * INTO prior FROM analytics.current_cost WHERE order_id = p_order;
    IF prior.id IS NOT NULL AND p_expected_revision = 0 AND p_prices = '{}' AND p_reason IS NULL THEN RETURN prior.id; END IF;
    IF coalesce(prior.revision, 0) IS DISTINCT FROM p_expected_revision THEN
        RAISE EXCEPTION 'Редакция расчёта изменилась' USING ERRCODE = '40001';
    END IF;
    IF prior.id IS NOT NULL AND (p_reason IS NULL OR p_prices = '{}') THEN
        RAISE EXCEPTION 'Для исправления нужны причина и новые цены строк' USING ERRCODE = '23514';
    END IF;
    IF jsonb_typeof(p_prices) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Цены задаются объектом JSON' USING ERRCODE = '23514'; END IF;
    IF EXISTS (SELECT FROM jsonb_each(p_prices) p WHERE jsonb_typeof(p.value) <> 'number' OR NOT EXISTS (
        SELECT FROM analytics.work_cost_line l WHERE l.order_id = p_order AND l.line_key = p.key)) THEN
        RAISE EXCEPTION 'Проверьте ключи строк и числовой формат цен' USING ERRCODE = '23514';
    END IF;
    WITH priced AS (
        SELECT l.*, CASE WHEN p_prices ? l.line_key THEN (p_prices ->> l.line_key)::numeric
                         WHEN prior.id IS NOT NULL THEN (old.item ->> 'price')::numeric
                         ELSE l.price END AS fixed_price, coalesce(old.item ->> 'label', l.label) AS fixed_label
        FROM analytics.work_cost_line l
        LEFT JOIN LATERAL (SELECT item FROM jsonb_array_elements(prior.lines) item WHERE item ->> 'key' = l.line_key) old ON true
        WHERE l.order_id = p_order
    )
    SELECT jsonb_agg(jsonb_build_object('key', line_key, 'category', category, 'label', fixed_label, 'quantity', quantity,
        'price', fixed_price, 'included_service_id', included_service_id, 'note', note,
        'amount', CASE WHEN included_service_id IS NULL THEN round(quantity * fixed_price, 2) ELSE 0 END) ORDER BY line_key)
    INTO snapshot FROM priced;
    IF snapshot IS NULL OR EXISTS (SELECT FROM jsonb_to_recordset(snapshot) AS s(price numeric, included_service_id bigint, note text)
        WHERE (price IS NULL AND included_service_id IS NULL) OR price < 0 OR price <> round(price, 2)
           OR (price = 0 AND note IS NULL AND p_reason IS NULL)) THEN
        RAISE EXCEPTION 'Укажите цены до копеек и основание для нулей' USING ERRCODE = '23514';
    END IF;
    INSERT INTO analytics.cost_revision (order_id, revision, approved_by, reason, lines, labor_total, material_total, service_total)
    SELECT p_order, p_expected_revision + 1, p_actor, p_reason, snapshot,
        coalesce(sum(amount) FILTER (WHERE category = 'labor'), 0), coalesce(sum(amount) FILTER (WHERE category = 'material'), 0),
        coalesce(sum(amount) FILTER (WHERE category = 'service'), 0)
    FROM jsonb_to_recordset(snapshot) AS s(category text, amount numeric) RETURNING id INTO new_id;
    IF prior.id IS NULL THEN
        UPDATE planning.work_order SET status = 'closed', revision = revision + 1, changed_by = p_actor,
            change_reason = 'Подтверждены затраты' WHERE id = p_order;
    END IF;
    RETURN new_id;
END $$;
CREATE TRIGGER audit_cost AFTER INSERT ON analytics.cost_revision FOR EACH ROW EXECUTE FUNCTION core.audit_row('approved_by','reason');

CREATE TABLE analytics.asset_terms (
    equipment_id bigint PRIMARY KEY REFERENCES assets.equipment,
    acquisition_cost numeric(16,2) NOT NULL,
    salvage_value numeric(16,2) NOT NULL,
    useful_months integer NOT NULL CHECK (useful_months > 0),
    changed_by bigint NOT NULL REFERENCES core.employee,
    CHECK (acquisition_cost >= salvage_value AND salvage_value >= 0)
);
CREATE FUNCTION analytics.asset_value(p_equipment bigint, p_as_of date)
RETURNS TABLE (months_charged integer, acquisition numeric, depreciation numeric, residual numeric, maintenance numeric, ownership numeric)
LANGUAGE sql STABLE AS $$
    WITH dates AS (
        SELECT t.*, (date_trunc('month', e.commissioned_on::timestamp) + interval '1 month')::date AS first_month,
            least(date_trunc('month', (p_as_of + 1)::timestamp)::date,
                  (date_trunc('month', e.retired_on::timestamp) + interval '1 month')::date) AS end_exclusive
        FROM analytics.asset_terms t JOIN assets.equipment e ON e.id = t.equipment_id
        WHERE t.equipment_id = p_equipment AND e.commissioned_on <= p_as_of
    ), months AS (
        SELECT *, greatest(0, least(useful_months,
            (extract(year FROM end_exclusive)::int - extract(year FROM first_month)::int) * 12
            + extract(month FROM end_exclusive)::int - extract(month FROM first_month)::int)) AS m FROM dates
    ), costs AS (
        SELECT coalesce(sum(c.total), 0) AS amount FROM analytics.current_cost c
        JOIN repairs.acceptance a ON a.order_id = c.order_id WHERE a.equipment_id = p_equipment
            AND (a.accepted_at AT TIME ZONE 'Europe/Moscow')::date <= p_as_of
    )
    SELECT m, acquisition_cost, d.amount, acquisition_cost - d.amount, costs.amount, acquisition_cost + costs.amount
    FROM months CROSS JOIN costs
    CROSS JOIN LATERAL (SELECT round((acquisition_cost - salvage_value) * m / useful_months, 2) AS amount) d
$$;
CREATE TABLE analytics.depreciation_statement (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES analytics.asset_terms,
    month_start date NOT NULL CHECK (extract(day FROM month_start) = 1),
    approved_by bigint NOT NULL REFERENCES core.employee,
    approved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    month_charge numeric(16,2) NOT NULL,
    accumulated numeric(16,2) NOT NULL,
    residual numeric(16,2) NOT NULL,
    UNIQUE (equipment_id, month_start)
);
CREATE FUNCTION analytics.confirm_month(p_equipment bigint, p_month date, p_actor bigint) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    last_day date := (p_month + interval '1 month')::date - 1;
    statement_id bigint;
BEGIN
    PERFORM 1 FROM analytics.asset_terms WHERE equipment_id = p_equipment FOR UPDATE;
    IF extract(day FROM p_month) <> 1 OR last_day > (now() AT TIME ZONE 'Europe/Moscow')::date
       OR NOT EXISTS (SELECT FROM assets.equipment WHERE id = p_equipment AND commissioned_on < p_month
           AND (retired_on IS NULL OR retired_on >= p_month)) THEN
        RAISE EXCEPTION 'Нужен завершённый месяц начисления' USING ERRCODE = '23514';
    END IF;
    SELECT id INTO statement_id FROM analytics.depreciation_statement WHERE equipment_id = p_equipment AND month_start = p_month;
    IF FOUND THEN RETURN statement_id; END IF;
    INSERT INTO analytics.depreciation_statement (equipment_id, month_start, approved_by, month_charge, accumulated, residual)
    SELECT p_equipment, p_month, p_actor, cur.depreciation - prev.depreciation, cur.depreciation, cur.residual
    FROM analytics.asset_value(p_equipment, last_day) cur CROSS JOIN analytics.asset_value(p_equipment, p_month - 1) prev
    RETURNING id INTO STRICT statement_id;
    RETURN statement_id;
END $$;
CREATE FUNCTION analytics.guard_terms() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT FROM analytics.depreciation_statement WHERE equipment_id = OLD.equipment_id) THEN
        RAISE EXCEPTION 'Параметры зафиксированы подтверждённой ведомостью' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER guard_terms BEFORE UPDATE ON analytics.asset_terms FOR EACH ROW EXECUTE FUNCTION analytics.guard_terms();

CREATE FUNCTION analytics.hours_in(periods tstzmultirange) RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
    SELECT coalesce(sum(extract(epoch FROM upper(r) - lower(r))), 0) / 3600 FROM unnest(periods) r
$$;
CREATE FUNCTION analytics.availability(p_equipment bigint, p_from timestamptz, p_until timestamptz, p_as_of timestamptz DEFAULT now())
RETURNS TABLE (fund_hours numeric, planned_hours numeric, unplanned_hours numeric, down_hours numeric, availability_pct numeric)
LANGUAGE plpgsql STABLE STRICT AS $$
DECLARE
    frame tstzrange;
    fund tstzmultirange;
    planned tstzmultirange;
    unplanned tstzmultirange;
BEGIN
    IF p_until <= p_from THEN RAISE EXCEPTION 'Конец периода должен быть позже начала' USING ERRCODE = '22023'; END IF;
    frame := tstzrange(p_from, greatest(p_from, least(p_until, p_as_of)), '[)');
    SELECT coalesce(range_agg(tstzrange(starts_at, ends_at, '[)') * frame), '{}') INTO fund
    FROM assets.operating_window WHERE equipment_id = p_equipment AND tstzrange(starts_at, ends_at, '[)') && frame;
    SELECT coalesce(range_agg(tstzrange(d.starts_at, d.ends_at, '[)') * frame) FILTER (WHERE o.cycle_id IS NOT NULL), '{}'),
           coalesce(range_agg(tstzrange(d.starts_at, d.ends_at, '[)') * frame) FILTER (WHERE o.cycle_id IS NULL), '{}')
    INTO planned, unplanned FROM repairs.downtime d LEFT JOIN planning.work_order o ON o.id = d.order_id
    WHERE d.equipment_id = p_equipment AND tstzrange(d.starts_at, d.ends_at, '[)') && frame;
    fund_hours := analytics.hours_in(fund);
    planned_hours := analytics.hours_in((planned - unplanned) * fund);
    unplanned_hours := analytics.hours_in(unplanned * fund);
    down_hours := planned_hours + unplanned_hours;
    availability_pct := round(100 * (fund_hours - down_hours) / nullif(fund_hours, 0), 2);
    RETURN NEXT;
END $$;

CREATE TABLE analytics.notification (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    recipient_id bigint NOT NULL REFERENCES core.employee,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    event_key core.nonblank NOT NULL,
    message core.nonblank NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    read_at timestamptz,
    UNIQUE (recipient_id, event_key)
);
CREATE VIEW analytics.equipment_history AS
SELECT e.id AS equipment_id, e.commissioned_on::timestamp AT TIME ZONE 'Europe/Moscow' AS event_at,
       'commissioned'::text AS kind, 'assets.equipment'::text AS source_table, e.id AS source_id,
       e.inventory_no::text AS description FROM assets.equipment e WHERE e.commissioned_on IS NOT NULL
UNION ALL SELECT id, retired_on::timestamp AT TIME ZONE 'Europe/Moscow', 'retired', 'assets.equipment', id, retirement_reason FROM assets.equipment WHERE retired_on IS NOT NULL
UNION ALL SELECT a.equipment_id, a.starts_at, 'assigned_location', 'assets.assignment', a.id, l.name FROM assets.assignment a JOIN core.location l ON l.id = a.location_id
UNION ALL SELECT equipment_id, installed_at, 'installed', 'assets.installation', i.id, p.serial_no FROM assets.installation i JOIN assets.part_instance p ON p.id = i.instance_id
UNION ALL SELECT equipment_id, removed_at, 'removed', 'assets.installation', i.id, p.serial_no FROM assets.installation i JOIN assets.part_instance p ON p.id = i.instance_id WHERE removed_at IS NOT NULL
UNION ALL SELECT equipment_id, measured_at, 'reading', 'assets.meter_reading', id, hours || ' ч' FROM assets.meter_reading
UNION ALL SELECT r.equipment_id, v.effective_on::timestamp AT TIME ZONE 'Europe/Moscow', 'rule_version', 'planning.rule_version', v.id, v.title FROM planning.rule_version v JOIN planning.service_rule r ON r.id = v.rule_id
UNION ALL SELECT equipment_id, registered_at, 'fault', 'repairs.fault', id, description FROM repairs.fault
UNION ALL SELECT o.equipment_id, e.occurred_at, 'order_event', 'planning.order_event', e.id, e.status FROM planning.order_event e JOIN planning.work_order o ON o.id = e.order_id
UNION ALL SELECT equipment_id, starts_at, 'stopped', 'repairs.downtime', id, NULL FROM repairs.downtime
UNION ALL SELECT equipment_id, ends_at, 'restored', 'repairs.downtime', id, NULL FROM repairs.downtime WHERE ends_at IS NOT NULL
UNION ALL SELECT equipment_id, accepted_at, 'accepted', 'repairs.acceptance', id, order_title || ' — ' || test_result FROM repairs.acceptance
UNION ALL SELECT a.equipment_id, c.approved_at, 'cost_revision', 'analytics.cost_revision', c.id, c.total || ' ₽' FROM analytics.cost_revision c JOIN repairs.acceptance a ON a.order_id = c.order_id;
