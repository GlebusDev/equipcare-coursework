\set ON_ERROR_STOP on
BEGIN;
SELECT pg_advisory_xact_lock(294791003);
CREATE TABLE IF NOT EXISTS public.demo_dataset (name text PRIMARY KEY, loaded_at timestamptz NOT NULL DEFAULT now());
SELECT NOT EXISTS (SELECT FROM public.demo_dataset WHERE name = 'workshop-v1') AS load_demo
\gset
\if :load_demo
DO $$
DECLARE
    specialist bigint; planner bigint; tech bigint; controller bigint; requester bigint;
    shop bigint; station bigint; pump_type bigint; compressor_type bigint; conveyor_type bigint;
    pump bigint; compressor bigint; conveyor bigint; seal bigint; old_seal bigint; new_seal bigint; clearance bigint;
    rule_key bigint; v_version bigint; v_cycle bigint; base_meter bigint;
    planned_job bigint; repair_job bigint; failure bigint;
BEGIN
    INSERT INTO core.employee (full_name, login) VALUES ('Марина Соколова','demo.assets') RETURNING id INTO specialist;
    INSERT INTO core.employee (full_name, login) VALUES ('Павел Орлов','demo.planner') RETURNING id INTO planner;
    INSERT INTO core.employee (full_name, login, hourly_rate) VALUES ('Илья Ветров','demo.tech',1200) RETURNING id INTO tech;
    INSERT INTO core.employee (full_name, login) VALUES ('Вера Лукина','demo.control') RETURNING id INTO controller;
    INSERT INTO core.employee (full_name, login) VALUES ('Нина Корнеева','demo.request') RETURNING id INTO requester;
    INSERT INTO core.employee_role VALUES (specialist,'asset_specialist'), (planner,'planner'), (tech,'technician'),
        (controller,'controller'), (requester,'requester'), (specialist,'admin');
    INSERT INTO core.location (code,name) VALUES ('DEMO-SHOP','Механический цех') RETURNING id INTO shop;
    INSERT INTO core.location (code,name) VALUES ('DEMO-STATION','Компрессорная') RETURNING id INTO station;
    INSERT INTO core.location_access VALUES (requester,shop), (tech,shop), (controller,shop), (controller,station);
    INSERT INTO assets.equipment_type (code,name) VALUES ('DEMO-PUMP','Насос') RETURNING id INTO pump_type;
    INSERT INTO assets.equipment_type (code,name) VALUES ('DEMO-COMP','Компрессор') RETURNING id INTO compressor_type;
    INSERT INTO assets.equipment_type (code,name) VALUES ('DEMO-CONV','Конвейер') RETURNING id INTO conveyor_type;
    INSERT INTO assets.equipment (inventory_no,name,type_id,manufacturer_serial,commissioned_on,specifications,changed_by)
        VALUES ('DEMO-P-001','Циркуляционный насос Н-1',pump_type,'P-823','2025-01-15','{"power_kw":5.5}',specialist) RETURNING id INTO pump;
    INSERT INTO assets.equipment (inventory_no,name,type_id,commissioned_on,specifications,changed_by)
        VALUES ('DEMO-C-001','Винтовой компрессор К-1',compressor_type,'2025-01-15','{"pressure_bar":8}',specialist) RETURNING id INTO compressor;
    INSERT INTO assets.equipment (inventory_no,name,type_id,commissioned_on,changed_by)
        VALUES ('DEMO-L-001','Ленточный конвейер Л-1',conveyor_type,'2025-01-15',specialist) RETURNING id INTO conveyor;
    INSERT INTO assets.assignment (equipment_id,location_id,responsible_id,changed_by,starts_at) VALUES
        (pump,shop,specialist,specialist,'2025-01-15 08:00+03'), (compressor,station,specialist,specialist,'2025-01-15 08:00+03'),
        (conveyor,shop,specialist,specialist,'2025-01-15 08:00+03');
    INSERT INTO assets.operating_window (equipment_id,starts_at,ends_at) VALUES (pump,'2025-02-20 08:00+03','2025-02-20 16:00+03');
    INSERT INTO analytics.asset_terms (equipment_id,acquisition_cost,salvage_value,useful_months,changed_by)
        VALUES (pump,120000,12000,36,specialist);
    INSERT INTO assets.part_type (code,name,tracking,reference_price) VALUES ('DEMO-SEAL','Торцевое уплотнение','serial',3000) RETURNING id INTO seal;
    INSERT INTO assets.part_type (code,name,tracking,unit,reference_price) VALUES ('DEMO-OIL','Компрессорное масло','consumable','л',450);
    INSERT INTO assets.compatibility VALUES (pump_type,seal);
    INSERT INTO assets.part_instance (part_type_id,serial_no) VALUES (seal,'SEAL-001') RETURNING id INTO old_seal;
    INSERT INTO assets.part_instance (part_type_id,serial_no) VALUES (seal,'SEAL-002') RETURNING id INTO new_seal;
    INSERT INTO assets.part_assessment (instance_id,assessed_at,assessed_by,condition)
        VALUES (old_seal,'2025-01-15 08:00+03',specialist,'fit') RETURNING id INTO clearance;
    INSERT INTO assets.installation (equipment_id,instance_id,clearance_id,installed_at,installed_by)
        VALUES (pump,old_seal,clearance,'2025-01-15 08:10+03',specialist);

    INSERT INTO assets.meter_reading (equipment_id,measured_at,hours,entered_by)
        VALUES (compressor,'2025-01-15 08:00+03',1000,specialist) RETURNING id INTO base_meter;
    INSERT INTO assets.meter_reading (equipment_id,measured_at,hours,entered_by) VALUES
        (compressor,'2025-02-18 08:00+03',1250,specialist), (compressor,'2025-02-20 08:00+03',1260,specialist);
    INSERT INTO planning.service_rule (equipment_id,code) VALUES (compressor,'DEMO-250H') RETURNING id INTO rule_key;
    INSERT INTO planning.rule_version (rule_id,effective_on,title,interval_hours,duration_minutes,requires_stop,required_operations,created_by)
        VALUES (rule_key,'2025-01-15','ТО компрессора через 250 ч',250,60,true,ARRAY['Проверка фильтра'],planner) RETURNING id INTO v_version;
    INSERT INTO planning.cycle (rule_id,version_id,equipment_id,base_reading_id) VALUES (rule_key,v_version,compressor,base_meter);
    INSERT INTO planning.service_rule (equipment_id,code) VALUES (pump,'DEMO-30D') RETURNING id INTO rule_key;
    INSERT INTO planning.rule_version (rule_id,effective_on,title,interval_days,duration_minutes,requires_stop,required_operations,created_by)
        VALUES (rule_key,'2025-01-15','Осмотр насоса',30,120,true,ARRAY['Проверка вибрации'],planner) RETURNING id INTO v_version;
    INSERT INTO planning.cycle (rule_id,version_id,equipment_id,base_date)
        VALUES (rule_key,v_version,pump,'2025-01-21') RETURNING id INTO v_cycle;
    INSERT INTO planning.work_order (equipment_id,cycle_id,title,status,assignee_id,planned_start,planned_end,changed_by,created_at)
        VALUES (pump,v_cycle,'Осмотр насоса','assigned',tech,'2025-02-20 10:00+03','2025-02-20 12:00+03',planner,'2025-02-17 09:00+03')
        RETURNING id INTO planned_job;
    PERFORM planning.change_order(planned_job,1,tech,'in_progress',tech,'2025-02-20 10:00+03','2025-02-20 12:00+03');
    INSERT INTO repairs.downtime (equipment_id,order_id,starts_at,opened_by) VALUES (pump,planned_job,'2025-02-20 10:00+03',tech);
    INSERT INTO repairs.fault (equipment_id,description,discovered_at,registered_at,reported_by,priority,blocks_operation)
        VALUES (pump,'Утечка через торцевое уплотнение','2025-02-20 10:55+03','2025-02-20 11:00+03',requester,'high',true) RETURNING id INTO failure;
    UPDATE repairs.fault SET status='confirmed',decision_by=controller,diagnosis='Повреждена пара трения' WHERE id=failure;
    INSERT INTO repairs.downtime (equipment_id,fault_id,starts_at,opened_by) VALUES (pump,failure,'2025-02-20 11:00+03',controller);
    INSERT INTO repairs.operation (order_id,description,result) VALUES (planned_job,'Проверка вибрации','Вибрация в пределах нормы');
    INSERT INTO repairs.labor (order_id,employee_id,starts_at,ends_at,hourly_rate)
        VALUES (planned_job,tech,'2025-02-20 10:00+03','2025-02-20 12:00+03',1200);
    PERFORM planning.change_order(planned_job,2,tech,'in_review',tech,'2025-02-20 10:00+03','2025-02-20 12:00+03');
    INSERT INTO repairs.acceptance (order_id,equipment_id,actual_start,actual_end,accepted_at,accepted_by,outcome,test_result)
        VALUES (planned_job,pump,'2025-02-20 10:00+03','2025-02-20 12:00+03','2025-02-20 12:05+03',controller,'serviced','Плановый осмотр принят');

    INSERT INTO planning.work_order (equipment_id,fault_id,title,status,assignee_id,requires_stop,changed_by,created_at)
        VALUES (pump,failure,'Замена торцевого уплотнения','assigned',tech,true,planner,'2025-02-20 11:10+03') RETURNING id INTO repair_job;
    PERFORM planning.change_order(repair_job,1,tech,'in_progress',tech,NULL,NULL);
    UPDATE assets.installation SET removed_at='2025-02-20 13:00+03',removed_by=tech,removal_condition='damaged',removed_via_order_id=repair_job
        WHERE instance_id=old_seal AND removed_at IS NULL;
    INSERT INTO assets.part_assessment (instance_id,assessed_at,assessed_by,condition)
        VALUES (new_seal,'2025-02-20 12:55+03',specialist,'fit') RETURNING id INTO clearance;
    INSERT INTO assets.installation (equipment_id,instance_id,clearance_id,installed_at,installed_by,installed_via_order_id)
        VALUES (pump,new_seal,clearance,'2025-02-20 13:00+03',tech,repair_job);
    INSERT INTO repairs.operation (order_id,description,result) VALUES (repair_job,'Замена уплотнения','После испытания утечек нет');
    INSERT INTO repairs.labor (order_id,employee_id,starts_at,ends_at,hourly_rate)
        VALUES (repair_job,tech,'2025-02-20 12:00+03','2025-02-20 14:00+03',1200);
    INSERT INTO repairs.material (order_id,part_type_id,name_snapshot,quantity,unit_price)
        VALUES (repair_job,seal,'Торцевое уплотнение',1,3000);
    INSERT INTO repairs.external_service (order_id,description,amount,basis)
        VALUES (repair_job,'Испытание герметичности',1000,'Протокол мастерской № 12');
    PERFORM planning.change_order(repair_job,2,tech,'in_review',tech,NULL,NULL);
    INSERT INTO repairs.acceptance (order_id,equipment_id,actual_start,actual_end,accepted_at,accepted_by,outcome,test_result)
        VALUES (repair_job,pump,'2025-02-20 12:00+03','2025-02-20 14:00+03','2025-02-20 14:05+03',controller,'restored','Утечка устранена');
    PERFORM analytics.confirm_costs(repair_job,controller);
    INSERT INTO analytics.notification (recipient_id,equipment_id,event_key,message)
        VALUES (controller,pump,'accepted/' || planned_job,'Осмотр принят. Требуется проверка затрат.');
END $$;
INSERT INTO public.demo_dataset (name) VALUES ('workshop-v1');
\echo Демонстрационные данные загружены.
\else
\echo Набор workshop-v1 уже загружен.
\endif
COMMIT;
