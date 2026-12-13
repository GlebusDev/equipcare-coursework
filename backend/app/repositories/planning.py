from datetime import date

from sqlalchemy import insert, select, text, update
from sqlalchemy.orm import Session

from ..models import CompletedWork, ScheduleItem, ScheduleRule
from ..models.shared import audit_event, employee, employee_role, equipment

SCHEDULE_QUERY = (
    select(
        ScheduleItem.id,
        ScheduleItem.equipment_id,
        equipment.c.inventory_no,
        equipment.c.name.label("equipment_name"),
        ScheduleItem.kind,
        ScheduleItem.title,
        ScheduleItem.original_due_on,
        ScheduleItem.planned_on,
        ScheduleItem.revision,
        select(CompletedWork.id)
        .where(CompletedWork.schedule_item_id == ScheduleItem.id)
        .exists()
        .label("completed"),
    )
    .join(equipment, equipment.c.id == ScheduleItem.equipment_id)
)

# Округление вверх до первого интервала внутри периода.
GENERATE_SCHEDULE = text("""
    INSERT INTO planning.schedule_item (
        equipment_id, kind, title, rule_id, original_due_on, planned_on,
        created_by
    )
    SELECT r.equipment_id, 'maintenance', r.title, r.id,
           r.first_due_on + CAST(d.day_offset AS integer),
           r.first_due_on + CAST(d.day_offset AS integer),
           :planner_id
    FROM planning.schedule_rule AS r
    CROSS JOIN LATERAL generate_series(
        ((CAST(
            greatest(CAST(:date_from AS date) - r.first_due_on, 0) AS bigint
        ) + r.interval_days - 1) / r.interval_days) * r.interval_days,
        CAST(CAST(:date_to AS date) - r.first_due_on AS bigint),
        CAST(r.interval_days AS bigint)
    ) AS d(day_offset)
    WHERE (
        CAST(:equipment_id AS bigint) IS NULL OR r.equipment_id = :equipment_id
    )
    ORDER BY r.id, d.day_offset
    ON CONFLICT (rule_id, original_due_on) DO NOTHING
""")


class PlanningRepository:
    def __init__(self, session: Session) -> None:
        self._session = session

    def find_planner_id(self, login: str) -> int | None:
        query = (
            select(employee.c.id)
            .join(employee_role, employee_role.c.employee_id == employee.c.id)
            .where(
                employee.c.login == login,
                employee.c.active,
                employee_role.c.role_code == "planner",
            )
        )
        return self._session.scalar(query)

    def equipment_exists(self, equipment_id: int) -> bool:
        query = select(equipment.c.id).where(equipment.c.id == equipment_id)
        return self._session.scalar(query) is not None

    def list_equipment(self):
        query = select(equipment).order_by(
            equipment.c.inventory_no, equipment.c.id
        )
        return self._session.execute(query).mappings().all()

    def list_rules(self):
        query = select(ScheduleRule).order_by(ScheduleRule.id)
        return self._session.scalars(query).all()

    def add_rule(self, rule: ScheduleRule) -> None:
        self._session.add(rule)

    def generate_schedule(
        self,
        planner_id: int,
        date_from: date,
        date_to: date,
        equipment_id: int | None,
    ) -> int:
        result = self._session.execute(
            GENERATE_SCHEDULE,
            {
                "planner_id": planner_id,
                "date_from": date_from,
                "date_to": date_to,
                "equipment_id": equipment_id,
            },
        )
        return result.rowcount

    def list_schedule(
        self,
        date_from: date,
        date_to: date,
        equipment_id: int | None,
        kind: str | None,
    ):
        query = SCHEDULE_QUERY.where(
            ScheduleItem.planned_on.between(date_from, date_to)
        )
        if equipment_id is not None:
            query = query.where(ScheduleItem.equipment_id == equipment_id)
        if kind is not None:
            query = query.where(ScheduleItem.kind == kind)
        query = query.order_by(ScheduleItem.planned_on, ScheduleItem.id)
        return self._session.execute(query).mappings().all()

    def add_schedule_item(self, item: ScheduleItem) -> None:
        self._session.add(item)
        self._session.flush()

    def get_schedule_item(self, item_id: int):
        query = SCHEDULE_QUERY.where(ScheduleItem.id == item_id)
        return self._session.execute(query).mappings().one()

    def lock_schedule_item(self, item_id: int):
        query = (
            select(ScheduleItem.planned_on, ScheduleItem.revision)
            .where(ScheduleItem.id == item_id)
            .with_for_update()
        )
        return self._session.execute(query).one_or_none()

    def is_completed(self, item_id: int) -> bool:
        exists = (
            select(CompletedWork.id)
            .where(CompletedWork.schedule_item_id == item_id)
            .exists()
        )
        return bool(self._session.scalar(select(exists)))

    def update_schedule_date(
        self, item_id: int, revision: int, planned_on: date
    ) -> None:
        query = (
            update(ScheduleItem)
            .where(
                ScheduleItem.id == item_id, ScheduleItem.revision == revision
            )
            .values(planned_on=planned_on, revision=revision + 1)
        )
        self._session.execute(query)

    def log_reschedule(
        self, planner_id: int, item_id: int, reason: str, details: dict
    ) -> None:
        self._session.execute(
            insert(audit_event).values(
                actor_id=planner_id,
                entity="planning.schedule_item",
                entity_id=item_id,
                action="reschedule",
                reason=reason,
                details=details,
            )
        )

    def commit(self) -> None:
        self._session.commit()
