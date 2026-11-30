from pydantic import BaseModel


class Identity(BaseModel):
    id: int


class LocationView(Identity):
    name: str


class PartView(Identity):
    code: str
    name: str
    stock: int


class EquipmentView(Identity):
    inventory_no: str
    name: str
    model: str | None
    location_id: int | None
    location: str | None


class EquipmentCard(EquipmentView):
    parts: list[PartView]
