\set ON_ERROR_STOP on
BEGIN;
SET LOCAL ROLE equipcare_app;
SET LOCAL plpgsql.check_asserts = on;
DO $$
DECLARE
    pump bigint; compressor bigint; controller bigint; tech bigint; job bigint; planned_job bigint;
    cycle_key bigint; new_job bigint; conflict_fault bigint; new_reading bigint; original_revision bigint;
    source_key text; part bigint; serial_key bigint; clearance bigint; service_key bigint;
    stats record; values_on_date record; v_cost numeric;
BEGIN
    SELECT id INTO STRICT pump FROM assets.equipment WHERE inventory_no='DEMO-P-001';
    SELECT id INTO STRICT compressor FROM assets.equipment WHERE inventory_no='DEMO-C-001';
    SELECT id INTO STRICT controller FROM core.employee WHERE login='demo.control';
    SELECT id INTO STRICT tech FROM core.employee WHERE login='demo.tech';
    SELECT o.id INTO STRICT job FROM planning.work_order o JOIN repairs.fault f ON f.id=o.fault_id
        WHERE o.equipment_id=pump AND f.description='Утечка через торцевое уплотнение';
    SELECT o.id INTO STRICT planned_job FROM planning.work_order o JOIN planning.cycle c ON c.id=o.cycle_id
        WHERE c.equipment_id=pump AND c.due_on='2025-02-20';
    ASSERT (SELECT status='closed' FROM planning.work_order WHERE id=job), 'Ремонт должен быть закрыт';
    ASSERT (SELECT status='accepted' FROM planning.work_order WHERE id=planned_job), 'ТО ожидает подтверждения затрат';
    ASSERT (SELECT count(*)=1 FROM planning.cycle WHERE equipment_id=pump AND due_on='2025-03-22' AND completed_at IS NULL),
        'Следующая дата отсчитана от фактического завершения';
    ASSERT (SELECT due_hours=1250 AND excess_hours=10 FROM planning.due_status WHERE equipment_id=compressor),
        'Наработочный порог 1250 ч, превышение 10 ч';
    ASSERT (SELECT count(*)=1 FROM assets.installation WHERE equipment_id=pump AND removed_at IS NULL), 'Одна действующая установка';
    ASSERT (SELECT count(*)>=1 FROM analytics.equipment_history WHERE equipment_id=pump AND kind='removed'), 'Снятие видно в истории';
    SELECT * INTO stats FROM analytics.availability(pump,'2025-02-20 08:00+03','2025-02-20 16:00+03','2025-02-20 16:00+03');
    ASSERT (stats.fund_hours,stats.planned_hours,stats.unplanned_hours,stats.down_hours,stats.availability_pct) = (8,1,3,4,50),
        'Пересечение простоев посчитано дважды';
    ASSERT (SELECT availability_pct IS NULL FROM analytics.availability(pump,'2025-02-21 08:00+03','2025-02-21 16:00+03')), 'Нулевой фонд';
    SELECT * INTO values_on_date FROM analytics.asset_value(pump,'2025-02-28');
    ASSERT (values_on_date.depreciation,values_on_date.residual,values_on_date.maintenance,values_on_date.ownership) =
        (3000,117000,6400,126400), 'Затраты, амортизация и стоимость владения';
    ASSERT (SELECT depreciation=0 FROM analytics.asset_value(pump,'2025-02-27')), 'Месяц ещё не завершён';
    ASSERT (SELECT depreciation=108000 AND residual=12000 FROM analytics.asset_value(pump,'2028-02-29')), 'Предел амортизации';
    PERFORM analytics.confirm_month(pump,'2025-02-01',controller);
    BEGIN
        UPDATE analytics.asset_terms SET useful_months=12 WHERE equipment_id=pump;
        RAISE EXCEPTION 'Разрешено изменение подтверждённых параметров';
    EXCEPTION WHEN check_violation THEN NULL; END;

    SELECT id,total INTO original_revision,v_cost FROM analytics.current_cost WHERE order_id=job;
    ASSERT v_cost=6400 AND original_revision=analytics.confirm_costs(job,controller), 'Повторное закрытие';
    SELECT line_key INTO STRICT source_key FROM analytics.work_cost_line WHERE order_id=job AND category='material';
    PERFORM analytics.confirm_costs(job,controller,1,'Исправлена цена по документу',jsonb_build_object(source_key,3200));
    ASSERT (SELECT total=6600 AND revision=2 FROM analytics.current_cost WHERE order_id=job), 'Текущая редакция';
    ASSERT (SELECT total=6400 FROM analytics.cost_revision WHERE id=original_revision), 'Исходный снимок';
    ASSERT (SELECT maintenance=6600 FROM analytics.asset_value(pump,'2025-02-28')), 'Редакции сложились дважды';
    BEGIN
        UPDATE repairs.material SET unit_price=9999 WHERE order_id=job;
        RAISE EXCEPTION 'Разрешено редактирование принятой строки';
    EXCEPTION WHEN check_violation THEN NULL; END;
    ASSERT NOT has_table_privilege(current_user,'core.audit_event','UPDATE'), 'Журнал доступен для редактирования';

    SELECT cycle_id INTO STRICT cycle_key FROM planning.due_status WHERE equipment_id=compressor;
    INSERT INTO planning.work_order (equipment_id,cycle_id,title,changed_by)
        VALUES (compressor,cycle_key,'Проверочное ТО',controller) RETURNING id INTO new_job;
    BEGIN
        INSERT INTO planning.work_order (equipment_id,cycle_id,title,changed_by) VALUES (compressor,cycle_key,'Дубль ТО',controller);
        RAISE EXCEPTION 'В цикле появилось два действующих задания';
    EXCEPTION WHEN unique_violation THEN NULL; END;
    PERFORM planning.change_order(new_job,1,controller,'assigned',tech,'2025-02-22 10:00+03','2025-02-22 12:00+03');
    BEGIN
        PERFORM planning.change_order(new_job,1,controller,'assigned',tech,NULL,NULL,'Старая версия');
        RAISE EXCEPTION 'Старая версия перезаписала задание';
    EXCEPTION WHEN serialization_failure THEN NULL; END;
    BEGIN
        PERFORM planning.change_order(new_job,2,controller,'assigned',tech,NULL,NULL);
        RAISE EXCEPTION 'Разрешён перенос без причины';
    EXCEPTION WHEN check_violation THEN NULL; END;
    PERFORM planning.change_order(new_job,2,controller,'in_progress',tech,'2025-02-22 10:00+03','2025-02-22 12:00+03');
    INSERT INTO repairs.operation (order_id,description,result) VALUES (new_job,'Проверка фильтра','Проверен');
    INSERT INTO repairs.labor (order_id,employee_id,starts_at,ends_at,hourly_rate)
        VALUES (new_job,tech,'2025-02-22 10:00+03','2025-02-22 12:00+03',1200);
    INSERT INTO repairs.external_service (order_id,description,amount,basis,includes_materials)
        VALUES (new_job,'Услуга с деталью',4000,'Контрольный пример',true) RETURNING id INTO service_key;
    SELECT id INTO STRICT part FROM assets.part_type WHERE code='DEMO-SEAL';
    INSERT INTO repairs.material (order_id,part_type_id,name_snapshot,quantity,unit_price,included_service_id)
        VALUES (new_job,part,'Деталь в цене услуги',1,3000,service_key);
    PERFORM planning.change_order(new_job,3,controller,'in_review',tech,'2025-02-22 10:00+03','2025-02-22 12:00+03');
    BEGIN
        INSERT INTO repairs.acceptance (order_id,equipment_id,actual_start,actual_end,accepted_at,accepted_by,outcome,test_result)
            VALUES (new_job,compressor,'2025-02-22 10:00+03','2025-02-22 12:00+03','2025-02-22 12:01+03',controller,'serviced','Проверено');
        RAISE EXCEPTION 'Принято ТО без точного показания';
    EXCEPTION WHEN check_violation THEN NULL; END;
    INSERT INTO assets.meter_reading (equipment_id,measured_at,hours,entered_by)
        VALUES (compressor,'2025-02-22 12:00+03',1270,tech) RETURNING id INTO new_reading;
    INSERT INTO repairs.acceptance (order_id,equipment_id,actual_start,actual_end,accepted_at,accepted_by,outcome,test_result,completion_reading_id)
        VALUES (new_job,compressor,'2025-02-22 10:00+03','2025-02-22 12:00+03','2025-02-22 12:01+03',controller,'serviced','Проверено',new_reading);
    ASSERT (SELECT due_hours=1520 FROM planning.due_status WHERE equipment_id=compressor), 'Новое наработочное ТО';
    PERFORM analytics.confirm_costs(new_job,controller);
    ASSERT (SELECT total=6400 AND material_total=0 FROM analytics.current_cost WHERE order_id=new_job), 'Деталь внутри услуги учтена дважды';
    BEGIN
        INSERT INTO assets.meter_reading (equipment_id,measured_at,hours,entered_by) VALUES (compressor,'2025-02-22 13:00+03',1272,tech);
        RAISE EXCEPTION 'Счётчик превысил календарную скорость';
    EXCEPTION WHEN check_violation THEN NULL; END;
    SELECT id INTO STRICT serial_key FROM assets.part_instance WHERE serial_no='SEAL-001' AND part_type_id=part;
    SELECT id INTO STRICT clearance FROM assets.part_assessment WHERE instance_id=serial_key;
    BEGIN
        INSERT INTO assets.installation (equipment_id,instance_id,clearance_id,installed_at,installed_by)
            VALUES (pump,serial_key,clearance,'2025-02-21 12:00+03',tech);
        RAISE EXCEPTION 'Разрешена переустановка без допуска после снятия';
    EXCEPTION WHEN check_violation THEN NULL; END;
    INSERT INTO repairs.fault (equipment_id,description,discovered_at,reported_by,priority,blocks_operation,status,decision_by)
        VALUES (pump,'Тест связи','2025-02-22 10:00+03',tech,'low',false,'confirmed',controller) RETURNING id INTO conflict_fault;
    BEGIN
        INSERT INTO planning.work_order (equipment_id,fault_id,title,changed_by) VALUES (compressor,conflict_fault,'Чужой объект',controller);
        RAISE EXCEPTION 'Задание связано с чужим оборудованием';
    EXCEPTION WHEN foreign_key_violation THEN NULL; END;
END $$;
ROLLBACK;
\echo OK — проверки схемы, сквозных сценариев и аналитики пройдены.
