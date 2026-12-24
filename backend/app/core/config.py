import os
from pathlib import Path

from dotenv import load_dotenv
from sqlalchemy.engine import URL

ROOT_DIR = Path(__file__).resolve().parents[3]
load_dotenv(ROOT_DIR / ".env")


def database_url(*, owner: bool = False) -> URL:
    user = (
        os.getenv("POSTGRES_USER", "equipcare_owner")
        if owner else "equipcare_app"
    )
    password_key = "POSTGRES_PASSWORD" if owner else "APP_DB_PASSWORD"
    return URL.create(
        drivername="postgresql+psycopg",
        username=user,
        password=os.getenv(password_key),
        host=os.getenv("DB_HOST", "127.0.0.1"),
        port=int(os.getenv("DB_PORT", "5432")),
        database=os.getenv("POSTGRES_DB", "equipcare"),
    )
