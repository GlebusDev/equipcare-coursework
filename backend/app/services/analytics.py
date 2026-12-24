from ..core.exceptions import NotFoundError
from ..repositories.analytics import AnalyticsRepository
from ..schemas.analytics import (
    HistoryEvent,
    PageFilter,
    PlannedWork,
    Report,
    ReportFilter,
    Schedule,
    ScheduleFilter,
    Summary,
)
from ..schemas.planning import Equipment


class AnalyticsService:
    def __init__(self, repository: AnalyticsRepository) -> None:
        self._repository = repository

    def equipment(self, actor: int) -> list[Equipment]:
        return [
            Equipment.model_validate(row) for row in self._repository.equipment(actor)
        ]

    @staticmethod
    def _check_scope(filters: PageFilter, has_equipment: bool) -> None:
        if filters.equipment_id is not None and not has_equipment:
            raise NotFoundError("equipment_not_found", "Оборудование не найдено")

    def report(self, actor: int, filters: ReportFilter) -> Report:
        rows = self._repository.report(actor, filters)
        # Агрегат без GROUP BY возвращает строку и для пустого периода.
        totals = rows[0]
        self._check_scope(filters, totals["has_equipment"])
        return Report(
            summary=Summary.model_validate(totals),
            total=totals["total"],
            items=[
                HistoryEvent.model_validate(row)
                for row in rows
                if row["source_id"] is not None
            ],
        )

    def schedule(self, actor: int, filters: ScheduleFilter) -> Schedule:
        rows = self._repository.schedule(actor, filters)
        self._check_scope(filters, rows[0]["has_equipment"])
        return Schedule(
            total=rows[0]["total"],
            items=[PlannedWork.model_validate(row) for row in rows if row["id"] is not None],
        )
