import datetime as dt

from app.api.routes.days import calendar_now, get_reporting_settings
from app.core.config import Settings
from app.main import app
from tests.test_checklist_item_habits import create_routine, items
from tests.test_habits import LAST_WEEK, create
from tests.test_trends import record


def calendar(client, date, view="month"):
    response = client.get("/days/calendar", params={"date": str(date), "view": view})
    assert response.status_code == 200, response.text
    return response.json()


def test_week_spans_months_and_future_plans_do_not_create_activity(client):
    first = dt.date(2032, 3, 31)
    task_type = client.post("/task-types", json={"name": "Study"}).json()["id"]
    plan = client.post(
        f"/days/{first}/blocks",
        json={
            "task_type_id": task_type,
            "name": "Math",
            "start_minute": 1300,
            "end_minute": 1380,
        },
    ).json()["planned_blocks"][0]
    changed = client.patch(
        f"/days/{first}/blocks/{plan['id']}",
        json={
            "start_at": "2032-03-31T23:30:00Z",
            "end_at": "2032-04-01T01:00:00Z",
        },
    )
    assert changed.status_code == 200
    saved = client.get("/days").json()
    week = calendar(client, first, "week")
    assert (week["start"], week["end"]) == ("2032-03-29", "2032-04-04")
    assert len(week["days"]) == 7
    assert all(not d["actual"] and not d["completed"] for d in week["days"])
    parts = [b for day in week["days"] for b in day["planned"]]
    assert [(b["name"], b["start_minute"], b["end_minute"], b["minutes"]) for b in parts] == [
        ("Math", 1410, 1440, 30),
        ("Math", 0, 60, 60),
    ]
    april = calendar(client, "2032-04-02")
    assert len(april["days"]) == 30
    assert april["days"][0]["planned"] == [parts[1]]
    assert client.get("/days").json() == saved
    assert client.get("/days/chronicle?month=2032-04").json()["days"] == []


def test_recorded_time_is_clipped_and_goal_period_includes_prior_month(client):
    for path in ("Work", "Work/Design"):
        kind = client.post("/task-types", json={"name": path}).json()["id"]
        response = client.post(
            "/time-goals",
            json={
                "task_type_id": kind,
                "target_minutes": 180,
                "unit": "week",
                "start_date": "2025-04-01",
            },
        )
        assert response.status_code == 201
    recorded = client.post(
        "/actual-blocks",
        json={
            "task_type_id": kind,
            "name": "Review",
            "start_at": "2025-04-30T23:00:00Z",
            "end_at": "2025-05-01T00:30:00Z",
        },
    )
    assert recorded.status_code == 201
    report = calendar(client, "2025-05-01")
    [part] = report["days"][0]["actual"]
    assert (part["name"], part["start_minute"], part["end_minute"], part["minutes"]) == ("Review", 0, 30, 30)
    assert len(report["trackers"]) == 2
    assert set(part["goal_ids"]) == {g["id"] for g in report["trackers"]}
    for goal in report["trackers"]:
        cell = goal["days"]["2025-05-01"]
        assert cell["minutes"] == 30
        assert cell["progress"] == 0.5
        assert goal["days"]["2025-05-05"]["progress"] == 0
    assert client.delete(f"/actual-blocks/{part['id']}").status_code == 204
    assert calendar(client, "2025-05-01")["trackers"][0]["days"]["2025-05-01"]["minutes"] == 0


def test_separate_habit_and_checklist_completions_and_quota_counts(client):
    template = create_routine(client)
    item = items(client, template)["Stretch"]
    assert client.post(f"/habits/{template}/items/{item['id']}/days/{LAST_WEEK}").status_code == 200
    quota = create(client, mode="quota", frequency="weekly", quota_count=3, weekdays=[])
    for _ in range(2):
        assert client.post(f"/habits/{quota}/days/{LAST_WEEK}").status_code == 200
    report = calendar(client, LAST_WEEK, "week")
    rows = {row["name"]: row["days"][str(LAST_WEEK)] for row in report["trackers"]}
    assert rows["Morning routine"]["state"] == "missed"
    assert rows["Morning routine / Stretch"]["state"] == "met"
    assert rows["Gym"]["count"] == 2
    assert rows["Gym"]["progress"] == 2 / 3
    assert report["trackers"] == calendar(client, LAST_WEEK, "week")["trackers"]


def test_calendar_defaults_and_invalid_dates(client):
    today = client.get("/health").json()["today"]
    task = client.post("/tasks", json={"title": "Completion only"}).json()
    client.post(f"/tasks/{task['id']}/complete")
    report = client.get("/days/calendar").json()
    assert report["today"] == today
    assert next(d for d in report["days"] if d["date"] == today)["completed"] == ["Completion only"]
    assert client.get("/days/calendar?view=agenda").status_code == 422
    assert client.get("/days/calendar?date=2026-02-30").status_code == 422


def test_linked_plan_and_partial_quota_week_at_month_end(client):
    today = dt.date.fromisoformat(client.get("/health").json()["today"])
    first = (today.replace(day=1) - dt.timedelta(days=1)).replace(day=1)
    while first.weekday() == 0:
        first = (first - dt.timedelta(days=1)).replace(day=1)
    before = first - dt.timedelta(days=1)
    task = client.post("/tasks", json={"title": "Linked plan"}).json()
    saved = client.post(
        f"/days/{before}/blocks",
        json={
            "task_id": task["id"],
            "name": "Legacy title",
            "start_minute": 600,
            "end_minute": 690,
        },
    )
    assert saved.status_code == 200
    key = create(
        client,
        mode="quota",
        frequency="monthly",
        quota_count=2,
        weekdays=[],
        start_date=str(before.replace(day=1)),
    )
    assert client.post(f"/habits/{key}/days/{before}").status_code == 200
    result = calendar(client, first, "week")
    assert next(d for d in result["days"] if d["date"] == str(before))["planned"][0]["name"] == "Linked plan"
    cells = result["trackers"][0]["days"]
    assert cells[str(before)]["progress"] == 0.5
    assert cells[str(first)]["progress"] == 0


def test_running_actual_uses_local_midnight_and_stops_at_calendar_clock(client, monkeypatch):

    now = dt.datetime.fromisoformat("2026-09-17T16:25:00+00:00")
    monkeypatch.setitem(app.dependency_overrides, calendar_now, lambda: now)
    monkeypatch.setitem(
        app.dependency_overrides, get_reporting_settings, lambda: Settings(app_timezone="Asia/Singapore")
    )
    record("writing", "2026-09-17T15:40:00Z", None)
    report = client.get("/days/calendar?view=week").json()
    assert report["today"] == "2026-09-18"
    assert [(d["date"], b["minutes"]) for d in report["days"] for b in d["actual"]] == [
        ("2026-09-17", 20),
        ("2026-09-18", 25),
    ]


def test_repeated_wall_clock_hour_keeps_a_visible_elapsed_interval(client, monkeypatch):

    monkeypatch.setitem(
        app.dependency_overrides, calendar_now, lambda: dt.datetime(2025, 11, 3, tzinfo=dt.UTC)
    )
    monkeypatch.setitem(
        app.dependency_overrides, get_reporting_settings, lambda: Settings(app_timezone="America/New_York")
    )
    record("writing", "2025-11-02T05:45:00Z", "2025-11-02T06:15:00Z")
    [block] = calendar(client, "2025-11-02")["days"][1]["actual"]
    assert (block["start_minute"], block["end_minute"], block["minutes"]) == (105, 135, 30)
