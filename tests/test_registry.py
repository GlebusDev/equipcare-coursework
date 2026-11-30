"""Integration tests against a running test API, PostgreSQL and Redis."""

import os
from uuid import uuid4

import httpx
import psycopg
import pytest


@pytest.fixture(scope="session")
def owner():
    name = os.environ["POSTGRES_DB"]
    if not name.endswith("_test"):
        pytest.fail("Используйте отдельную БД с суффиксом _test")
    with psycopg.connect(
        host=os.getenv("DB_HOST", "127.0.0.1"),
        port=os.environ["DB_PORT"],
        dbname=name,
        user=os.environ["POSTGRES_USER"],
        password=os.environ["POSTGRES_PASSWORD"],
        autocommit=True,
    ) as conn:
        yield conn


@pytest.fixture
def client(owner):
    with httpx.Client(
        base_url=os.getenv("TEST_WEB_URL", "http://127.0.0.1:8001") + "/api", timeout=10
    ) as c:
        yield c


def login(client, editor=True):
    key = "DEMO_EDITOR_PASSWORD" if editor else "DEMO_READER_PASSWORD"
    response = client.post(
        "/auth/login",
        json={
            "login": "demo.assets" if editor else "demo.tech",
            "password": os.environ[key],
        },
    )
    assert response.status_code == 204, response.text
    assert "httponly" in response.headers["set-cookie"].lower()


def created(response):
    assert response.status_code == 201, response.text
    return response.json()["id"]


def test_registry_scenario(client, owner):
    login(client)
    suffix = uuid4().hex[:10]
    pump = {
        "inventory_no": "Н-001-" + suffix,
        "name": "Насос " + suffix,
        "new_location": "Цех " + suffix,
    }
    key = created(client.post("/equipment", json=pump))
    card = client.get(f"/equipment/{key}").json()
    assert card["location"] == pump["new_location"]
    loc = card["location_id"]
    for q in (pump["name"].lower(), pump["inventory_no"].lower()):
        assert [
            r["id"]
            for r in client.get(
                "/equipment", params={"q": q, "location_id": loc}
            ).json()
        ] == [key]
    assert not client.get(
        "/equipment", params={"q": suffix, "location_id": loc + 100000}
    ).json()
    assert (
        client.post("/equipment", json={**pump, "name": "Компрессор"}).status_code
        == 409
    )

    rule = owner.execute(
        "INSERT INTO planning.service_rule(equipment_id,code) VALUES (%s,'P') RETURNING id",
        (key,),
    ).fetchone()[0]
    actor = client.get("/auth/me").json()["id"]
    version = owner.execute(
        """
        INSERT INTO planning.rule_version(rule_id,effective_on,title,interval_days,duration_minutes,
            requires_stop,required_operations,created_by)
        VALUES (%s,current_date,'Осмотр',7,30,false,ARRAY['Осмотр'],%s) RETURNING id
    """,
        (rule, actor),
    ).fetchone()[0]
    cycle = owner.execute(
        """
        INSERT INTO planning.cycle(rule_id,version_id,equipment_id,base_date)
        VALUES (%s,%s,%s,current_date) RETURNING id
    """,
        (rule, version, key),
    ).fetchone()[0]
    job = owner.execute(
        """
        INSERT INTO planning.work_order(equipment_id,cycle_id,title,changed_by)
        VALUES (%s,%s,'Плановый осмотр',%s) RETURNING id
    """,
        (key, cycle, actor),
    ).fetchone()[0]
    renamed = {
        **pump,
        "inventory_no": "Н-002-" + suffix,
        "new_location": "Цех 2 " + suffix,
        "model": "М1",
    }
    assert client.put(f"/equipment/{key}", json=renamed).json() == {"id": key}
    assert owner.execute(
        """
        SELECT e.inventory_no FROM planning.work_order w JOIN assets.equipment e ON e.id=w.equipment_id
        WHERE w.id=%s
    """,
        (job,),
    ).fetchone() == (renamed["inventory_no"],)
    assert owner.execute(
        "SELECT count(*) FROM assets.assignment WHERE equipment_id=%s", (key,)
    ).fetchone() == (2,)

    second = created(
        client.post("/equipment", json={**pump, "inventory_no": "К-" + suffix})
    )
    part = {"code": "У-" + suffix, "name": "Уплотнение", "stock": 4}
    pid = created(client.post("/parts", json=part))
    assert client.post("/parts", json=part).status_code == 409
    for machine in [key, second, second]:
        assert client.put(f"/equipment/{machine}/parts/{pid}").status_code == 204

    def stock(machine):
        return client.get(f"/equipment/{machine}").json()["parts"][0]["stock"]

    assert stock(key) == stock(second) == 4
    for invalid in [-1, 1.5, True]:
        assert (
            client.put(f"/parts/{pid}", json={**part, "stock": invalid}).status_code
            == 422
        )
        assert stock(key) == 4
    assert client.put(f"/parts/{pid}", json={**part, "stock": 0}).is_success
    assert stock(key) == stock(second) == 0
    assert client.delete(f"/equipment/{key}/parts/{pid}").status_code == 204
    assert client.get(f"/equipment/{key}").json()["parts"] == []


def test_permissions_and_logout(client, owner):
    assert client.get("/equipment").status_code == 401
    assert (
        client.post(
            "/auth/login", json={"login": "demo.tech", "password": "invalid"}
        ).status_code
        == 401
    )
    login(client, editor=False)
    visible = client.get("/equipment").json()
    assert "DEMO-P-001" in {row["inventory_no"] for row in visible}
    hidden = owner.execute(
        "SELECT id FROM assets.equipment WHERE inventory_no='DEMO-C-001'"
    ).fetchone()[0]
    assert hidden not in {row["id"] for row in visible}
    assert client.get(f"/equipment/{hidden}").status_code == 404
    assert client.get("/parts").status_code == 200
    assert (
        client.post("/parts", json={"code": "X", "name": "Y", "stock": 0}).status_code
        == 403
    )
    token = client.cookies.get("equipcare_session")
    assert client.post("/auth/logout").status_code == 204
    assert (
        client.get(
            "/auth/me", headers={"Cookie": f"equipcare_session={token}"}
        ).status_code
        == 401
    )
    login(client)
    assert {"asset_specialist", "admin"} <= set(client.get("/auth/me").json()["roles"])
