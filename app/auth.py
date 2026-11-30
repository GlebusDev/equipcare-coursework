import asyncio
import hashlib
import os
import secrets
from typing import Annotated

from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError
from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, Field, SecretStr
from sqlalchemy import text

from .database import DB

router = APIRouter(prefix="/api/auth", tags=["Вход"])
hasher = PasswordHasher()
dummy_hash = hasher.hash(secrets.token_hex(24))
COOKIE = "equipcare_session"
TTL = 8 * 3600


class Credentials(BaseModel):
    login: str = Field(min_length=1, max_length=200)
    password: SecretStr = Field(min_length=1, max_length=1024)


class Employee(BaseModel):
    id: int
    name: str
    roles: list[str]

    @property
    def editor(self):
        return "asset_specialist" in self.roles


def session_key(token: str):
    return "equipcare:session:" + hashlib.sha256(token.encode()).hexdigest()


async def current_user(request: Request, db: DB) -> Employee:
    token = request.cookies.get(COOKIE)
    employee_id = (
        await request.app.state.redis.get(session_key(token)) if token else None
    )
    if not employee_id:
        raise HTTPException(401, "Войдите в систему")
    row = (
        (
            await db.execute(
                text("""
        SELECT e.id, e.full_name AS name,
               ARRAY(SELECT code FROM core.role r JOIN core.employee_role er
                     ON er.role_code=r.code WHERE er.employee_id=e.id) AS roles
        FROM core.employee e WHERE e.id=:id AND e.active
    """),
                {"id": int(employee_id)},
            )
        )
        .mappings()
        .one_or_none()
    )
    if row is None:
        raise HTTPException(401, "Учётная запись недоступна")
    return Employee(**row)


User = Annotated[Employee, Depends(current_user)]


async def require_editor(user: User):
    if not user.editor:
        raise HTTPException(403, "Требуется роль специалиста по оборудованию")
    return user


Editor = Annotated[Employee, Depends(require_editor)]


def valid_password(stored, supplied):
    try:
        return hasher.verify(stored or dummy_hash, supplied)
    except (VerificationError, InvalidHashError):
        return False


@router.post("/login", status_code=204)
async def login(data: Credentials, request: Request, response: Response, db: DB):
    row = (
        await db.execute(
            text("""
        SELECT id, password_hash FROM core.employee WHERE login=:login AND active
    """),
            {"login": data.login.strip()},
        )
    ).first()
    valid = await asyncio.to_thread(
        valid_password,
        row.password_hash if row else None,
        data.password.get_secret_value(),
    )
    if not valid or not row:
        raise HTTPException(401, "Неверный логин или пароль")
    token = secrets.token_urlsafe(32)
    await request.app.state.redis.set(session_key(token), row.id, ex=TTL)
    response.set_cookie(
        COOKIE,
        token,
        max_age=TTL,
        httponly=True,
        samesite="strict",
        secure=os.getenv("COOKIE_SECURE", "0") == "1",
        path="/api",
    )


@router.get("/me")
async def me(user: User) -> Employee:
    return user


@router.post("/logout", status_code=204)
async def logout(request: Request, response: Response):
    token = request.cookies.get(COOKIE)
    if token:
        await request.app.state.redis.delete(session_key(token))
    response.delete_cookie(COOKIE, path="/api")
