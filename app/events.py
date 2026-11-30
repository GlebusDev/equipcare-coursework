import logging

from fastapi import APIRouter, Request
from fastapi.responses import StreamingResponse
from redis.exceptions import RedisError

from .auth import COOKIE, User, session_key
from .database import DB

router = APIRouter()
CHANNEL = "equipcare:registry:changes"


async def save(db: DB, request: Request):
    await db.commit()
    try:
        await request.app.state.redis.publish(CHANNEL, "refresh")
    except RedisError:
        logging.getLogger(__name__).warning(
            "Не удалось опубликовать уведомление реестра"
        )


@router.get("/api/events", tags=["Реестр"])
async def events(request: Request, user: User, db: DB):
    # Не удерживать соединение PostgreSQL на время жизни SSE.
    await db.rollback()
    cache = request.app.state.redis
    key = session_key(request.cookies[COOKIE])

    async def stream():
        async with cache.pubsub() as sub:
            await sub.subscribe(CHANNEL)
            yield "event: ready\ndata: {}\n\n"
            while not await request.is_disconnected():
                msg = await sub.get_message(ignore_subscribe_messages=True, timeout=12)
                if not await cache.exists(key):
                    yield "event: expired\ndata: {}\n\n"
                    break
                if msg:
                    yield "event: registry\ndata: {}\n\n"
                else:
                    yield ": keepalive\n\n"

    return StreamingResponse(
        stream(),
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
    )
