ALTER TABLE assets.equipment ADD COLUMN changed_by bigint NOT NULL REFERENCES core.employee;
ALTER TABLE repairs.acceptance ADD COLUMN early_reason core.nonblank, ADD COLUMN reading_review_note core.nonblank;
ALTER FUNCTION assets.check_installation() SECURITY DEFINER;
ALTER FUNCTION assets.check_installation() SET search_path = pg_catalog, pg_temp;
ALTER FUNCTION planning.validate_new_order() SECURITY DEFINER;
ALTER FUNCTION planning.validate_new_order() SET search_path = pg_catalog, pg_temp;

CREATE FUNCTION planning.check_assignee() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.assignee_id IS NOT NULL AND NOT EXISTS (SELECT FROM core.employee WHERE id = NEW.assignee_id AND active) THEN
        RAISE EXCEPTION 'Назначьте действующего исполнителя' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER active_assignee BEFORE INSERT OR UPDATE OF assignee_id ON planning.work_order
    FOR EACH ROW EXECUTE FUNCTION planning.check_assignee();

CREATE FUNCTION assets.check_assignment() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM core.employee WHERE id = NEW.responsible_id AND active) THEN
        RAISE EXCEPTION 'Ответственным может быть только действующий сотрудник' USING ERRCODE = '23514';
    END IF;
    IF NEW.reason IS NULL AND EXISTS (SELECT FROM repairs.downtime WHERE equipment_id = NEW.equipment_id
        AND tstzrange(starts_at, ends_at, '[)') @> NEW.starts_at) THEN
        RAISE EXCEPTION 'Для перемещения во время простоя укажите причину' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER check_assignment BEFORE INSERT ON assets.assignment FOR EACH ROW EXECUTE FUNCTION assets.check_assignment();

CREATE VIEW repairs.meter_conflict AS
WITH pairs AS (
    SELECT equipment_id, id AS end_reading_id, measured_at, hours,
           lag(measured_at) OVER w AS previous_at, lag(hours) OVER w AS previous_hours
    FROM assets.current_reading WINDOW w AS (PARTITION BY equipment_id ORDER BY measured_at)
)
SELECT p.equipment_id, p.end_reading_id, p.previous_at, p.measured_at,
       tstzrange(p.previous_at, p.measured_at, '[)') <@ stops.periods AS fully_stopped
FROM pairs p
CROSS JOIN LATERAL (
    SELECT range_agg(tstzrange(d.starts_at, d.ends_at, '[)')) AS periods FROM repairs.downtime d
    WHERE d.equipment_id = p.equipment_id
      AND tstzrange(d.starts_at, d.ends_at, '[)') && tstzrange(p.previous_at, p.measured_at, '[)')
) stops
WHERE p.hours > p.previous_hours AND stops.periods IS NOT NULL;

CREATE FUNCTION repairs.lock_downtime_asset() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM 1 FROM assets.equipment WHERE id = NEW.equipment_id FOR UPDATE;
    IF NEW.fault_id IS NOT NULL AND NOT EXISTS (SELECT FROM repairs.fault
        WHERE id = NEW.fault_id AND blocks_operation AND status IN ('confirmed','resolved')) THEN
        RAISE EXCEPTION 'Остановка по неисправности требует подтверждённой блокирующей причины' USING ERRCODE = '23514';
    END IF;
    IF NEW.order_id IS NOT NULL AND NOT EXISTS (SELECT FROM planning.work_order
        WHERE id = NEW.order_id AND requires_stop) THEN
        RAISE EXCEPTION 'Задание указано без остановки оборудования' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER lock_downtime_asset BEFORE INSERT OR UPDATE ON repairs.downtime
    FOR EACH ROW EXECUTE FUNCTION repairs.lock_downtime_asset();
CREATE FUNCTION repairs.check_stopped_meter() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT FROM repairs.meter_conflict WHERE equipment_id = NEW.equipment_id AND fully_stopped) THEN
        RAISE EXCEPTION 'Счётчик рос в интервале полной недоступности' USING ERRCODE = '23514';
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER check_meter_stop AFTER INSERT ON assets.meter_reading FOR EACH ROW EXECUTE FUNCTION repairs.check_stopped_meter();
CREATE TRIGGER check_stop_meter AFTER INSERT OR UPDATE ON repairs.downtime FOR EACH ROW EXECUTE FUNCTION repairs.check_stopped_meter();

CREATE FUNCTION planning.operations_complete(p_order bigint) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT FROM repairs.operation WHERE order_id = p_order AND result IS NOT NULL)
       AND NOT EXISTS (
           SELECT FROM planning.work_order o JOIN planning.cycle c ON c.id = o.cycle_id
           JOIN planning.rule_version v ON v.id = c.version_id CROSS JOIN unnest(v.required_operations) AS req(label)
           WHERE o.id = p_order AND NOT EXISTS (SELECT FROM repairs.operation op
             WHERE op.order_id = o.id AND op.description = req.label AND op.result IS NOT NULL)
       );
$$;
CREATE FUNCTION planning.change_order(p_order bigint, p_revision integer, p_actor bigint, p_status text,
    p_assignee bigint, p_start timestamptz, p_end timestamptz, p_reason core.nonblank DEFAULT NULL)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    old_order planning.work_order;
BEGIN
    SELECT * INTO STRICT old_order FROM planning.work_order WHERE id = p_order FOR UPDATE;
    IF old_order.revision IS DISTINCT FROM p_revision THEN
        RAISE EXCEPTION 'Задание изменилось. Перечитайте его версию' USING ERRCODE = '40001';
    END IF;
    IF old_order.status IN ('accepted','closed','cancelled') OR p_status NOT IN ('created','assigned','in_progress','waiting','in_review','cancelled')
       OR (old_order.status <> p_status AND NOT CASE old_order.status
            WHEN 'created' THEN p_status IN ('assigned','cancelled')
            WHEN 'assigned' THEN p_status IN ('in_progress','cancelled')
            WHEN 'in_progress' THEN p_status IN ('waiting','in_review')
            WHEN 'waiting' THEN p_status = 'in_progress'
            WHEN 'in_review' THEN p_status = 'in_progress' ELSE false END) THEN
        RAISE EXCEPTION 'Недопустимый переход из % в %', old_order.status, p_status USING ERRCODE = '23514';
    END IF;
    IF p_reason IS NULL AND (p_status = 'cancelled' OR (old_order.status = 'in_review' AND p_status = 'in_progress')
       OR (old_order.planned_start IS NOT NULL AND (old_order.planned_start, old_order.planned_end)
           IS DISTINCT FROM (p_start, p_end))) THEN
        RAISE EXCEPTION 'Для переноса, отмены или возврата укажите причину' USING ERRCODE = '23514';
    END IF;
    IF p_status = 'in_review' AND NOT planning.operations_complete(p_order) THEN
        RAISE EXCEPTION 'Заполните результаты обязательных операций' USING ERRCODE = '23514';
    END IF;
    IF p_status = 'cancelled' AND (EXISTS (SELECT FROM repairs.labor WHERE order_id = p_order)
        OR EXISTS (SELECT FROM repairs.material WHERE order_id = p_order)
        OR EXISTS (SELECT FROM repairs.external_service WHERE order_id = p_order)
        OR EXISTS (SELECT FROM repairs.operation WHERE order_id = p_order AND result IS NOT NULL)
        OR EXISTS (SELECT FROM assets.installation WHERE installed_via_order_id = p_order OR removed_via_order_id = p_order)
        OR EXISTS (SELECT FROM repairs.downtime WHERE order_id = p_order)) THEN
        RAISE EXCEPTION 'У задания уже есть фактические данные' USING ERRCODE = '23514';
    END IF;
    UPDATE planning.work_order SET status = p_status, assignee_id = p_assignee, planned_start = p_start,
        planned_end = p_end, changed_by = p_actor, change_reason = p_reason, revision = revision + 1 WHERE id = p_order;
    RETURN p_revision + 1;
END $$;

CREATE FUNCTION repairs.guard_work_line() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    target bigint;
    state text;
BEGIN
    IF TG_OP = 'DELETE' THEN target := OLD.order_id; ELSE target := NEW.order_id; END IF;
    IF TG_OP = 'UPDATE' AND OLD.order_id <> NEW.order_id THEN
        RAISE EXCEPTION 'Нельзя переместить строку факта в другое задание' USING ERRCODE = '23514';
    END IF;
    SELECT status INTO STRICT state FROM planning.work_order WHERE id = target FOR UPDATE;
    IF state IN ('accepted','closed','cancelled') THEN
        RAISE EXCEPTION 'Строки принятого или отменённого задания зафиксированы' USING ERRCODE = '23514';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER guard_operation BEFORE INSERT OR UPDATE OR DELETE ON repairs.operation FOR EACH ROW EXECUTE FUNCTION repairs.guard_work_line();
CREATE TRIGGER guard_labor BEFORE INSERT OR UPDATE OR DELETE ON repairs.labor FOR EACH ROW EXECUTE FUNCTION repairs.guard_work_line();
CREATE TRIGGER guard_material BEFORE INSERT OR UPDATE OR DELETE ON repairs.material FOR EACH ROW EXECUTE FUNCTION repairs.guard_work_line();
CREATE TRIGGER guard_service BEFORE INSERT OR UPDATE OR DELETE ON repairs.external_service FOR EACH ROW EXECUTE FUNCTION repairs.guard_work_line();

CREATE FUNCTION repairs.validate_acceptance() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    job planning.work_order;
    cycle planning.cycle;
    reading assets.meter_reading;
BEGIN
    SELECT * INTO STRICT job FROM planning.work_order WHERE id = NEW.order_id FOR UPDATE;
    IF job.status <> 'in_review' OR job.equipment_id <> NEW.equipment_id OR NOT planning.operations_complete(job.id) THEN
        RAISE EXCEPTION 'Для приёмки нужно задание на проверке с выполненными операциями по этому объекту' USING ERRCODE = '23514';
    END IF;
    IF (job.cycle_id IS NULL AND NEW.outcome = 'serviced') OR (job.fault_id IS NULL AND NEW.outcome = 'restored') THEN
        RAISE EXCEPTION 'Результат не соответствует основанию задания' USING ERRCODE = '23514';
    END IF;
    IF NOT EXISTS (SELECT FROM repairs.labor WHERE order_id = job.id)
       OR EXISTS (SELECT FROM repairs.labor WHERE order_id = job.id AND (starts_at < NEW.actual_start OR ends_at > NEW.actual_end)) THEN
        RAISE EXCEPTION 'Проверьте трудозатраты и фактические границы работ' USING ERRCODE = '23514';
    END IF;
    IF NEW.reading_review_note IS NULL AND EXISTS (SELECT FROM repairs.meter_conflict WHERE equipment_id = job.equipment_id
        AND tstzrange(previous_at, measured_at, '[)') && tstzrange(NEW.actual_start, NEW.actual_end, '[)')) THEN
        RAISE EXCEPTION 'Проверьте прирост наработки при частичном пересечении с простоем' USING ERRCODE = '23514';
    END IF;
    SELECT name INTO NEW.equipment_name FROM assets.equipment WHERE id = job.equipment_id;
    NEW.order_title := job.title;
    IF job.cycle_id IS NOT NULL AND NEW.outcome = 'serviced' THEN
        SELECT * INTO STRICT cycle FROM planning.cycle WHERE id = job.cycle_id FOR UPDATE;
        IF cycle.completed_at IS NOT NULL THEN RAISE EXCEPTION 'Цикл уже принят' USING ERRCODE = '23514'; END IF;
        IF cycle.due_hours IS NOT NULL THEN
            SELECT * INTO reading FROM assets.current_reading WHERE id = NEW.completion_reading_id
                AND equipment_id = job.equipment_id AND measured_at = NEW.actual_end;
            IF NOT FOUND THEN RAISE EXCEPTION 'Нужно показание на момент завершения ТО' USING ERRCODE = '23514'; END IF;
        END IF;
        IF NEW.early_reason IS NULL AND ((NEW.actual_end AT TIME ZONE 'Europe/Moscow')::date < cycle.due_on
           OR reading.hours < cycle.due_hours) THEN
            RAISE EXCEPTION 'Укажите причину досрочного ТО' USING ERRCODE = '23514';
        END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_acceptance BEFORE INSERT ON repairs.acceptance FOR EACH ROW EXECUTE FUNCTION repairs.validate_acceptance();

CREATE FUNCTION repairs.apply_acceptance() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    job planning.work_order;
    cycle planning.cycle;
BEGIN
    UPDATE planning.work_order SET status = 'accepted', revision = revision + 1, changed_by = NEW.accepted_by,
        change_reason = NEW.test_result WHERE id = NEW.order_id RETURNING * INTO job;
    IF NEW.outcome = 'serviced' THEN
        UPDATE planning.cycle SET completed_at = NEW.actual_end WHERE id = job.cycle_id RETURNING * INTO cycle;
        INSERT INTO planning.cycle (rule_id, equipment_id, version_id, base_date, base_reading_id, previous_cycle_id)
        VALUES (cycle.rule_id, job.equipment_id, cycle.version_id,
            CASE WHEN cycle.due_on IS NOT NULL THEN (NEW.actual_end AT TIME ZONE 'Europe/Moscow')::date END,
            CASE WHEN cycle.due_hours IS NOT NULL THEN NEW.completion_reading_id END, cycle.id);
    ELSIF NEW.outcome = 'restored' THEN
        UPDATE repairs.fault SET status = 'resolved', resolved_at = NEW.actual_end, decision_by = NEW.accepted_by
        WHERE id = job.fault_id;
    END IF;
    IF NEW.outcome <> 'failed' THEN
        UPDATE repairs.downtime SET ends_at = NEW.actual_end, restored_by = NEW.accepted_by
        WHERE equipment_id = job.equipment_id AND ends_at IS NULL AND starts_at < NEW.actual_end
          AND (order_id = job.id OR fault_id = job.fault_id);
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER apply_acceptance AFTER INSERT ON repairs.acceptance FOR EACH ROW EXECUTE FUNCTION repairs.apply_acceptance();

CREATE FUNCTION core.audit_row() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    data jsonb := to_jsonb(NEW);
    actor bigint := (data ->> TG_ARGV[0])::bigint;
BEGIN
    IF actor IS NULL AND TG_NARGS > 2 THEN actor := (data ->> TG_ARGV[2])::bigint; END IF;
    INSERT INTO core.audit_event (actor_id, entity, entity_id, action, reason, details)
    VALUES (actor, TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME, NEW.id, TG_OP, data ->> TG_ARGV[1],
        jsonb_build_object('after', data, 'before', CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) END));
    RETURN NULL;
END $$;
CREATE TRIGGER audit_equipment AFTER INSERT OR UPDATE ON assets.equipment FOR EACH ROW EXECUTE FUNCTION core.audit_row('changed_by','retirement_reason');
CREATE TRIGGER audit_assignment AFTER INSERT OR UPDATE ON assets.assignment FOR EACH ROW EXECUTE FUNCTION core.audit_row('changed_by','reason');
CREATE TRIGGER audit_installation AFTER INSERT OR UPDATE ON assets.installation FOR EACH ROW EXECUTE FUNCTION core.audit_row('removed_by','','installed_by');
CREATE TRIGGER audit_reading AFTER INSERT ON assets.meter_reading FOR EACH ROW EXECUTE FUNCTION core.audit_row('entered_by','correction_reason');
CREATE TRIGGER audit_version AFTER INSERT ON planning.rule_version FOR EACH ROW EXECUTE FUNCTION core.audit_row('created_by','');
CREATE TRIGGER audit_fault AFTER INSERT OR UPDATE ON repairs.fault FOR EACH ROW EXECUTE FUNCTION core.audit_row('decision_by','decision_note','reported_by');
CREATE TRIGGER audit_stop AFTER INSERT OR UPDATE ON repairs.downtime FOR EACH ROW EXECUTE FUNCTION core.audit_row('restored_by','','opened_by');
CREATE TRIGGER audit_acceptance AFTER INSERT ON repairs.acceptance FOR EACH ROW EXECUTE FUNCTION core.audit_row('accepted_by','test_result');
