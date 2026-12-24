"""Запуск на отдельной учебной PostgreSQL после миграций, см. docs/analytics.md."""

import os
import unittest
from unittest.mock import patch
from uuid import uuid4


@unittest.skipUnless(
    os.getenv("EQUIPCARE_TEST_POSTGRES") == "1", "Нужна тестовая PostgreSQL"
)
class AnalyticsApiTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from argon2 import PasswordHasher
        from fastapi.testclient import TestClient
        from sqlalchemy import create_engine, text
        from sqlalchemy.orm import Session

        from backend.app.core.config import database_url
        from backend.app.db.session import get_session
        from backend.app.main import app

        engine = create_engine(database_url(owner=True), hide_parameters=True)
        cls.addClassCleanup(engine.dispose)
        connection = engine.connect()
        cls.addClassCleanup(connection.close)
        transaction = connection.begin()
        cls.addClassCleanup(transaction.rollback)

        def scalar(sql, **params):
            return connection.scalar(text(sql), params)

        seed = uuid4().hex
        cls.auth = ("control-" + seed, uuid4().hex)
        cls.tech = ("tech-" + seed, uuid4().hex)
        cls.inactive = ("inactive-" + seed, uuid4().hex)
        cls.planner = ("planner-" + seed, uuid4().hex)

        def employee(auth, role):
            uid = scalar(
                """INSERT INTO core.employee (login, password_hash, full_name)
                   VALUES (:login, :encoded, 'Тест') RETURNING id""",
                login=auth[0],
                encoded=PasswordHasher().hash(auth[1]),
            )
            connection.execute(
                text("INSERT INTO core.employee_role VALUES (:uid, :role)"),
                {"uid": uid, "role": role},
            )
            return uid

        manager = employee(cls.auth, "controller")
        tech = employee(cls.tech, "technician")
        inactive = employee(cls.inactive, "controller")
        employee(cls.planner, "planner")
        connection.execute(
            text("UPDATE core.employee SET active = false WHERE id = :id"), {"id": inactive}
        )
        connection.execute(
            text("INSERT INTO core.employee_role VALUES (:uid, 'technician')"),
            {"uid": manager},
        )
        asset_type = scalar(
            """INSERT INTO assets.equipment_type (code, name)
               VALUES (:code, 'Насос') RETURNING id""",
            code=seed,
        )

        def equipment(code):
            return scalar(
                """INSERT INTO assets.equipment (inventory_no, name, type_id, changed_by)
                   VALUES (:code, 'Насос', :type_id, :actor) RETURNING id""",
                code=code,
                type_id=asset_type,
                actor=tech,
            )

        cls.pump = equipment("P-" + seed)
        cls.compressor = equipment("K-" + seed)
        cls.other = equipment("C-" + seed)
        connection.execute(
            text("INSERT INTO core.equipment_access VALUES (:manager, :id)"),
            [{"manager": manager, "id": item} for item in (cls.pump, cls.compressor)],
        )
        fault = scalar(
            """INSERT INTO repairs.fault (
                   equipment_id, description, discovered_at, registered_at,
                   reported_by, priority, blocks_operation
               ) VALUES (
                   :id, 'Течь', '2026-04-29 20:00+00', '2026-04-29 21:00+00',
                   :by, 'normal', false
               ) RETURNING id""",
            id=cls.pump,
            by=tech,
        )
        plan = scalar(
            """INSERT INTO planning.schedule_item (
                   equipment_id, kind, title, planned_on, created_by
               ) VALUES (:id, 'repair', 'Замена', '2026-04-30', :by) RETURNING id""",
            id=cls.pump,
            by=tech,
        )
        connection.execute(
            text("""
            INSERT INTO repairs.completed_work (
                equipment_id, kind, description, performed_on, recorded_by,
                schedule_item_id, fault_id
            ) VALUES
                (:pump, 'repair', 'Замена', '2026-05-01', :by, :plan, :fault),
                (:other, 'repair', 'Чужой ремонт', '2026-05-01', :by, NULL, NULL)
        """),
            dict(pump=cls.pump, other=cls.other, by=tech, plan=plan, fault=fault),
        )

        # Сценарии из п. 3.4: внеплановый ремонт, второй доступный объект,
        # выполнение ТО в другом месяце и план без факта на чужом объекте.
        early_fault = scalar(
            """INSERT INTO repairs.fault (
                   equipment_id, description, discovered_at, registered_at, reported_by,
                   priority, blocks_operation, status, decision_by, resolved_at
               ) VALUES (
                   :pump, 'Утечка', '2026-04-03 08:00+03', '2026-04-03 09:00+03', :by,
                   'normal', false, 'resolved', :by, '2026-04-05 13:00+03'
               ) RETURNING id""",
            pump=cls.pump, by=tech,
        )
        service_plan = scalar(
            """WITH rule AS (
                   INSERT INTO planning.schedule_rule
                       (equipment_id, title, first_due_on, interval_days, created_by)
                   VALUES (:pump, 'Осмотр', '2026-04-30', 30, :by) RETURNING id
               )
               INSERT INTO planning.schedule_item (
                   equipment_id, kind, title, planned_on, original_due_on, rule_id, created_by
               ) SELECT :pump, 'maintenance', 'Осмотр', '2026-04-30', '2026-04-30', id, :by
                 FROM rule RETURNING id""",
            pump=cls.pump, by=tech,
        )
        connection.execute(
            text("""INSERT INTO planning.schedule_item
                       (equipment_id, kind, title, planned_on, created_by)
                    VALUES (:other, 'repair', 'Чужой план', '2026-04-30', :by)"""),
            {"other": cls.other, "by": tech},
        )
        connection.execute(
            text("""INSERT INTO repairs.completed_work (
                        equipment_id, kind, description, performed_on, recorded_by,
                        schedule_item_id, fault_id
                    ) VALUES
                       (:pump, 'maintenance', 'Осмотр', '2026-05-02', :by, :plan, NULL),
                       (:pump, 'repair', 'Вне графика', '2026-04-05', :by, NULL, :fault),
                       (:second, 'repair', 'Компрессор', '2026-04-05', :by, NULL, NULL)"""),
            dict(pump=cls.pump, second=cls.compressor, by=tech, plan=service_plan, fault=early_fault),
        )
        # Создаём данные как владелец, запросы API выполняем с правами приложения.
        connection.exec_driver_sql("SET LOCAL ROLE equipcare_app")

        def session():
            with Session(bind=connection) as db:
                yield db

        app.dependency_overrides[get_session] = session
        cls.addClassCleanup(app.dependency_overrides.pop, get_session)
        cls.client = TestClient(app)
        cls.addClassCleanup(cls.client.close)

    def report(self, path="report", **filters):
        params = {"date_from": "2026-04-30", "date_to": "2026-05-01"}
        return self.client.get(
            f"/api/analytics/{path}", params={**params, **filters}, auth=self.auth
        )

    def test_permissions(self):
        for path in (
            "/analytics", "/api/analytics/equipment", "/api/analytics/report",
            "/api/analytics/history", "/api/analytics/schedule",
        ):
            with self.subTest(path=path):
                self.assertEqual(self.client.get(path).status_code, 401)
                self.assertEqual(self.client.get(path, auth=self.tech).status_code, 403)
                self.assertEqual(self.client.get(path, auth=self.inactive).status_code, 401)
        response = self.client.get("/api/analytics/equipment", auth=self.auth)
        self.assertEqual([row["id"] for row in response.json()], [self.compressor, self.pump])
        self.assertEqual(response.headers["cache-control"], "no-store")
        wrong = self.client.get("/analytics", auth=(self.auth[0], "wrong"))
        self.assertEqual(wrong.status_code, 401)
        for path in ("report", "history", "schedule"):
            self.assertEqual(self.report(path, equipment_id=self.other).status_code, 404)

    def test_fleet_summary_and_links(self):
        result = self.report().json()
        self.assertEqual(
            result["summary"], {"faults": 1, "maintenance": 0, "repairs": 1}
        )
        self.assertEqual(result["total"], 2)
        work, fault = result["items"]
        self.assertEqual(work["event_on"], "2026-05-01")
        self.assertEqual(work["planned_on"], "2026-04-30")
        self.assertEqual(work["fault_id"], fault["source_id"])
        self.assertEqual(work["fault_on"], "2026-04-30")
        self.assertEqual(fault["fault_status"], "reported")
        filtered = self.report(equipment_id=self.pump, kind="fault").json()
        self.assertEqual(filtered["summary"], result["summary"])
        self.assertEqual(filtered["items"], [fault])
        self.assertEqual(self.report("history").json(), result)

    def test_unplanned_repair_and_equipment_filter(self):
        period = dict(date_from="2026-04-03", date_to="2026-04-05")
        fleet = self.report(**period).json()
        self.assertEqual(fleet["summary"], {"faults": 1, "maintenance": 0, "repairs": 2})
        pump = self.report(equipment_id=self.pump, **period).json()
        self.assertEqual(pump["summary"], {"faults": 1, "maintenance": 0, "repairs": 1})
        work, fault = pump["items"]
        self.assertEqual(work["event_on"], "2026-04-05")
        self.assertIsNone(work["schedule_item_id"])
        self.assertEqual(work["fault_id"], fault["source_id"])
        self.assertEqual(work["linked_fault_status"], "resolved")
        self.assertEqual(fault["event_on"], "2026-04-03")

    def test_month_boundary_and_pagination(self):
        april = self.report(date_to="2026-04-30").json()
        self.assertEqual(april["summary"], {"faults": 1, "maintenance": 0, "repairs": 0})
        may = dict(date_from="2026-05-01", date_to="2026-05-02", limit=1)
        first = self.report(**may).json()
        self.assertEqual(first["summary"], {"faults": 0, "maintenance": 1, "repairs": 1})
        self.assertEqual(first["total"], 2)
        self.assertEqual(first["items"][0]["planned_on"], "2026-04-30")
        self.assertEqual(first["items"][0]["event_on"], "2026-05-02")
        second = self.report(offset=1, **may).json()
        self.assertEqual(second["summary"], first["summary"])
        self.assertEqual(second["items"][0]["fault_on"], "2026-04-30")
        self.assertEqual(second["items"][0]["event_on"], "2026-05-01")
        self.assertEqual(self.report(offset=2, **may).json(), {**first, "items": []})

    def test_controller_schedule_uses_plan_dates_and_scope(self):
        plan = self.report("schedule", date_to="2026-04-30").json()
        self.assertEqual(plan["total"], 2)
        self.assertEqual({w["equipment_id"] for w in plan["items"]}, {self.pump})
        service = self.report("schedule", kind="maintenance").json()
        self.assertEqual(service["total"], 1)
        self.assertEqual(service["items"][0]["performed_on"], "2026-05-02")
        self.assertEqual(self.report("schedule", kind="fault").status_code, 422)
        response = self.client.post("/api/analytics/schedule", auth=self.auth, json={})
        self.assertEqual(response.status_code, 405)

    def test_schedule_and_history_share_completed_work(self):
        # Подменяем только настройки учебного входа, чтобы тест не требовал demo.sql.
        params = dict(equipment_id=self.pump, date_from="2026-04-30", date_to="2026-04-30")
        with (
            patch("backend.app.api.deps.DEMO_LOGIN", self.planner[0]),
            patch.dict(os.environ, {"PLANNING_DEMO_PASSWORD": self.planner[1]}),
        ):
            change = self.client.post(
                "/api/planning/schedule/repairs",
                auth=self.auth,
                json={"equipment_id": self.pump, "planned_on": "2026-04-30", "title": "План"},
            )
            self.assertEqual(change.status_code, 401)
            schedule = self.client.get("/api/planning/schedule", params=params, auth=self.planner)
        self.assertEqual(schedule.status_code, 200)
        planned = schedule.json()
        self.assertEqual(len(planned), 2)
        self.assertTrue(all(item["completed"] for item in planned))
        history = self.report(date_from="2026-05-01", date_to="2026-05-02").json()
        self.assertEqual(
            {row["schedule_item_id"] for row in history["items"]},
            {row["id"] for row in planned},
        )

    def test_invalid_queries_and_empty_period(self):
        for params in (
            {"date_to": "2026-04-29"},
            {"date_from": "0"},
            {"date_to": "2026-05-01T00:00:00"},
            {"date_from": "2026-02-29"},
            {"kind": "plan"},
            {"limit": 101},
            {"offset": -1},
            {"equipment_id": 0},
            {"actor": 99},
        ):
            with self.subTest(params=params):
                self.assertEqual(self.report(**params).status_code, 422)
        self.assertEqual(
            self.report(date_from="2026-05-03", date_to="2026-05-04").json(),
            {
                "summary": {"faults": 0, "maintenance": 0, "repairs": 0},
                "total": 0,
                "items": [],
            },
        )
