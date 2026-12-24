"""Проверка запросов без сервера БД. Для дат используются данные 2026 года."""

import sqlite3
import unittest
from datetime import datetime, timedelta, timezone

from backend.app.repositories.analytics_sql import (
    CONTROLLER_ACCOUNT,
    EQUIPMENT_LIST,
    REPORT,
    SCHEDULE,
)


def moscow(zone, value):
    if value is None:
        return None
    if zone != "Europe/Moscow":
        raise ValueError(zone)
    return (
        datetime.fromisoformat(value)
        .astimezone(timezone(timedelta(hours=3)))
        .replace(tzinfo=None)
        .isoformat()
    )


class HistoryQueryTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.row_factory = sqlite3.Row
        self.db.create_function("timezone", 2, moscow)
        self.db.executescript("""
            ATTACH ':memory:' AS core;
            ATTACH ':memory:' AS assets;
            ATTACH ':memory:' AS repairs;
            ATTACH ':memory:' AS planning;

            CREATE TABLE core.employee (id, login, password_hash, active);
            CREATE TABLE core.employee_role (employee_id, role_code);
            CREATE TABLE core.location_access (employee_id, location_id);
            CREATE TABLE core.equipment_access (employee_id, equipment_id);
            CREATE TABLE assets.assignment (equipment_id, location_id, starts_at, ends_at);
            CREATE TABLE assets.equipment (id, inventory_no, name);
            CREATE TABLE repairs.fault (id, equipment_id, registered_at, description, status);
            CREATE TABLE repairs.completed_work (
                id, equipment_id, kind, performed_on, description, schedule_item_id, fault_id
            );
            CREATE TABLE planning.schedule_item (
                id, equipment_id, title, planned_on, original_due_on, kind
            );

            INSERT INTO core.employee VALUES
                (1, 'boss', 'hash', 1), (2, 'tech', 'hash', 1), (3, 'off', 'hash', 0);
            INSERT INTO core.employee_role VALUES
                (1, 'controller'), (2, 'technician'), (3, 'controller');
            INSERT INTO assets.equipment VALUES
                (1, 'P-01', 'Насос'), (2, 'K-02', 'Компрессор'), (3, 'C-03', 'Конвейер');
            INSERT INTO core.equipment_access VALUES (1, 1), (1, 2);
            INSERT INTO core.location_access VALUES (1, 5);
            INSERT INTO assets.assignment VALUES
                (1, 5, '2000-01-01', NULL), (3, 5, '2000-01-01', '2001-01-01'),
                (3, 5, '2999-01-01', NULL);
            INSERT INTO repairs.fault VALUES
                (1, 1, '2026-04-24T21:00:00+00:00', 'Перегрев', 'confirmed'),
                (2, 1, '2026-05-02T20:59:59+00:00', 'Течь', 'reported'),
                (3, 3, '2026-05-01T00:00:00+00:00', 'За пределами доступа', 'reported');
            INSERT INTO planning.schedule_item VALUES
                (10, 1, 'Замена', '2026-04-30', NULL, 'repair'),
                (11, 1, 'Осмотр', '2026-04-30', '2026-04-29', 'maintenance'),
                (12, 1, 'Только план', '2026-05-02', NULL, 'repair'),
                (13, 3, 'Чужой план', '2026-04-30', NULL, 'repair');
            INSERT INTO repairs.completed_work VALUES
                (1, 1, 'repair', '2026-05-01', 'Замена узла', 10, 1),
                (2, 1, 'maintenance', '2026-05-02', 'Осмотр', 11, NULL),
                (3, 2, 'repair', '2026-05-01', 'Вне плана', NULL, NULL),
                (4, 3, 'repair', '2026-05-01', 'За пределами доступа', NULL, NULL);
        """)

    def report(self, sql=REPORT, **filters):
        params = dict(
            actor=1,
            equipment_id=1,
            date_from="2026-04-25",
            date_to="2026-05-02",
            kind="all",
            limit=20,
            offset=0,
        )
        return self.db.execute(sql, {**params, **filters}).fetchall()

    @staticmethod
    def totals(rows):
        return tuple(rows[0][key] for key in ("faults", "maintenance", "repairs"))

    def test_controller_and_equipment_scope(self):
        def user(login):
            return self.db.execute(CONTROLLER_ACCOUNT, {"login": login}).fetchone()

        self.assertTrue(user("boss")["is_controller"])
        self.assertFalse(user("tech")["is_controller"])
        self.assertIsNone(user("off"))
        self.db.execute("DELETE FROM core.equipment_access WHERE equipment_id = 1")
        visible = self.db.execute(EQUIPMENT_LIST, {"actor": 1})
        self.assertEqual([row["id"] for row in visible], [2, 1])
        self.assertFalse(self.report(equipment_id=3)[0]["has_equipment"])
        self.assertFalse(self.report(equipment_id=999)[0]["has_equipment"])

    def test_dates_are_inclusive_in_moscow(self):
        self.assertEqual(self.totals(self.report(date_to="2026-04-30")), (1, 0, 0))
        may = self.report(date_from="2026-05-01")
        self.assertEqual(self.totals(may), (1, 1, 1))
        self.assertEqual(
            [r["event_on"] for r in may], ["2026-05-02"] * 2 + ["2026-05-01"]
        )
        self.assertEqual(self.totals(self.report(date_from="2026-05-02")), (1, 1, 0))

    def test_both_links_preserved_and_no_double_count(self):
        rows = self.report(kind="repair")
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["total"], 1)
        self.assertEqual(self.totals(rows), (2, 1, 1))
        self.assertEqual(rows[0]["planned_on"], "2026-04-30")
        self.assertEqual(rows[0]["fault_description"], "Перегрев")
        self.assertEqual(rows[0]["fault_on"], "2026-04-25")
        self.assertEqual(rows[0]["linked_fault_status"], "confirmed")

    def test_schedule_scope_and_work_outside_period(self):
        rows = self.report(SCHEDULE, equipment_id=None, date_to="2026-04-30")
        self.assertEqual([row["id"] for row in rows], [10, 11])
        self.assertEqual(rows[1]["performed_on"], "2026-05-02")
        self.assertEqual(rows[1]["original_due_on"], "2026-04-29")
        self.assertFalse(self.report(SCHEDULE, equipment_id=3)[0]["has_equipment"])
        pending = self.report(SCHEDULE, kind="repair", offset=1, limit=1)
        self.assertEqual(pending[0]["total"], 2)
        self.assertEqual(pending[0]["id"], 12)
        self.assertIsNone(pending[0]["work_id"])
        self.assertEqual(self.report(kind="maintenance")[0]["original_due_on"], "2026-04-29")

    def test_fleet_includes_unplanned_work_and_excludes_other_locations(self):
        rows = self.report(equipment_id=None)
        self.assertEqual(self.totals(rows), (2, 1, 2))
        self.assertEqual(rows[0]["total"], 5)
        self.assertIn("Вне плана", [r["description"] for r in rows])
        self.assertNotIn(3, [r["equipment_id"] for r in rows])

    def test_status_is_current_and_does_not_create_an_event(self):
        self.db.execute("UPDATE repairs.fault SET status='resolved' WHERE id=1")
        self.db.execute("UPDATE assets.equipment SET name='Переименован' WHERE id=1")
        faults = self.report(kind="fault")
        self.assertEqual(len(faults), 2)
        self.assertEqual(faults[-1]["fault_status"], "resolved")
        self.assertEqual(faults[-1]["equipment_name"], "Переименован")

    def test_empty_period_and_empty_page_keep_totals(self):
        empty = self.report(date_from="2026-05-03", date_to="2026-05-04")
        self.assertEqual(self.totals(empty), (0, 0, 0))
        self.assertTrue(empty[0]["has_equipment"])
        self.assertIsNone(empty[0]["source_id"])
        page = self.report(offset=10)
        self.assertEqual(self.totals(page), (2, 1, 1))
        self.assertIsNone(page[0]["source_id"])

    def test_stable_pagination_for_equal_dates_and_ids(self):
        first, second = (self.report(offset=i, limit=1)[0] for i in [0, 1])
        self.assertEqual(first["source_id"], second["source_id"])
        self.assertEqual((first["kind"], second["kind"]), ("fault", "maintenance"))
        self.assertEqual(first["total"], 4)
