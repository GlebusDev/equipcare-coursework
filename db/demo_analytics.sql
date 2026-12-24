\set ON_ERROR_STOP on
-- Дополнительный набор для календарного графика. Только для учебной БД.
BEGIN;
SELECT pg_advisory_xact_lock(294791003);
SELECT NOT EXISTS (
    SELECT 1 FROM public.demo_dataset WHERE name = 'analytics-v1'
) AS load_analytics
\gset
\if :load_analytics
DO $$
DECLARE
    pump bigint;
    planner bigint;
    technician bigint;
    problem bigint;
    repair_plan bigint;
    service_rule bigint;
    service_plan bigint;
BEGIN
    SELECT id INTO STRICT pump FROM assets.equipment WHERE inventory_no = 'DEMO-P-001';
    SELECT id INTO STRICT planner FROM core.employee WHERE login = 'demo.planner';
    SELECT id INTO STRICT technician FROM core.employee WHERE login = 'demo.tech';

    INSERT INTO repairs.fault (
        equipment_id, description, discovered_at, registered_at, reported_by,
        priority, blocks_operation, status, decision_by, resolved_at
    ) VALUES (
        pump, 'Течь через уплотнение', '2026-04-25 08:55+03', '2026-04-25 09:00+03',
        technician, 'normal', false, 'resolved', technician, '2026-05-01 14:00+03'
    ) RETURNING id INTO problem;

    INSERT INTO planning.schedule_item (equipment_id, kind, title, planned_on, created_by)
        VALUES (pump, 'repair', 'Замена уплотнения', '2026-04-30', planner)
        RETURNING id INTO repair_plan;
    INSERT INTO planning.schedule_rule (equipment_id, title, first_due_on, interval_days, created_by)
        VALUES (pump, 'Проверка вибрации', '2026-04-30', 30, planner)
        RETURNING id INTO service_rule;
    INSERT INTO planning.schedule_item (
        equipment_id, kind, title, rule_id, original_due_on, planned_on, created_by
    ) VALUES (
        pump, 'maintenance', 'Проверка вибрации', service_rule, '2026-04-30', '2026-05-02', planner
    ) RETURNING id INTO service_plan;

    INSERT INTO repairs.completed_work (
        equipment_id, kind, description, performed_on, recorded_by, schedule_item_id, fault_id
    ) VALUES
        (pump, 'repair', 'Заменено торцевое уплотнение', '2026-05-01',
         technician, repair_plan, problem),
        (pump, 'maintenance', 'Очистка фильтра и проверка вибрации', '2026-05-02',
         technician, service_plan, NULL);
END $$;
INSERT INTO public.demo_dataset (name) VALUES ('analytics-v1');
\echo Данные для аналитики загружены.
\else
\echo Набор analytics-v1 уже загружен.
\endif
COMMIT;
