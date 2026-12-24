"""Добавить календарный график и связь с выполненными работами."""

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql


revision = "planning_schedule"
down_revision = None
branch_labels = None
depends_on = None

LEGACY_MIGRATION = "006_planning_schedule.sql"
LEGACY_CHECKSUM = (
    "914c3fb6d230a8c94aafdbc0243e107771fc5069823ed7f91946366b2a7f6ace"
)
NONBLANK = postgresql.DOMAIN(
    "nonblank", sa.Text(), schema="core", create_type=False
)


def _legacy_migration_applied() -> bool:
    connection = op.get_bind()
    migration_table = connection.scalar(
        sa.text("SELECT to_regclass('public.schema_migration')")
    )
    if migration_table is None:
        raise RuntimeError("Сначала примените стартовые SQL-миграции 001–005.")

    has_bootstrap = connection.scalar(
        sa.text(
            "SELECT EXISTS (SELECT FROM public.schema_migration "
            "WHERE name = '005_app_access.sql')"
        )
    )
    if not has_bootstrap:
        raise RuntimeError("Сначала примените стартовые SQL-миграции 001–005.")

    legacy_checksum = connection.scalar(
        sa.text(
            "SELECT sha256 FROM public.schema_migration WHERE name = :name"
        ),
        {"name": LEGACY_MIGRATION},
    )
    if legacy_checksum is None:
        return False

    has_tables = connection.scalar(
        sa.text(
            "SELECT to_regclass('planning.schedule_rule') IS NOT NULL "
            "AND to_regclass('planning.schedule_item') IS NOT NULL "
            "AND to_regclass('repairs.completed_work') IS NOT NULL"
        )
    )
    if legacy_checksum != LEGACY_CHECKSUM or not has_tables:
        raise RuntimeError("Проверьте прежнюю SQL-миграцию графика и таблицы.")
    return True


def upgrade() -> None:
    if _legacy_migration_applied():
        return

    op.create_table(
        "schedule_rule",
        sa.Column(
            "id", sa.BigInteger(), sa.Identity(always=True), primary_key=True
        ),
        sa.Column(
            "equipment_id",
            sa.BigInteger(),
            sa.ForeignKey("assets.equipment.id"),
            nullable=False,
        ),
        sa.Column("title", NONBLANK, nullable=False),
        sa.Column("first_due_on", sa.Date(), nullable=False),
        sa.Column("interval_days", sa.Integer(), nullable=False),
        sa.Column(
            "created_by",
            sa.BigInteger(),
            sa.ForeignKey("core.employee.id"),
            nullable=False,
        ),
        sa.CheckConstraint("interval_days > 0"),
        sa.UniqueConstraint("id", "equipment_id"),
        schema="planning",
    )
    op.create_table(
        "schedule_item",
        sa.Column(
            "id", sa.BigInteger(), sa.Identity(always=True), primary_key=True
        ),
        sa.Column(
            "equipment_id",
            sa.BigInteger(),
            sa.ForeignKey("assets.equipment.id"),
            nullable=False,
        ),
        sa.Column("kind", sa.Text(), nullable=False),
        sa.Column("title", NONBLANK, nullable=False),
        sa.Column("rule_id", sa.BigInteger()),
        sa.Column("original_due_on", sa.Date()),
        sa.Column("planned_on", sa.Date(), nullable=False),
        sa.Column(
            "revision",
            sa.Integer(),
            server_default=sa.text("1"),
            nullable=False,
        ),
        sa.Column(
            "created_by",
            sa.BigInteger(),
            sa.ForeignKey("core.employee.id"),
            nullable=False,
        ),
        sa.CheckConstraint("kind IN ('maintenance', 'repair')"),
        sa.CheckConstraint("revision > 0"),
        sa.CheckConstraint(
            "(kind = 'maintenance' AND rule_id IS NOT NULL "
            "AND original_due_on IS NOT NULL) OR "
            "(kind = 'repair' AND rule_id IS NULL AND original_due_on IS NULL)"
        ),
        sa.UniqueConstraint("rule_id", "original_due_on"),
        sa.UniqueConstraint("id", "equipment_id", "kind"),
        sa.ForeignKeyConstraint(
            ("rule_id", "equipment_id"),
            (
                "planning.schedule_rule.id",
                "planning.schedule_rule.equipment_id",
            ),
        ),
        schema="planning",
    )
    op.create_index(
        "schedule_item_planned_on_idx",
        "schedule_item",
        ["planned_on"],
        schema="planning",
    )
    op.create_table(
        "completed_work",
        sa.Column(
            "id", sa.BigInteger(), sa.Identity(always=True), primary_key=True
        ),
        sa.Column(
            "equipment_id",
            sa.BigInteger(),
            sa.ForeignKey("assets.equipment.id"),
            nullable=False,
        ),
        sa.Column("kind", sa.Text(), nullable=False),
        sa.Column("description", NONBLANK, nullable=False),
        sa.Column("performed_on", sa.Date(), nullable=False),
        sa.Column(
            "recorded_by",
            sa.BigInteger(),
            sa.ForeignKey("core.employee.id"),
            nullable=False,
        ),
        sa.Column("schedule_item_id", sa.BigInteger(), unique=True),
        sa.Column("fault_id", sa.BigInteger()),
        sa.ForeignKeyConstraint(
            ("schedule_item_id", "equipment_id", "kind"),
            (
                "planning.schedule_item.id",
                "planning.schedule_item.equipment_id",
                "planning.schedule_item.kind",
            ),
        ),
        sa.ForeignKeyConstraint(
            ("fault_id", "equipment_id"),
            ("repairs.fault.id", "repairs.fault.equipment_id"),
        ),
        sa.CheckConstraint("kind IN ('maintenance', 'repair')"),
        sa.CheckConstraint("fault_id IS NULL OR kind = 'repair'"),
        schema="repairs",
    )

    op.execute(
        "GRANT SELECT, INSERT ON planning.schedule_rule, "
        "planning.schedule_item TO equipcare_app"
    )
    op.execute(
        "GRANT UPDATE (planned_on, revision) ON planning.schedule_item "
        "TO equipcare_app"
    )
    op.execute(
        "GRANT USAGE ON SEQUENCE planning.schedule_rule_id_seq, "
        "planning.schedule_item_id_seq "
        "TO equipcare_app"
    )
    op.execute("GRANT SELECT ON repairs.completed_work TO equipcare_app")


def downgrade() -> None:
    op.drop_table("completed_work", schema="repairs")
    op.drop_index(
        "schedule_item_planned_on_idx",
        table_name="schedule_item",
        schema="planning",
    )
    op.drop_table("schedule_item", schema="planning")
    op.drop_table("schedule_rule", schema="planning")
    op.get_bind().execute(
        sa.text(
            "DELETE FROM public.schema_migration "
            "WHERE name = :name AND sha256 = :checksum"
        ),
        {"name": LEGACY_MIGRATION, "checksum": LEGACY_CHECKSUM},
    )
