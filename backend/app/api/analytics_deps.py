from secrets import token_hex
from typing import Annotated

from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError
from fastapi import Depends, Response
from fastapi.security import HTTPBasic, HTTPBasicCredentials

from ..core.exceptions import ForbiddenError, UnauthorizedError
from ..repositories.analytics import AnalyticsRepository
from ..services.analytics import AnalyticsService
from .deps import Database

REALM = "EquipCare analytics"
basic = HTTPBasic(auto_error=False, realm=REALM)
hasher = PasswordHasher()
_dummy_hash = hasher.hash(token_hex(32))


def get_repository(session: Database) -> AnalyticsRepository:
    return AnalyticsRepository(session)


Repository = Annotated[AnalyticsRepository, Depends(get_repository)]


def get_controller(
    credentials: Annotated[HTTPBasicCredentials | None, Depends(basic)],
    repository: Repository,
    response: Response,
) -> int:
    response.headers["Cache-Control"] = "no-store"
    if credentials is not None:
        account = repository.account(credentials.username)
        encoded = account["password_hash"] if account else None
        try:
            verified = hasher.verify(encoded or _dummy_hash, credentials.password)
        except (InvalidHashError, VerificationError):
            verified = False
        if account and encoded and verified:
            if not account["is_controller"]:
                raise ForbiddenError(
                    "controller_required", "Нужны права руководителя ремонтной службы"
                )
            return account["id"]
    raise UnauthorizedError(
        "authentication_required",
        "Требуется вход",
        headers={"WWW-Authenticate": f'Basic realm="{REALM}"'},
    )


def get_service(repository: Repository) -> AnalyticsService:
    return AnalyticsService(repository)


Controller = Annotated[int, Depends(get_controller)]
AnalyticsServiceDep = Annotated[AnalyticsService, Depends(get_service)]
