from datetime import date
from typing import Annotated, Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    StringConstraints,
    model_validator,
)

MAX_ID = 9_223_372_036_854_775_807
EquipmentId = Annotated[int, Field(gt=0, le=MAX_ID)]
PositiveInt = Annotated[int, Field(strict=True, gt=0, le=2_147_483_647)]
Title = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=250)
]
Reason = Annotated[
    str,
    StringConstraints(strip_whitespace=True, min_length=1, max_length=1000),
]
WorkKind = Literal["maintenance", "repair"]


class Equipment(BaseModel):
    id: int
    inventory_no: str
    name: str


class RuleInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    equipment_id: EquipmentId
    title: Title
    first_due_on: date
    interval_days: PositiveInt


class Rule(RuleInput):
    model_config = ConfigDict(from_attributes=True)

    id: int


class Period(BaseModel):
    model_config = ConfigDict(extra="forbid")

    date_from: date
    date_to: date
    equipment_id: EquipmentId | None = None

    @model_validator(mode="after")
    def check_order(self):
        if self.date_from > self.date_to:
            raise ValueError("Начало периода не может быть позже окончания")
        return self


class ScheduleFilter(Period):
    kind: WorkKind | None = None


class GenerationResult(BaseModel):
    created_count: int


class RepairInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    equipment_id: EquipmentId
    title: Title
    planned_on: date


class RescheduleInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    planned_on: date
    reason: Reason
    revision: PositiveInt


class ScheduleItem(BaseModel):
    id: int
    equipment_id: int
    inventory_no: str
    equipment_name: str
    kind: WorkKind
    title: str
    original_due_on: date | None
    planned_on: date
    revision: int
    completed: bool
