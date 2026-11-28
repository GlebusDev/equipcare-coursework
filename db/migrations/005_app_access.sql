-- Учётная запись для Python. Владелец БД выполняет миграции и загрузку демоданных.
\getenv app_password APP_DB_PASSWORD
SELECT 'CREATE ROLE equipcare_app LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'equipcare_app')
\gexec
ALTER ROLE equipcare_app WITH PASSWORD :'app_password';
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA core, assets, planning, repairs, analytics TO equipcare_app;
GRANT SELECT ON ALL TABLES IN SCHEMA core, assets, planning, repairs, analytics TO equipcare_app;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA core, assets, planning, repairs, analytics TO equipcare_app;

GRANT INSERT, UPDATE ON core.employee, core.location, assets.equipment_type, assets.equipment, assets.part_type TO equipcare_app;
GRANT INSERT, DELETE ON core.employee_role, core.location_access, core.equipment_access TO equipcare_app;
GRANT INSERT ON core.audit_event, core.attachment, assets.assignment, assets.operating_window,
    assets.compatibility, assets.part_instance, assets.part_assessment, assets.installation, assets.meter_reading TO equipcare_app;
GRANT UPDATE (ends_at, changed_by, reason) ON assets.assignment TO equipcare_app;
GRANT UPDATE (removed_at, removed_by, removal_condition, removed_via_order_id) ON assets.installation TO equipcare_app;
GRANT INSERT ON planning.service_rule, planning.rule_version TO equipcare_app;
GRANT INSERT (rule_id, version_id, equipment_id, base_date, base_reading_id) ON planning.cycle TO equipcare_app;
GRANT INSERT (equipment_id, cycle_id, fault_id, title, status, assignee_id, planned_start, planned_end, requires_stop, changed_by, change_reason)
    ON planning.work_order TO equipcare_app;
GRANT INSERT ON repairs.fault, repairs.acceptance, repairs.downtime TO equipcare_app;
GRANT UPDATE (status, decision_by, decision_note, diagnosis, duplicate_of, blocks_operation) ON repairs.fault TO equipcare_app;
GRANT UPDATE (ends_at, restored_by) ON repairs.downtime TO equipcare_app;
GRANT INSERT, UPDATE, DELETE ON repairs.operation, repairs.labor, repairs.external_service, repairs.material TO equipcare_app;
GRANT INSERT ON analytics.asset_terms, analytics.notification TO equipcare_app;
GRANT UPDATE (acquisition_cost, salvage_value, useful_months, changed_by) ON analytics.asset_terms TO equipcare_app;
GRANT UPDATE (read_at) ON analytics.notification TO equipcare_app;
