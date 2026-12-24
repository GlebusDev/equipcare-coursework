from datetime import date

from sqlalchemy import (
    BigInteger,
    CheckConstraint,
    Date,
    ForeignKey,
    ForeignKeyConstraint,
    Identity,
    Index,
    Integer,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.dialects.postgresql import DOMAIN
from sqlalchemy.orm import Mapped, mapped_column

from ..db.base import Base
from .shared import employee, equipment, fault

nonblank = DOMAIN("nonblank", Text, schema="core", create_type=False)


class ScheduleRule(Base):
    __tablename__ = "schedule_rule"
    __table_args__ = (
        CheckConstraint("interval_days > 0"),
        UniqueConstraint("id", "equipment_id"),
        {"schema": "planning"},
    )

    id: Mapped[int] = mapped_column(
        BigInteger, Identity(always=True), primary_key=True
    )
    equipment_id: Mapped[int] = mapped_column(ForeignKey(equipment.c.id))
    title: Mapped[str] = mapped_column(nonblank)
    first_due_on: Mapped[date] = mapped_column(Date)
    interval_days: Mapped[int] = mapped_column(Integer)
    created_by: Mapped[int] = mapped_column(ForeignKey(employee.c.id))


class ScheduleItem(Base):
    __tablename__ = "schedule_item"
    __table_args__ = (
        CheckConstraint("kind IN ('maintenance', 'repair')"),
        CheckConstraint("revision > 0"),
        CheckConstraint(
            "(kind = 'maintenance' AND rule_id IS NOT NULL "
            "AND original_due_on IS NOT NULL) "
            "OR (kind = 'repair' AND rule_id IS NULL "
            "AND original_due_on IS NULL)"
        ),
        UniqueConstraint("rule_id", "original_due_on"),
        UniqueConstraint("id", "equipment_id", "kind"),
        ForeignKeyConstraint(
            ("rule_id", "equipment_id"),
            (
                "planning.schedule_rule.id",
                "planning.schedule_rule.equipment_id",
            ),
        ),
        Index("schedule_item_planned_on_idx", "planned_on"),
        {"schema": "planning"},
    )

    id: Mapped[int] = mapped_column(
        BigInteger, Identity(always=True), primary_key=True
    )
    equipment_id: Mapped[int] = mapped_column(ForeignKey(equipment.c.id))
    kind: Mapped[str] = mapped_column(Text)
    title: Mapped[str] = mapped_column(nonblank)
    rule_id: Mapped[int | None] = mapped_column(BigInteger)
    original_due_on: Mapped[date | None] = mapped_column(Date)
    planned_on: Mapped[date] = mapped_column(Date)
    revision: Mapped[int] = mapped_column(Integer, server_default=text("1"))
    created_by: Mapped[int] = mapped_column(ForeignKey(employee.c.id))


class CompletedWork(Base):
    __tablename__ = "completed_work"
    __table_args__ = (
        CheckConstraint("kind IN ('maintenance', 'repair')"),
        CheckConstraint("fault_id IS NULL OR kind = 'repair'"),
        ForeignKeyConstraint(
            ("schedule_item_id", "equipment_id", "kind"),
            (
                "planning.schedule_item.id",
                "planning.schedule_item.equipment_id",
                "planning.schedule_item.kind",
            ),
        ),
        ForeignKeyConstraint(
            ("fault_id", "equipment_id"), (fault.c.id, fault.c.equipment_id)
        ),
        {"schema": "repairs"},
    )

    id: Mapped[int] = mapped_column(
        BigInteger, Identity(always=True), primary_key=True
    )
    equipment_id: Mapped[int] = mapped_column(ForeignKey(equipment.c.id))
    kind: Mapped[str] = mapped_column(Text)
    description: Mapped[str] = mapped_column(nonblank)
    performed_on: Mapped[date] = mapped_column(Date)
    recorded_by: Mapped[int] = mapped_column(ForeignKey(employee.c.id))
    schedule_item_id: Mapped[int | None] = mapped_column(
        BigInteger, unique=True
    )
    fault_id: Mapped[int | None] = mapped_column(BigInteger)
