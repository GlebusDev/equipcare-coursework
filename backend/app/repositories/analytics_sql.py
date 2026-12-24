"""Запросы к общей БД. Все значения фильтров передаются параметрами."""

CONTROLLER_ACCOUNT = """
    SELECT e.id, e.password_hash,
           EXISTS (
               SELECT 1 FROM core.employee_role r
               WHERE r.employee_id = e.id AND r.role_code = 'controller'
           ) AS is_controller
    FROM core.employee e
    WHERE e.login = :login AND e.active
"""

# EXISTS исключает дубли при одновременном доступе к объекту и его цеху.
VISIBLE_EQUIPMENT = """
    SELECT e.id, e.inventory_no, e.name
    FROM assets.equipment e
    WHERE EXISTS (
        SELECT 1 FROM core.equipment_access a
        WHERE a.equipment_id = e.id AND a.employee_id = :actor
    ) OR EXISTS (
        SELECT 1
        FROM assets.assignment a
        JOIN core.location_access l ON l.location_id = a.location_id
        WHERE a.equipment_id = e.id AND l.employee_id = :actor
          AND a.starts_at <= CURRENT_TIMESTAMP
          AND (a.ends_at IS NULL OR a.ends_at > CURRENT_TIMESTAMP)
    )
"""

EQUIPMENT_LIST = VISIBLE_EQUIPMENT + " ORDER BY e.inventory_no, e.id"

SCOPE = f"""
    WITH visible AS ({VISIBLE_EQUIPMENT}),
    scope AS (
        SELECT * FROM visible
        WHERE CAST(:equipment_id AS bigint) IS NULL OR id = :equipment_id
    )
"""

# Сводка и страница истории читаются из одного снимка данных.
# Сначала считаем события, затем получаем описания и связи только для страницы.
REPORT = SCOPE + """,
    events AS (
        SELECT f.equipment_id, 'fault' AS kind, f.id AS source_id,
               date(timezone('Europe/Moscow', f.registered_at)) AS event_on
        FROM repairs.fault f
        JOIN scope e ON e.id = f.equipment_id
        WHERE date(timezone('Europe/Moscow', f.registered_at))
              BETWEEN :date_from AND :date_to
        UNION ALL
        SELECT w.equipment_id, w.kind, w.id, w.performed_on
        FROM repairs.completed_work w
        JOIN scope e ON e.id = w.equipment_id
        WHERE w.performed_on BETWEEN :date_from AND :date_to
    ),
    totals AS (
        SELECT count(*) FILTER (WHERE kind = 'fault') AS faults,
               count(*) FILTER (WHERE kind = 'maintenance') AS maintenance,
               count(*) FILTER (WHERE kind = 'repair') AS repairs,
               count(*) FILTER (WHERE :kind = 'all' OR kind = :kind) AS total
        FROM events
    ),
    page AS (
        SELECT * FROM events
        WHERE :kind = 'all' OR kind = :kind
        ORDER BY event_on DESC, source_id DESC, kind
        LIMIT :limit OFFSET :offset
    )
    SELECT t.*, EXISTS (SELECT 1 FROM scope) AS has_equipment,
           p.event_on, p.kind, p.source_id, p.equipment_id,
           e.inventory_no, e.name AS equipment_name,
           coalesce(f.description, w.description) AS description,
           f.status AS fault_status, w.schedule_item_id,
           s.title AS schedule_title, s.planned_on, s.original_due_on,
           w.fault_id, linked.description AS fault_description,
           linked.status AS linked_fault_status,
           date(timezone('Europe/Moscow', linked.registered_at)) AS fault_on
    FROM totals t
    LEFT JOIN page p ON TRUE
    LEFT JOIN scope e ON e.id = p.equipment_id
    LEFT JOIN repairs.fault f ON p.kind = 'fault' AND f.id = p.source_id
                           AND f.equipment_id = p.equipment_id
    LEFT JOIN repairs.completed_work w ON p.kind <> 'fault'
        AND w.id = p.source_id AND w.equipment_id = p.equipment_id
    LEFT JOIN planning.schedule_item s ON s.id = w.schedule_item_id
        AND s.equipment_id = p.equipment_id
    LEFT JOIN repairs.fault linked ON linked.id = w.fault_id
        AND linked.equipment_id = p.equipment_id
    ORDER BY p.event_on DESC, p.source_id DESC, p.kind
"""

# График для руководителя ограничен тем же парком, что и история.
# Период относится к плану, дата факта может выходить за его пределы.
SCHEDULE = SCOPE + """,
    planned AS (
        SELECT s.id, s.equipment_id, s.kind, s.title, s.original_due_on,
               s.planned_on, e.inventory_no, e.name AS equipment_name
        FROM planning.schedule_item s
        JOIN scope e ON e.id = s.equipment_id
        WHERE s.planned_on BETWEEN :date_from AND :date_to
          AND (:kind = 'all' OR s.kind = :kind)
    ),
    page AS (
        SELECT * FROM planned ORDER BY planned_on, id
        LIMIT :limit OFFSET :offset
    )
    SELECT t.total, EXISTS (SELECT 1 FROM scope) AS has_equipment,
           p.*, w.id AS work_id, w.performed_on
    FROM (SELECT count(*) AS total FROM planned) t
    LEFT JOIN page p ON TRUE
    LEFT JOIN repairs.completed_work w ON w.schedule_item_id = p.id
        AND w.equipment_id = p.equipment_id
    ORDER BY p.planned_on, p.id
"""
