from sqlalchemy import text
from sqlalchemy.orm import Session

from ..schemas.analytics import ReportFilter, ScheduleFilter
from .analytics_sql import CONTROLLER_ACCOUNT, EQUIPMENT_LIST, REPORT, SCHEDULE


class AnalyticsRepository:
    def __init__(self, session: Session) -> None:
        self._session = session

    def account(self, login: str):
        result = self._session.execute(text(CONTROLLER_ACCOUNT), {"login": login})
        return result.mappings().one_or_none()

    def equipment(self, actor: int):
        return (
            self._session.execute(text(EQUIPMENT_LIST), {"actor": actor})
            .mappings()
            .all()
        )

    def report(self, actor: int, filters: ReportFilter):
        return self._page(REPORT, actor, filters)

    def schedule(self, actor: int, filters: ScheduleFilter):
        return self._page(SCHEDULE, actor, filters)

    def _page(self, sql: str, actor: int, filters: ReportFilter | ScheduleFilter):
        params = filters.model_dump()
        params.update(actor=actor, kind=filters.kind or "all")
        return self._session.execute(text(sql), params).mappings().all()
