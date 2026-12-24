from alembic import context
from sqlalchemy import create_engine, pool

from backend.app.core.config import database_url
from backend.app.db.base import Base
from backend.app.models import CompletedWork, ScheduleItem, ScheduleRule


MANAGED_TABLES = {
    (model.__table__.schema, model.__tablename__)
    for model in (ScheduleRule, ScheduleItem, CompletedWork)
}


def include_name(name, type_, parent_names):
    if type_ == "schema":
        return name in {"planning", "repairs"}
    if type_ == "table":
        return (parent_names["schema_name"], name) in MANAGED_TABLES
    return True


def include_object(obj, name, type_, reflected, compare_to):
    return type_ != "table" or (obj.schema, name) in MANAGED_TABLES


def run_migrations() -> None:
    if context.is_offline_mode():
        raise RuntimeError("Для миграций требуется подключение к PostgreSQL.")

    engine = create_engine(database_url(owner=True), poolclass=pool.NullPool)
    try:
        with engine.connect() as connection:
            context.configure(
                connection=connection,
                target_metadata=Base.metadata,
                include_schemas=True,
                include_name=include_name,
                include_object=include_object,
            )
            with context.begin_transaction():
                context.run_migrations()
    finally:
        engine.dispose()


run_migrations()
