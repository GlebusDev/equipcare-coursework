import os
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from redis.asyncio import Redis
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from . import auth, events, parts, registry
from .database import ROOT, database_url


@asynccontextmanager
async def lifespan(app):
    engine = create_async_engine(
        database_url(), pool_pre_ping=True, hide_parameters=True
    )
    app.state.sessions = async_sessionmaker(engine, expire_on_commit=False)
    app.state.redis = Redis.from_url(
        os.getenv("REDIS_URL", "redis://127.0.0.1:6379/0"), decode_responses=True
    )
    try:
        yield
    finally:
        await app.state.redis.aclose()
        await engine.dispose()


app = FastAPI(title="EquipCare", lifespan=lifespan)
app.include_router(auth.router)


app.include_router(registry.router)
app.include_router(events.router)
app.include_router(parts.router)


@app.exception_handler(IntegrityError)
async def constraint_error(request, exc):
    state = getattr(exc.orig, "sqlstate", None)
    if state == "23505":
        return JSONResponse({"detail": "Этот номер или код уже занят"}, status_code=409)
    if state in {"23514", "23P01", "23503"}:
        return JSONResponse(
            {"detail": "Проверьте ссылки, остаток и причину перемещения при простое"},
            status_code=422,
        )
    raise exc


if (ROOT / "frontend/dist").is_dir():
    app.mount(
        "/",
        StaticFiles(directory=ROOT / "frontend/dist", html=True),
        name="registry-ui",
    )
