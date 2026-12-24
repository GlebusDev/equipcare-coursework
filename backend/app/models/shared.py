from sqlalchemy import BigInteger, Boolean, Column, Table, Text
from sqlalchemy.dialects.postgresql import JSONB

from ..db.base import Base

equipment = Table(
    "equipment",
    Base.metadata,
    Column("id", BigInteger, primary_key=True),
    Column("inventory_no", Text),
    Column("name", Text),
    schema="assets",
)

employee = Table(
    "employee",
    Base.metadata,
    Column("id", BigInteger, primary_key=True),
    Column("login", Text),
    Column("active", Boolean),
    schema="core",
)

employee_role = Table(
    "employee_role",
    Base.metadata,
    Column("employee_id", BigInteger, primary_key=True),
    Column("role_code", Text, primary_key=True),
    schema="core",
)

audit_event = Table(
    "audit_event",
    Base.metadata,
    Column("actor_id", BigInteger),
    Column("entity", Text),
    Column("entity_id", BigInteger),
    Column("action", Text),
    Column("reason", Text),
    Column("details", JSONB),
    schema="core",
)

fault = Table(
    "fault",
    Base.metadata,
    Column("id", BigInteger, primary_key=True),
    Column("equipment_id", BigInteger),
    schema="repairs",
)
