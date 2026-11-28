CREATE TABLE planning.service_rule (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    code core.nonblank NOT NULL,
    UNIQUE (equipment_id, code),
    UNIQUE (id, equipment_id)
);
CREATE TABLE planning.rule_version (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rule_id bigint NOT NULL REFERENCES planning.service_rule,
    effective_on date NOT NULL,
    title core.nonblank NOT NULL,
    interval_days integer CHECK (interval_days > 0),
    interval_hours numeric(14,3) CHECK (interval_hours > 0),
    duration_minutes integer NOT NULL CHECK (duration_minutes > 0),
    requires_stop boolean NOT NULL,
    required_operations text[] NOT NULL,
    created_by bigint NOT NULL REFERENCES core.employee,
    CHECK (num_nonnulls(interval_days, interval_hours) = 1),
    CHECK (cardinality(required_operations) > 0 AND array_position(required_operations, NULL) IS NULL),
    UNIQUE (rule_id, effective_on),
    UNIQUE (id, rule_id)
);
CREATE TABLE planning.cycle (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rule_id bigint NOT NULL,
    version_id bigint NOT NULL,
    equipment_id bigint NOT NULL,
    base_date date,
    base_reading_id bigint,
    due_on date,
    due_hours numeric(14,3),
    completed_at timestamptz,
    previous_cycle_id bigint UNIQUE,
    UNIQUE (id, rule_id),
    UNIQUE (id, equipment_id),
    FOREIGN KEY (previous_cycle_id, rule_id) REFERENCES planning.cycle (id, rule_id),
    FOREIGN KEY (rule_id, equipment_id) REFERENCES planning.service_rule (id, equipment_id),
    FOREIGN KEY (version_id, rule_id) REFERENCES planning.rule_version (id, rule_id),
    FOREIGN KEY (base_reading_id, equipment_id) REFERENCES assets.meter_reading (id, equipment_id),
    CHECK (num_nonnulls(base_date, base_reading_id) = 1),
    CHECK (num_nonnulls(due_on, due_hours) = 1)
);
CREATE UNIQUE INDEX cycle_one_open ON planning.cycle (rule_id) WHERE completed_at IS NULL;
CREATE FUNCTION planning.set_cycle_threshold() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    rule planning.rule_version;
BEGIN
    SELECT * INTO STRICT rule FROM planning.rule_version WHERE id = NEW.version_id;
    IF (rule.interval_days IS NULL) <> (NEW.base_date IS NULL) THEN
        RAISE EXCEPTION 'Основание цикла не соответствует регламенту' USING ERRCODE = '23514';
    END IF;
    NEW.due_on := NEW.base_date + rule.interval_days;
    SELECT hours + rule.interval_hours INTO NEW.due_hours FROM assets.current_reading
     WHERE id = NEW.base_reading_id AND equipment_id = NEW.equipment_id;
    RETURN NEW;
END $$;
CREATE TRIGGER set_cycle_threshold BEFORE INSERT ON planning.cycle
    FOR EACH ROW EXECUTE FUNCTION planning.set_cycle_threshold();

CREATE TABLE repairs.fault (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    description core.nonblank NOT NULL,
    discovered_at timestamptz NOT NULL,
    registered_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    reported_by bigint NOT NULL REFERENCES core.employee,
    priority text NOT NULL CHECK (priority IN ('low','normal','high','critical')),
    blocks_operation boolean NOT NULL,
    status text NOT NULL DEFAULT 'reported' CHECK (status IN ('reported','confirmed','resolved','rejected','duplicate')),
    decision_by bigint REFERENCES core.employee,
    decision_note core.nonblank,
    diagnosis core.nonblank,
    duplicate_of bigint,
    resolved_at timestamptz,
    UNIQUE (id, equipment_id),
    FOREIGN KEY (duplicate_of, equipment_id) REFERENCES repairs.fault (id, equipment_id),
    CHECK (id <> duplicate_of),
    CHECK ((status = 'duplicate') = (duplicate_of IS NOT NULL)),
    CHECK (status = 'reported' OR decision_by IS NOT NULL),
    CHECK (status NOT IN ('rejected','duplicate') OR decision_note IS NOT NULL),
    CHECK ((status = 'resolved') = (resolved_at IS NOT NULL)),
    CHECK (registered_at >= discovered_at AND (resolved_at IS NULL OR resolved_at >= discovered_at))
);
CREATE INDEX fault_asset_idx ON repairs.fault (equipment_id, registered_at);
CREATE TABLE planning.work_order (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    cycle_id bigint,
    fault_id bigint,
    title core.nonblank NOT NULL,
    status text NOT NULL DEFAULT 'created' CHECK (status IN
        ('created','assigned','in_progress','waiting','in_review','accepted','closed','cancelled')),
    assignee_id bigint REFERENCES core.employee,
    planned_start timestamptz,
    planned_end timestamptz,
    requires_stop boolean NOT NULL DEFAULT false,
    revision integer NOT NULL DEFAULT 1,
    changed_by bigint NOT NULL REFERENCES core.employee,
    change_reason core.nonblank,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    FOREIGN KEY (cycle_id, equipment_id) REFERENCES planning.cycle (id, equipment_id),
    FOREIGN KEY (fault_id, equipment_id) REFERENCES repairs.fault (id, equipment_id),
    UNIQUE (id, equipment_id),
    CHECK (num_nonnulls(cycle_id, fault_id) = 1),
    CHECK ((planned_start IS NULL) = (planned_end IS NULL)),
    CHECK (planned_end > planned_start),
    CHECK (status NOT IN ('assigned','in_progress','waiting','in_review') OR assignee_id IS NOT NULL),
    EXCLUDE USING gist (assignee_id WITH =, tstzrange(planned_start, planned_end, '[)') WITH &&)
        WHERE (assignee_id IS NOT NULL AND planned_start IS NOT NULL AND status NOT IN ('accepted','closed','cancelled')),
    EXCLUDE USING gist (equipment_id WITH =, tstzrange(planned_start, planned_end, '[)') WITH &&)
        WHERE (requires_stop AND planned_start IS NOT NULL AND status NOT IN ('accepted','closed','cancelled'))
);
CREATE UNIQUE INDEX order_active_cycle ON planning.work_order (cycle_id)
    WHERE status NOT IN ('accepted','closed','cancelled');
CREATE UNIQUE INDEX order_active_fault ON planning.work_order (fault_id)
    WHERE status NOT IN ('accepted','closed','cancelled');
CREATE INDEX work_order_asset_idx ON planning.work_order (equipment_id, created_at);
CREATE TABLE planning.order_event (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL REFERENCES planning.work_order,
    occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    revision integer NOT NULL,
    status text NOT NULL,
    assignee_id bigint REFERENCES core.employee,
    planned_start timestamptz,
    planned_end timestamptz,
    actor_id bigint NOT NULL REFERENCES core.employee,
    reason core.nonblank,
    UNIQUE (order_id, revision)
);
CREATE FUNCTION planning.validate_new_order() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    asset assets.equipment;
    cycle planning.cycle;
BEGIN
    SELECT * INTO STRICT asset FROM assets.equipment WHERE id = NEW.equipment_id FOR SHARE;
    IF asset.commissioned_on IS NULL OR asset.commissioned_on > (NEW.created_at AT TIME ZONE 'Europe/Moscow')::date
       OR asset.retired_on IS NOT NULL THEN
        RAISE EXCEPTION 'Создавать задания можно только для действующего оборудования' USING ERRCODE = '23514';
    END IF;
    IF NEW.status NOT IN ('created','assigned') THEN
        RAISE EXCEPTION 'Новое задание должно быть создано или назначено' USING ERRCODE = '23514';
    END IF;
    IF NEW.cycle_id IS NOT NULL THEN
        SELECT * INTO STRICT cycle FROM planning.cycle WHERE id = NEW.cycle_id FOR UPDATE;
        IF cycle.completed_at IS NOT NULL THEN
            RAISE EXCEPTION 'Цикл обслуживания уже выполнен' USING ERRCODE = '23514';
        END IF;
        SELECT requires_stop INTO NEW.requires_stop FROM planning.rule_version WHERE id = cycle.version_id;
    ELSIF NOT EXISTS (SELECT FROM repairs.fault WHERE id = NEW.fault_id AND status = 'confirmed' FOR SHARE) THEN
        RAISE EXCEPTION 'Для ремонта требуется подтверждённая неисправность' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_new_order BEFORE INSERT ON planning.work_order
    FOR EACH ROW EXECUTE FUNCTION planning.validate_new_order();
CREATE FUNCTION planning.log_order_event() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    INSERT INTO planning.order_event (order_id, revision, status, assignee_id, planned_start, planned_end, actor_id, reason)
    VALUES (NEW.id, NEW.revision, NEW.status, NEW.assignee_id, NEW.planned_start, NEW.planned_end, NEW.changed_by, NEW.change_reason);
    RETURN NULL;
END $$;
CREATE TRIGGER log_order_event AFTER INSERT OR UPDATE ON planning.work_order
    FOR EACH ROW EXECUTE FUNCTION planning.log_order_event();

CREATE TABLE repairs.operation (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL REFERENCES planning.work_order,
    description core.nonblank NOT NULL,
    result core.nonblank,
    UNIQUE (order_id, description)
);
CREATE TABLE repairs.labor (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL REFERENCES planning.work_order,
    employee_id bigint NOT NULL REFERENCES core.employee,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz NOT NULL,
    hourly_rate numeric(12,2) CHECK (hourly_rate >= 0),
    note core.nonblank,
    CHECK (ends_at > starts_at AND (hourly_rate <> 0 OR note IS NOT NULL)),
    EXCLUDE USING gist (employee_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
);
CREATE INDEX labor_order_idx ON repairs.labor (order_id);
CREATE TABLE repairs.external_service (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL REFERENCES planning.work_order,
    description core.nonblank NOT NULL,
    amount numeric(14,2) CHECK (amount >= 0),
    basis core.nonblank NOT NULL,
    includes_materials boolean NOT NULL DEFAULT false,
    UNIQUE (id, order_id, includes_materials)
);
CREATE INDEX service_order_idx ON repairs.external_service (order_id);
CREATE TABLE repairs.material (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL REFERENCES planning.work_order,
    part_type_id bigint NOT NULL REFERENCES assets.part_type,
    name_snapshot core.nonblank NOT NULL,
    quantity numeric(14,3) NOT NULL CHECK (quantity >= 0),
    unit_price numeric(14,2) CHECK (unit_price >= 0),
    included_service_id bigint,
    service_has_materials boolean GENERATED ALWAYS AS (true) STORED,
    note core.nonblank,
    CHECK ((quantity <> 0 AND unit_price IS DISTINCT FROM 0) OR note IS NOT NULL),
    FOREIGN KEY (included_service_id, order_id, service_has_materials)
        REFERENCES repairs.external_service (id, order_id, includes_materials)
);
CREATE INDEX material_order_idx ON repairs.material (order_id);
CREATE TABLE repairs.downtime (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    fault_id bigint,
    order_id bigint,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz,
    opened_by bigint NOT NULL REFERENCES core.employee,
    restored_by bigint REFERENCES core.employee,
    CHECK (num_nonnulls(fault_id, order_id) = 1),
    CHECK (ends_at IS NULL OR ends_at > starts_at),
    CHECK ((ends_at IS NULL) = (restored_by IS NULL)),
    FOREIGN KEY (fault_id, equipment_id) REFERENCES repairs.fault (id, equipment_id),
    FOREIGN KEY (order_id, equipment_id) REFERENCES planning.work_order (id, equipment_id)
);
CREATE INDEX downtime_asset_idx ON repairs.downtime USING gist
    (equipment_id, tstzrange(starts_at, ends_at, '[)'));
ALTER TABLE assets.installation
    ADD COLUMN installed_via_order_id bigint,
    ADD COLUMN removed_via_order_id bigint,
    ADD FOREIGN KEY (installed_via_order_id, equipment_id) REFERENCES planning.work_order (id, equipment_id),
    ADD FOREIGN KEY (removed_via_order_id, equipment_id) REFERENCES planning.work_order (id, equipment_id),
    ADD CHECK (removed_via_order_id IS NULL OR removed_at IS NOT NULL);

CREATE TABLE repairs.acceptance (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id bigint NOT NULL UNIQUE,
    equipment_id bigint NOT NULL,
    actual_start timestamptz NOT NULL,
    actual_end timestamptz NOT NULL,
    accepted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    accepted_by bigint NOT NULL REFERENCES core.employee,
    outcome text NOT NULL CHECK (outcome IN ('restored','serviced','failed')),
    test_result core.nonblank NOT NULL,
    next_action core.nonblank,
    completion_reading_id bigint,
    equipment_name core.nonblank NOT NULL,
    order_title core.nonblank NOT NULL,
    FOREIGN KEY (order_id, equipment_id) REFERENCES planning.work_order (id, equipment_id),
    FOREIGN KEY (completion_reading_id, equipment_id) REFERENCES assets.meter_reading (id, equipment_id),
    CHECK (actual_start < actual_end AND actual_end <= accepted_at),
    CHECK (outcome <> 'failed' OR next_action IS NOT NULL)
);
CREATE TABLE core.attachment (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    order_id bigint,
    fault_id bigint,
    file_name core.nonblank NOT NULL,
    storage_key core.nonblank NOT NULL UNIQUE,
    sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    media_type core.nonblank NOT NULL,
    size_bytes bigint NOT NULL CHECK (size_bytes >= 0),
    uploaded_by bigint NOT NULL REFERENCES core.employee,
    uploaded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK (num_nonnulls(order_id, fault_id) <= 1),
    FOREIGN KEY (order_id, equipment_id) REFERENCES planning.work_order (id, equipment_id),
    FOREIGN KEY (fault_id, equipment_id) REFERENCES repairs.fault (id, equipment_id)
);
