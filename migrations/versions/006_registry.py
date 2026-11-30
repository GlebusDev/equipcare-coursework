"""Карточки оборудования, ручные остатки и связи справочника."""

from alembic import op

revision = "006_registry"
down_revision = None
branch_labels = None
depends_on = None


def upgrade():
    op.execute("""
        DO $$ BEGIN
          IF NOT EXISTS (SELECT FROM public.schema_migration WHERE name='005_app_access.sql') THEN
            RAISE EXCEPTION 'Сначала примените SQL-миграции 001–005';
          END IF;
        END $$
    """)
    op.execute("ALTER TABLE assets.equipment ADD COLUMN model core.nonblank")
    op.execute("""
        INSERT INTO assets.equipment_type (code, name) VALUES ('REGISTRY-UNSPECIFIED', 'Не указан')
        ON CONFLICT (code) DO NOTHING
    """)
    op.execute("""
        ALTER TABLE assets.part_type ADD COLUMN stock integer NOT NULL DEFAULT 0 CHECK (stock >= 0)
    """)
    op.execute("""
        CREATE TABLE assets.equipment_part (
            equipment_id bigint REFERENCES assets.equipment NOT NULL,
            part_id bigint REFERENCES assets.part_type NOT NULL,
            PRIMARY KEY (equipment_id, part_id)
        )
    """)
    op.execute("CREATE INDEX equipment_part_part_idx ON assets.equipment_part(part_id)")
    op.execute("GRANT SELECT, INSERT, DELETE ON assets.equipment_part TO equipcare_app")


def downgrade():
    op.execute("DROP TABLE assets.equipment_part")
    op.execute("ALTER TABLE assets.part_type DROP COLUMN stock")
    op.execute("ALTER TABLE assets.equipment DROP COLUMN model")
