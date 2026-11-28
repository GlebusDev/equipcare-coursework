CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE SCHEMA core;
CREATE SCHEMA assets;
CREATE SCHEMA planning;
CREATE SCHEMA repairs;
CREATE SCHEMA analytics;

CREATE DOMAIN core.nonblank AS text CHECK (btrim(VALUE) <> '');

CREATE TABLE core.employee (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name core.nonblank NOT NULL,
    login core.nonblank UNIQUE,
    password_hash core.nonblank,
    active boolean NOT NULL DEFAULT true,
    hourly_rate numeric(12,2) CHECK (hourly_rate >= 0),
    CHECK (password_hash IS NULL OR login IS NOT NULL)
);
CREATE TABLE core.role (
    code text PRIMARY KEY,
    name core.nonblank NOT NULL
);
INSERT INTO core.role VALUES
    ('admin', 'Администратор'), ('asset_specialist', 'Специалист по оборудованию'),
    ('planner', 'Планировщик'), ('requester', 'Заявитель'),
    ('technician', 'Исполнитель'), ('controller', 'Контролёр');
CREATE TABLE core.employee_role (
    employee_id bigint REFERENCES core.employee,
    role_code text REFERENCES core.role,
    PRIMARY KEY (employee_id, role_code)
);
CREATE TABLE core.location (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code core.nonblank NOT NULL UNIQUE,
    name core.nonblank NOT NULL
);
CREATE TABLE core.location_access (
    employee_id bigint REFERENCES core.employee,
    location_id bigint REFERENCES core.location,
    PRIMARY KEY (employee_id, location_id)
);
CREATE TABLE core.audit_event (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    actor_id bigint NOT NULL REFERENCES core.employee,
    entity core.nonblank NOT NULL,
    entity_id bigint NOT NULL,
    action core.nonblank NOT NULL,
    reason core.nonblank,
    details jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(details) = 'object')
);
CREATE INDEX audit_entity_idx ON core.audit_event (entity, entity_id, occurred_at);

CREATE TABLE assets.equipment_type (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code core.nonblank NOT NULL UNIQUE,
    name core.nonblank NOT NULL
);
CREATE TABLE assets.equipment (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    inventory_no core.nonblank NOT NULL UNIQUE,
    name core.nonblank NOT NULL,
    type_id bigint NOT NULL REFERENCES assets.equipment_type,
    manufacturer_serial core.nonblank,
    specifications jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(specifications) = 'object'),
    commissioned_on date,
    retired_on date,
    retirement_reason core.nonblank,
    CHECK (retired_on IS NULL OR (commissioned_on IS NOT NULL AND retired_on >= commissioned_on)),
    CHECK ((retired_on IS NULL) = (retirement_reason IS NULL))
);
CREATE TABLE core.equipment_access (
    employee_id bigint REFERENCES core.employee,
    equipment_id bigint REFERENCES assets.equipment,
    PRIMARY KEY (employee_id, equipment_id)
);
CREATE TABLE assets.assignment (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    location_id bigint NOT NULL REFERENCES core.location,
    responsible_id bigint NOT NULL REFERENCES core.employee,
    changed_by bigint NOT NULL REFERENCES core.employee,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz,
    reason core.nonblank,
    CHECK (ends_at IS NULL OR ends_at > starts_at),
    EXCLUDE USING gist (equipment_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
);
CREATE TABLE assets.operating_window (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz NOT NULL,
    CHECK (ends_at > starts_at),
    EXCLUDE USING gist (equipment_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
);
CREATE TABLE assets.part_type (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code core.nonblank NOT NULL UNIQUE,
    name core.nonblank NOT NULL,
    tracking text NOT NULL CHECK (tracking IN ('serial','consumable')),
    unit core.nonblank NOT NULL DEFAULT 'шт.',
    reference_price numeric(14,2) CHECK (reference_price >= 0)
);
CREATE TABLE assets.compatibility (
    equipment_type_id bigint REFERENCES assets.equipment_type,
    part_type_id bigint REFERENCES assets.part_type,
    PRIMARY KEY (equipment_type_id, part_type_id)
);
CREATE TABLE assets.part_instance (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    part_type_id bigint NOT NULL REFERENCES assets.part_type,
    serial_no core.nonblank NOT NULL,
    UNIQUE (part_type_id, serial_no)
);
CREATE TABLE assets.part_assessment (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    instance_id bigint NOT NULL REFERENCES assets.part_instance,
    assessed_at timestamptz NOT NULL,
    assessed_by bigint NOT NULL REFERENCES core.employee,
    condition text NOT NULL CHECK (condition IN ('fit','damaged','inspection')),
    UNIQUE (instance_id, assessed_at)
);
CREATE TABLE assets.installation (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    instance_id bigint NOT NULL REFERENCES assets.part_instance,
    clearance_id bigint NOT NULL UNIQUE REFERENCES assets.part_assessment,
    installed_at timestamptz NOT NULL,
    installed_by bigint NOT NULL REFERENCES core.employee,
    removed_at timestamptz,
    removed_by bigint REFERENCES core.employee,
    removal_condition text CHECK (removal_condition IN ('fit','damaged','inspection')),
    CHECK (removed_at IS NULL OR removed_at > installed_at),
    CHECK ((removed_at IS NULL) = (removed_by IS NULL)),
    CHECK ((removed_at IS NULL) = (removal_condition IS NULL)),
    EXCLUDE USING gist (instance_id WITH =, tstzrange(installed_at, removed_at, '[)') WITH &&)
);
CREATE INDEX installation_asset_idx ON assets.installation (equipment_id, installed_at);

CREATE FUNCTION assets.check_installation() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    latest assets.part_assessment;
BEGIN
    PERFORM 1 FROM assets.part_instance WHERE id = NEW.instance_id FOR UPDATE;
    IF NOT EXISTS (
        SELECT FROM assets.equipment e
        JOIN assets.compatibility c ON c.equipment_type_id = e.type_id
        JOIN assets.part_instance i ON i.part_type_id = c.part_type_id
        JOIN assets.part_type p ON p.id = i.part_type_id
        WHERE e.id = NEW.equipment_id AND i.id = NEW.instance_id AND p.tracking = 'serial'
    ) THEN
        RAISE EXCEPTION 'Несовместимый тип оборудования или комплектующего' USING ERRCODE = '23514';
    END IF;
    SELECT * INTO latest FROM assets.part_assessment
     WHERE instance_id = NEW.instance_id AND assessed_at <= NEW.installed_at
     ORDER BY assessed_at DESC LIMIT 1;
    IF latest.id IS DISTINCT FROM NEW.clearance_id OR latest.condition <> 'fit' OR EXISTS (
        SELECT FROM assets.installation
         WHERE instance_id = NEW.instance_id AND removed_at <= NEW.installed_at AND removed_at > latest.assessed_at
    ) THEN
        RAISE EXCEPTION 'Для установки нужно подтверждение пригодности после последнего снятия' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_installation BEFORE INSERT OR UPDATE OF equipment_id, instance_id, installed_at, clearance_id
    ON assets.installation FOR EACH ROW EXECUTE FUNCTION assets.check_installation();

CREATE TABLE assets.meter_reading (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    equipment_id bigint NOT NULL REFERENCES assets.equipment,
    measured_at timestamptz NOT NULL,
    hours numeric(14,3) NOT NULL CHECK (hours >= 0),
    entered_by bigint NOT NULL REFERENCES core.employee,
    entered_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    supersedes_id bigint UNIQUE REFERENCES assets.meter_reading,
    correction_reason core.nonblank,
    CHECK ((supersedes_id IS NULL) = (correction_reason IS NULL)),
    UNIQUE (id, equipment_id)
);
CREATE UNIQUE INDEX reading_first_idx ON assets.meter_reading (equipment_id, measured_at) WHERE supersedes_id IS NULL;
CREATE INDEX reading_time_idx ON assets.meter_reading (equipment_id, measured_at DESC);
CREATE VIEW assets.current_reading AS
SELECT r.* FROM assets.meter_reading r
WHERE NOT EXISTS (SELECT FROM assets.meter_reading n WHERE n.supersedes_id = r.id);

CREATE FUNCTION assets.check_meter_reading() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    asset assets.equipment;
    local_day date := (NEW.measured_at AT TIME ZONE 'Europe/Moscow')::date;
    older assets.meter_reading;
    newer assets.meter_reading;
BEGIN
    SELECT * INTO STRICT asset FROM assets.equipment WHERE id = NEW.equipment_id FOR UPDATE;
    IF asset.commissioned_on IS NULL OR local_day < asset.commissioned_on
       OR (asset.retired_on IS NOT NULL AND (local_day > asset.retired_on OR NEW.supersedes_id IS NULL)) THEN
        RAISE EXCEPTION 'Дата показания вне эксплуатации или объект списан' USING ERRCODE = '23514';
    END IF;
    IF NEW.supersedes_id IS NOT NULL AND NOT EXISTS (
        SELECT FROM assets.current_reading WHERE id = NEW.supersedes_id
         AND equipment_id = NEW.equipment_id AND measured_at = NEW.measured_at
    ) THEN
        RAISE EXCEPTION 'Исправление должно ссылаться на последнюю редакцию того же измерения' USING ERRCODE = '23514';
    END IF;
    SELECT * INTO older FROM assets.current_reading WHERE equipment_id = NEW.equipment_id
       AND measured_at < NEW.measured_at ORDER BY measured_at DESC LIMIT 1;
    SELECT * INTO newer FROM assets.current_reading WHERE equipment_id = NEW.equipment_id
       AND measured_at > NEW.measured_at ORDER BY measured_at LIMIT 1;
    IF NEW.hours < older.hours OR NEW.hours > newer.hours
       OR (NEW.hours - older.hours) * 3600 > extract(epoch FROM NEW.measured_at - older.measured_at)
       OR (newer.hours - NEW.hours) * 3600 > extract(epoch FROM newer.measured_at - NEW.measured_at) THEN
        RAISE EXCEPTION 'Показание противоречит соседним замерам или превышает прошедшие часы' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_reading BEFORE INSERT ON assets.meter_reading
    FOR EACH ROW EXECUTE FUNCTION assets.check_meter_reading();
