from ..core.exceptions import ConflictError, NotFoundError
from ..models import ScheduleItem, ScheduleRule
from ..repositories.planning import PlanningRepository
from ..schemas.planning import (
    Equipment,
    Period,
    RepairInput,
    RescheduleInput,
    Rule,
    RuleInput,
    ScheduleFilter,
)


class PlanningService:
    def __init__(self, repository: PlanningRepository) -> None:
        self._repository = repository

    def _require_equipment(self, equipment_id: int) -> None:
        if not self._repository.equipment_exists(equipment_id):
            raise NotFoundError(
                "equipment_not_found", "Оборудование не найдено"
            )

    def list_equipment(self) -> list[Equipment]:
        return [
            Equipment.model_validate(item)
            for item in self._repository.list_equipment()
        ]

    def list_rules(self) -> list[Rule]:
        return [
            Rule.model_validate(rule) for rule in self._repository.list_rules()
        ]

    def list_schedule(self, filters: ScheduleFilter):
        return self._repository.list_schedule(
            filters.date_from,
            filters.date_to,
            filters.equipment_id,
            filters.kind,
        )

    def create_rule(self, planner_id: int, data: RuleInput) -> ScheduleRule:
        self._require_equipment(data.equipment_id)
        rule = ScheduleRule(**data.model_dump(), created_by=planner_id)
        self._repository.add_rule(rule)
        self._repository.commit()
        return rule

    def generate_schedule(self, planner_id: int, period: Period) -> int:
        if period.equipment_id is not None:
            self._require_equipment(period.equipment_id)
        count = self._repository.generate_schedule(
            planner_id,
            period.date_from,
            period.date_to,
            period.equipment_id,
        )
        self._repository.commit()
        return count

    def add_repair(self, planner_id: int, data: RepairInput):
        self._require_equipment(data.equipment_id)
        item = ScheduleItem(
            **data.model_dump(), kind="repair", created_by=planner_id
        )
        self._repository.add_schedule_item(item)
        result = self._repository.get_schedule_item(item.id)
        self._repository.commit()
        return result

    def reschedule(self, planner_id: int, item_id: int, data: RescheduleInput):
        current = self._repository.lock_schedule_item(item_id)
        if current is None:
            raise NotFoundError(
                "graphic_not_found", "Запись графика не найдена"
            )
        if current.revision != data.revision:
            raise ConflictError(
                "record_already_change",
                "Запись уже изменена. Обновите график и повторите перенос",
            )
        if self._repository.is_completed(item_id):
            raise ConflictError(
                "reschedule_reject", "Выполненную работу нельзя перенести"
            )

        if data.planned_on != current.planned_on:
            self._repository.update_schedule_date(
                item_id, data.revision, data.planned_on
            )
            details = {
                "previous_planned_on": current.planned_on.isoformat(),
                "planned_on": data.planned_on.isoformat(),
                "revision": data.revision + 1,
            }
            self._repository.log_reschedule(
                planner_id, item_id, data.reason, details
            )
        result = self._repository.get_schedule_item(item_id)
        self._repository.commit()
        return result
