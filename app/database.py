import os
from pathlib import Path
from typing import Annotated

from dotenv import load_dotenv
from fastapi import Depends, Request
from sqlalchemy import URL
from sqlalchemy.ext.asyncio import AsyncSession

ROOT = Path(__file__).resolve().parents[1]
load_dotenv(ROOT / ".env")


def database_url(owner=False):
    return URL.create(
        "postgresql+psycopg",
        username=os.environ["POSTGRES_USER"] if owner else "equipcare_app",
        password=os.environ["POSTGRES_PASSWORD" if owner else "APP_DB_PASSWORD"],
        host=os.getenv("DB_HOST", "127.0.0.1"),
        port=int(os.getenv("DB_PORT", "5432")),
        database=os.getenv("POSTGRES_DB", "equipcare"),
    )


async def session(request: Request):
    async with request.app.state.sessions() as db:
        yield db


DB = Annotated[AsyncSession, Depends(session)]
