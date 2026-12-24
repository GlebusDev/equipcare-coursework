from fastapi import APIRouter

from .routes.analytics import router as analytics_router
from .routes.planning import router as planning_router

router = APIRouter(prefix="/api")
router.include_router(analytics_router)
router.include_router(planning_router)
