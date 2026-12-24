from fastapi import FastAPI, Request
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles

from .api.analytics_deps import Controller
from .api.deps import DemoLogin
from .api.router import router
from .core.config import ROOT_DIR
from .core.exceptions import ApplicationError, ServiceUnavailableError

DIST_DIR = ROOT_DIR / "frontend" / "dist"

app = FastAPI(title="EquipCare – планирование и аналитика ТОиР")
app.include_router(router)
app.mount(
    "/assets",
    StaticFiles(directory=DIST_DIR / "assets", check_dir=False),
    name="assets",
)


@app.exception_handler(ApplicationError)
async def handle_application_error(
    _request: Request, error: ApplicationError
) -> JSONResponse:
    return JSONResponse(
        content={"code": error.code, "detail": error.message},
        status_code=error.status_code,
        headers=error.headers,
    )


def frontend() -> FileResponse:
    page = DIST_DIR / "index.html"
    if not page.is_file():
        raise ServiceUnavailableError(
            "frontend_not_built",
            "Соберите интерфейс командой npm run build в frontend",
        )
    return FileResponse(page, headers={"Cache-Control": "no-store"})


@app.get("/", include_in_schema=False)
def index(_: DemoLogin) -> FileResponse:
    return frontend()


@app.get("/analytics", include_in_schema=False)
def analytics(_: Controller) -> FileResponse:
    return frontend()
