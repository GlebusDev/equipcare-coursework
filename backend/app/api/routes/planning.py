from typing import Annotated

from fastapi import APIRouter, Depends, Path, Query, status

from ...schemas.planning import (
    MAX_ID,
    Equipment,
    GenerationResult,
    Period,
    RepairInput,
    RescheduleInput,
    Rule,
    RuleInput,
    ScheduleFilter,
    ScheduleItem,
)
from ..deps import Planner, PlanningServiceDep, get_planner_id

router = APIRouter(prefix="/planning", tags=["Планирование ТОиР"])


@router.get(
    "/equipment",
    response_model=list[Equipment],
    dependencies=[Depends(get_planner_id)],
)
def equipment(service: PlanningServiceDep):
    return service.list_equipment()


@router.get(
    "/rules", response_model=list[Rule], dependencies=[Depends(get_planner_id)]
)
def rules(service: PlanningServiceDep):
    return service.list_rules()


@router.post(
    "/rules", response_model=Rule, status_code=status.HTTP_201_CREATED
)
def create_rule(
    data: RuleInput, planner_id: Planner, service: PlanningServiceDep
):
    return service.create_rule(planner_id, data)


@router.post("/schedule/generate", response_model=GenerationResult)
def generate_schedule(
    period: Period, planner_id: Planner, service: PlanningServiceDep
):
    count = service.generate_schedule(planner_id, period)
    return GenerationResult(created_count=count)


@router.get(
    "/schedule",
    response_model=list[ScheduleItem],
    dependencies=[Depends(get_planner_id)],
)
def schedule(
    filters: Annotated[ScheduleFilter, Query()], service: PlanningServiceDep
):
    return service.list_schedule(filters)


@router.post(
    "/schedule/repairs",
    response_model=ScheduleItem,
    status_code=status.HTTP_201_CREATED,
)
def add_repair(
    data: RepairInput, planner_id: Planner, service: PlanningServiceDep
):
    return service.add_repair(planner_id, data)


@router.patch("/schedule/{item_id}/reschedule", response_model=ScheduleItem)
def reschedule(
    item_id: Annotated[int, Path(gt=0, le=MAX_ID)],
    data: RescheduleInput,
    planner_id: Planner,
    service: PlanningServiceDep,
):
    return service.reschedule(planner_id, item_id, data)
