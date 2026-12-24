import re
from datetime import date
from typing import Annotated, Literal

from pydantic import BaseModel, Field, field_validator

from .planning import Period, WorkKind

EventKind = Literal["fault", "maintenance", "repair"]


class PageFilter(Period):
    limit: Annotated[int, Field(ge=1, le=100)] = 20
    offset: Annotated[int, Field(ge=0, le=2_147_483_647)] = 0

    @field_validator("date_from", "date_to", mode="before")
    @classmethod
    def calendar_date(cls, value):
        # По умолчанию Pydantic также принимает Unix-время и полночь с часами.
        if isinstance(value, str) and not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", value):
            raise ValueError("Укажите дату в формате ГГГГ-ММ-ДД")
        return value


class ReportFilter(PageFilter):
    kind: EventKind | None = None


class ScheduleFilter(PageFilter):
    kind: WorkKind | None = None


class Summary(BaseModel):
    faults: int
    maintenance: int
    repairs: int


class HistoryEvent(BaseModel):
    equipment_id: int
    inventory_no: str
    equipment_name: str
    event_on: date
    kind: EventKind
    source_id: int
    description: str
    fault_status: str | None
    schedule_item_id: int | None
    schedule_title: str | None
    planned_on: date | None
    original_due_on: date | None
    fault_id: int | None
    fault_description: str | None
    fault_on: date | None
    linked_fault_status: str | None


class Report(BaseModel):
    summary: Summary
    total: int
    items: list[HistoryEvent]


class PlannedWork(BaseModel):
    id: int
    equipment_id: int
    inventory_no: str
    equipment_name: str
    kind: WorkKind
    title: str
    original_due_on: date | None
    planned_on: date
    performed_on: date | None
    work_id: int | None


class Schedule(BaseModel):
    total: int
    items: list[PlannedWork]
