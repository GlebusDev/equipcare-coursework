from alembic import context
from sqlalchemy import create_engine

from app.database import database_url

engine = create_engine(database_url(owner=True))
with engine.connect() as connection:
    context.configure(connection=connection)
    with context.begin_transaction():
        context.run_migrations()
