from typing import Annotated
from uuid import uuid4

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator
from sqlalchemy import text

from .auth import Editor, User
from .database import DB
from .events import save
from .views import EquipmentCard, EquipmentView, Identity, LocationView

router = APIRouter(prefix="/api", tags=["Оборудование"])
Label = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=250)
]


class EquipmentInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    inventory_no: Label
    name: Label
    model: Label | None = None
    location_id: int | None = Field(default=None, gt=0)
    new_location: Label | None = None
    reason: Label | None = None

    @model_validator(mode="after")
    def one_location(self):
        if (self.location_id is None) == (self.new_location is None):
            raise ValueError("Выберите место или укажите название нового")
        return self


# Специалист ведёт единый реестр. Остальные роли объединяют выданные сотруднику области.
VISIBLE = """(:editor OR (:reader AND (
    EXISTS (SELECT FROM core.equipment_access ea WHERE ea.employee_id=:actor AND ea.equipment_id=e.id)
    OR EXISTS (SELECT FROM core.location_access la WHERE la.employee_id=:actor AND la.location_id=a.location_id)
)))"""
CURRENT = """LEFT JOIN assets.assignment a ON a.equipment_id=e.id
             AND tstzrange(a.starts_at,a.ends_at,'[)') @> now()"""
CARD = f"""SELECT e.id,e.inventory_no,e.name,e.model,l.id AS location_id,l.name AS location
           FROM assets.equipment e {CURRENT}
           LEFT JOIN core.location l ON l.id=a.location_id WHERE {VISIBLE}"""


def scope(user):
    return {
        "editor": user.editor,
        "actor": user.id,
        "reader": bool(
            set(user.roles)
            & {"planner", "technician", "controller", "requester", "admin"}
        ),
    }


@router.get("/locations", response_model=list[LocationView])
async def locations(user: User, db: DB):
    return (
        (
            await db.execute(
                text(f"""
        SELECT l.id,l.name FROM core.location l WHERE :editor OR
        (:reader AND EXISTS (SELECT FROM core.location_access la
                             WHERE la.employee_id=:actor AND la.location_id=l.id))
        OR l.id IN (SELECT a.location_id FROM assets.equipment e {CURRENT} WHERE {VISIBLE})
        ORDER BY l.name,l.id
    """),
                scope(user),
            )
        )
        .mappings()
        .all()
    )


@router.get("/equipment", response_model=list[EquipmentView])
async def equipment(user: User, db: DB, q: str = "", location_id: int | None = None):
    # ICU обеспечивает регистронезависимый поиск кириллицы даже при initdb --locale=C.
    stmt = (
        CARD
        + """
        AND strpos(lower((e.inventory_no || ' ' || e.name) COLLATE "und-x-icu"),
                   lower(CAST(:q AS text) COLLATE "und-x-icu")) > 0
        AND (CAST(:location AS bigint) IS NULL OR l.id=:location)
        ORDER BY e.inventory_no, e.id
    """
    )
    return (
        (
            await db.execute(
                text(stmt), {**scope(user), "q": q.strip(), "location": location_id}
            )
        )
        .mappings()
        .all()
    )


@router.get("/equipment/{equipment_id}", response_model=EquipmentCard)
async def card(equipment_id: int, user: User, db: DB):
    args = {**scope(user), "id": equipment_id}
    row = (
        (await db.execute(text(CARD + " AND e.id=:id"), args)).mappings().one_or_none()
    )
    if row is None:
        raise HTTPException(404, "Карточка недоступна")
    parts = (
        (
            await db.execute(
                text("""
        SELECT p.id,p.code,p.name,p.stock FROM assets.equipment_part ep
        JOIN assets.part_type p ON p.id=ep.part_id WHERE ep.equipment_id=:id ORDER BY p.code
    """),
                args,
            )
        )
        .mappings()
        .all()
    )
    return {**row, "parts": parts}


async def resolve_location(data, db):
    if data.location_id is not None:
        if not await db.scalar(
            text("SELECT id FROM core.location WHERE id=:id"), {"id": data.location_id}
        ):
            raise HTTPException(422, "Место установки не найдено")
        return data.location_id
    # Одновременное добавление одноимённого места из двух форм.
    args = {"name": data.new_location}
    await db.execute(text("SELECT pg_advisory_xact_lock(31401,hashtext(:name))"), args)
    existing = await db.scalar(
        text("SELECT min(id) FROM core.location WHERE name=:name"), args
    )
    if existing:
        return existing
    return await db.scalar(
        text("""
        INSERT INTO core.location (name,code) VALUES (:name,:code) RETURNING id
    """),
        {**args, "code": str(uuid4())},
    )


async def assign(db, equipment_id, location_id, actor, reason):
    args = {"id": equipment_id, "loc": location_id, "actor": actor, "reason": reason}
    moment = await db.scalar(text("SELECT clock_timestamp()"))
    args["moment"] = moment
    active = (
        await db.execute(
            text("""
        SELECT id,location_id,responsible_id,ends_at FROM assets.assignment
        WHERE equipment_id=:id AND tstzrange(starts_at,ends_at,'[)') @> CAST(:moment AS timestamptz)
        FOR UPDATE
    """),
            args,
        )
    ).first()
    if active and active.location_id == location_id:
        return
    if active:
        await db.execute(
            text("""
            UPDATE assets.assignment SET ends_at=:moment,changed_by=:actor,reason=:reason WHERE id=:old
        """),
            {**args, "old": active.id},
        )
    end = (
        active.ends_at
        if active
        else await db.scalar(
            text("""
        SELECT min(starts_at) FROM assets.assignment WHERE equipment_id=:id AND starts_at>:moment
    """),
            args,
        )
    )
    await db.execute(
        text("""
        INSERT INTO assets.assignment (equipment_id,location_id,responsible_id,changed_by,starts_at,ends_at,reason)
        VALUES (:id,:loc,:responsible,:actor,:moment,:end,:reason)
    """),
        {**args, "responsible": active.responsible_id if active else actor, "end": end},
    )


@router.post("/equipment", status_code=201, response_model=Identity)
async def create(data: EquipmentInput, user: Editor, db: DB, request: Request):
    loc = await resolve_location(data, db)
    key = await db.scalar(
        text("""
        INSERT INTO assets.equipment(inventory_no,name,model,type_id,changed_by,commissioned_on)
        SELECT :inventory_no,:name,:model,id,:actor,(now() AT TIME ZONE 'Europe/Moscow')::date
        FROM assets.equipment_type WHERE code='REGISTRY-UNSPECIFIED' RETURNING id
    """),
        {**data.model_dump(), "actor": user.id},
    )
    await assign(db, key, loc, user.id, data.reason)
    await save(db, request)
    return {"id": key}


@router.put("/equipment/{equipment_id}", response_model=Identity)
async def update(
    equipment_id: int, data: EquipmentInput, user: Editor, db: DB, request: Request
):
    key = await db.scalar(
        text("""
        UPDATE assets.equipment SET inventory_no=:inventory_no,name=:name,model=:model,changed_by=:actor
        WHERE id=:id RETURNING id
    """),
        {**data.model_dump(), "actor": user.id, "id": equipment_id},
    )
    if key is None:
        raise HTTPException(404, "Оборудование не найдено")
    loc = await resolve_location(data, db)
    await assign(db, key, loc, user.id, data.reason)
    await save(db, request)
    return {"id": key}
