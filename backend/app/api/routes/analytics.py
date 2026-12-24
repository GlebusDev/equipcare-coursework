from typing import Annotated

from fastapi import APIRouter, Query

from ...schemas.analytics import Report, ReportFilter, Schedule, ScheduleFilter
from ...schemas.planning import Equipment
from ..analytics_deps import AnalyticsServiceDep, Controller

router = APIRouter(prefix="/analytics", tags=["История и аналитика эксплуатации"])


@router.get("/equipment", response_model=list[Equipment])
def equipment(actor: Controller, service: AnalyticsServiceDep):
    """Оборудование, доступное по объекту или текущему месту эксплуатации."""
    return service.equipment(actor)


@router.get("/report", response_model=Report)
@router.get("/history", response_model=Report)
def report(
    actor: Controller,
    filters: Annotated[ReportFilter, Query()],
    service: AnalyticsServiceDep,
):
    """Обе даты включены. Вид события и пагинация влияют только на историю."""
    return service.report(actor, filters)


@router.get("/schedule", response_model=Schedule)
def schedule(
    actor: Controller,
    filters: Annotated[ScheduleFilter, Query()],
    service: AnalyticsServiceDep,
):
    """График доступного оборудования с фактическими датами выполнения."""
    return service.schedule(actor, filters)
