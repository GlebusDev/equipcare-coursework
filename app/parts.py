from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select, text

from .auth import Editor, User
from .database import DB
from .events import save
from .models import Part
from .registry import CURRENT, VISIBLE, Label, scope
from .views import Identity, PartView

router = APIRouter(prefix="/api", tags=["Комплектующие"])


class PartInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: Label
    name: Label
    stock: int = Field(strict=True, ge=0, le=2147483647)


@router.get("/parts", response_model=list[PartView])
async def parts(user: User, db: DB):
    stmt = select(Part).order_by(Part.code)
    if not user.editor:
        stmt = stmt.where(
            Part.id.in_(
                text(f"""
            SELECT ep.part_id FROM assets.equipment_part ep
            JOIN assets.equipment e ON e.id=ep.equipment_id {CURRENT} WHERE {VISIBLE}
        """)
            )
        )
    return (await db.scalars(stmt, scope(user))).all()


@router.post("/parts", status_code=201, response_model=Identity)
async def create_part(data: PartInput, user: Editor, db: DB, request: Request):
    part = Part(**data.model_dump(), tracking="consumable")
    db.add(part)
    await save(db, request)
    return {"id": part.id}


@router.put("/parts/{part_id}", response_model=Identity)
async def update_part(
    part_id: int, data: PartInput, user: Editor, db: DB, request: Request
):
    part = await db.get(Part, part_id, with_for_update=True)
    if part is None:
        raise HTTPException(404, "Комплектующая не найдена")
    part.code, part.name, part.stock = data.code, data.name, data.stock
    await save(db, request)
    return {"id": part.id}


@router.put("/equipment/{equipment_id}/parts/{part_id}", status_code=204)
async def link(equipment_id: int, part_id: int, user: Editor, db: DB, request: Request):
    await db.execute(
        text("""
        INSERT INTO assets.equipment_part (equipment_id,part_id) VALUES (:equipment,:part)
        ON CONFLICT DO NOTHING
    """),
        {"equipment": equipment_id, "part": part_id},
    )
    await save(db, request)


@router.delete("/equipment/{equipment_id}/parts/{part_id}", status_code=204)
async def unlink(
    equipment_id: int, part_id: int, user: Editor, db: DB, request: Request
):
    await db.execute(
        text("""
        DELETE FROM assets.equipment_part WHERE equipment_id=:equipment AND part_id=:part
    """),
        {"equipment": equipment_id, "part": part_id},
    )
    await save(db, request)
