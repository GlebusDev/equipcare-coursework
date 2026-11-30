import os
from contextlib import asynccontextmanager

from fastapi import FastAPI
from redis.asyncio import Redis
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from . import auth
from .database import database_url


@asynccontextmanager
async def lifespan(app):
    engine = create_async_engine(database_url(), pool_pre_ping=True)
    app.state.sessions = async_sessionmaker(engine, expire_on_commit=False)
    app.state.redis = Redis.from_url(os.getenv("REDIS_URL", "redis://127.0.0.1:6379/0"),
                                     decode_responses=True)
    try:
        yield
    finally:
        await app.state.redis.aclose()
        await engine.dispose()


app = FastAPI(title="EquipCare", lifespan=lifespan)
app.include_router(auth.router)
