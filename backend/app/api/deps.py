import os
from secrets import compare_digest
from typing import Annotated

from fastapi import Depends
from fastapi.security import HTTPBasic, HTTPBasicCredentials
from sqlalchemy.orm import Session

from ..core.exceptions import (
    ForbiddenError,
    ServiceUnavailableError,
    UnauthorizedError,
)
from ..db.session import get_session
from ..repositories.planning import PlanningRepository
from ..services.planning import PlanningService

DEMO_LOGIN = "demo.planner"
DEMO_REALM = "EquipCare planning"
basic_auth = HTTPBasic(auto_error=False, realm=DEMO_REALM)

Database = Annotated[Session, Depends(get_session)]


def get_planning_repository(session: Database) -> PlanningRepository:
    return PlanningRepository(session)


PlanningRepositoryDep = Annotated[
    PlanningRepository, Depends(get_planning_repository)
]


def get_planning_service(repository: PlanningRepositoryDep) -> PlanningService:
    return PlanningService(repository)


PlanningServiceDep = Annotated[PlanningService, Depends(get_planning_service)]


def demo_login(
    credentials: Annotated[HTTPBasicCredentials | None, Depends(basic_auth)],
) -> str:
    password = os.getenv("PLANNING_DEMO_PASSWORD")
    if not password:
        raise ServiceUnavailableError(
            "demo_password_missing", "Задайте PLANNING_DEMO_PASSWORD в .env"
        )
    if (
        credentials is None
        or credentials.username != DEMO_LOGIN
        or not compare_digest(credentials.password.encode(), password.encode())
    ):
        raise UnauthorizedError(
            "authentication_required",
            "Требуется вход",
            headers={"WWW-Authenticate": f'Basic realm="{DEMO_REALM}"'},
        )
    return DEMO_LOGIN


DemoLogin = Annotated[str, Depends(demo_login)]


def get_planner_id(login: DemoLogin, repository: PlanningRepositoryDep) -> int:
    planner_id = repository.find_planner_id(login)
    if planner_id is None:
        raise ForbiddenError(
            "demo_planner_missing",
            "Загрузите учебные данные с учётной записью планировщика",
        )
    return planner_id


Planner = Annotated[int, Depends(get_planner_id)]
