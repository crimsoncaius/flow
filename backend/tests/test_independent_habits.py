import datetime as dt
from uuid import uuid4

from app.core.config import get_settings
from app.core.time import today_in_tz


def today():
    return today_in_tz(get_settings().app_timezone)


def create_habit(client, **changes):
    body = {"title": "Read", "mode": "scheduled", "frequency": "daily",
            "start_date": today().isoformat(), **changes}
    return client.post("/habits/definitions", json=body).raise_for_status().json()


def create_series(client, **changes):
    body = {"title": "Reading task", "mode": "scheduled", "frequency": "daily",
            "start_date": today().isoformat(), **changes}
    return client.post("/recurring-templates", json=body).raise_for_status().json()


def cell(week, habit_id, day=None):
    row = next(h for h in week["habits"] if h["habit_id"] == habit_id)
    return next(c for c in row["days"] if c["date"] == (day or today()).isoformat())


def checkoff(client, habit, *, day=None):
    path = f'/habits/{-habit["id"]}/days/{(day or today()).isoformat()}'
    return path, client.post(path).raise_for_status().json()


def undo(client, habit, result):
    return client.post(f'/habits/{-habit["id"]}/undo/{result["undo_token"]}').raise_for_status().json()


def get_week(client):
    return client.get("/habits").raise_for_status().json()


def get_task(client, series):
    return next(
        t for t in client.get("/tasks").raise_for_status().json()["items"]
        if t["recurring_template_id"] == series["id"]
    )


def test_standalone_habit_does_not_generate_tasks_and_undo_reverses_exact_log(client):
    key = uuid4().hex
    habit = create_habit(client, creation_id=key)
    assert create_habit(client, creation_id=key)["id"] == habit["id"]
    assert client.get("/tasks").json()["items"] == []
    path, saved = checkoff(client, habit)
    assert cell(saved, habit["id"])["state"] == "met"
    assert client.post(path).json()["undo_token"] is None
    removed = undo(client, habit, saved)
    assert cell(removed, habit["id"])["state"] == "open"

    _, saved = checkoff(client, habit)
    uncheck = client.delete(path).raise_for_status().json()
    assert cell(uncheck, habit["id"])["state"] == "open"
    assert cell(undo(client, habit, uncheck), habit["id"])["state"] == "met"
    assert client.post(f'/habits/{-habit["id"]}/undo/{saved["undo_token"]}').status_code == 409


def test_linked_schedule_preserves_both_rules_and_paired_completion(client):
    habit = create_habit(client, mode="quota", frequency="weekly", quota_count=3)
    series = create_series(client, habit_id=habit["id"])
    assert series["habit_title"] == "Read"
    assert series["frequency"] == "daily"
    saved = client.get(f'/habits/definitions/{habit["id"]}').json()
    assert saved["frequency"] == "weekly"
    assert saved["linked_template_id"] == series["id"]

    task = get_task(client, series)
    client.patch(f'/tasks/{task["id"]}', json={"status": "in_progress"}).raise_for_status()
    path, checked = checkoff(client, habit)
    assert client.get(f'/tasks/{task["id"]}').json()["status"] == "completed"
    assert cell(checked, habit["id"])["count"] == 1

    # Additional checkoffs count as Habit sessions without completing another task.
    standalone = client.post(path).raise_for_status().json()
    assert cell(standalone, habit["id"])["count"] == 2
    assert cell(undo(client, habit, checked), habit["id"])["count"] == 1
    assert client.get(f'/tasks/{task["id"]}').json()["status"] == "in_progress"


def test_link_after_completion_preserves_existing_progress_and_unlink_preserves_new_history(client):
    habit = create_habit(client, mode="quota", frequency="weekly", quota_count=3)
    series = create_series(client)
    task = get_task(client, series)
    completed = client.post(f'/tasks/{task["id"]}/complete').raise_for_status().json()
    client.patch(f'/recurring-templates/{series["id"]}', json={"habit_id": habit["id"]}).raise_for_status()
    assert cell(get_week(client), habit["id"])["count"] == 0
    client.post(f'/tasks/{task["id"]}/reopen').raise_for_status()
    client.post(f'/tasks/{task["id"]}/complete').raise_for_status()
    assert cell(get_week(client), habit["id"])["count"] == 1
    client.patch(f'/recurring-templates/{series["id"]}', json={"habit_id": None}).raise_for_status()
    assert client.get(f'/habits/definitions/{habit["id"]}').json()["linked_template_id"] is None
    assert cell(get_week(client), habit["id"])["count"] == 1
    assert completed["task"]["id"] == task["id"]
    client.post(f'/tasks/{task["id"]}/reopen').raise_for_status()
    assert cell(get_week(client), habit["id"])["count"] == 1


def test_habit_checkoff_on_non_task_day_stays_standalone(client):
    habit = create_habit(client)
    other_day = (today().weekday() + 1) % 7
    series = create_series(client, frequency="weekly", weekdays=[other_day], habit_id=habit["id"])
    _, checked = checkoff(client, habit)
    assert cell(checked, habit["id"])["state"] == "met"
    assert all(t["status"] != "completed" for t in client.get("/tasks").json()["items"])
    assert series["habit_id"] == habit["id"]


def test_create_link_on_series_edit_then_archive_habit(client):
    series = create_series(client)
    created = client.patch(f'/recurring-templates/{series["id"]}', json={"create_habit": True}).raise_for_status().json()
    habit = client.get(f'/habits/definitions/{created["habit_id"]}').raise_for_status().json()
    assert habit["title"] == series["title"]
    assert habit["start_date"] == series["start_date"]

    edited = client.patch(f'/habits/definitions/{habit["id"]}', json={"title": "Book time"}).raise_for_status().json()
    assert edited["title"] == "Book time"
    assert client.get(f'/recurring-templates/{series["id"]}').json()["title"] == series["title"]
    client.delete(f'/habits/definitions/{habit["id"]}').raise_for_status()
    assert client.get("/habits/definitions").json() == []
    assert client.get(f'/recurring-templates/{series["id"]}').json()["habit_id"] is None


def test_quota_tracker_moves_to_todo_between_sessions(client):
    series = create_series(client, mode="quota", frequency="weekly", quota_count=3)
    task = get_task(client, series)
    first = task["session_tasks"][0]["id"]
    client.patch(f"/tasks/{first}", json={"status": "in_progress"}).raise_for_status()
    assert get_task(client, series)["status"] == "in_progress"
    client.post(f"/tasks/{first}/complete").raise_for_status()
    assert get_task(client, series)["status"] == "open"


def test_migration_keeps_old_completion_and_checklist_history_but_one_series_row(tmp_path, prepare_legacy_schema):
    from alembic.config import Config
    from sqlalchemy import create_engine, select
    from sqlalchemy.orm import Session

    from alembic import command
    from app.models.activity import ActivityState
    from app.models.assistant import AssistantPreferences
    from app.models.battle_plan import Task
    from app.schemas.battle_plan import RecurringTemplateCreate
    from app.services.recurrence import habits, templates
    from app.services.task_completion_service import record_dated_completion

    db_day = today() - dt.timedelta(days=1)
    engine = create_engine(f"sqlite:///{tmp_path / 'legacy-habits.db'}")
    prepare_legacy_schema(engine, "061_assistant_series")
    with Session(engine) as db:
        series = templates.create_template(db, RecurringTemplateCreate(
            title="Bedtime", start_date=db_day, mode="scheduled", frequency="daily",
            track_as_habit=True, checklist_titles=["Read"], confirm_backfill=True,
        ), get_settings())
        series_id = series.id
        db.merge(ActivityState(id=1, workouts={"settings": {"habit_id": series_id}}))
        db.add(AssistantPreferences(id=1, mode="off", categories=[], version=1,
                                    notifications={"habits": {str(series_id): "08:00", f"{series_id}:1": "09:00"}}))
        db.commit()
        task = db.scalar(select(Task).where(Task.recurring_template_id == series_id,
                                             Task.recurrence_kind == "scheduled")
                         .order_by(Task.id).limit(1))
        assert task is not None
        record_dated_completion(
            db, task.id, dt.datetime.combine(db_day, dt.time(12), tzinfo=dt.UTC), credit_habit=False,
        )
    with engine.connect() as connection:
        config = Config("alembic.ini")
        config.attributes["connection"] = connection
        command.upgrade(config, "head")
        connection.commit()
    with Session(engine) as db:
        result = habits.read_week(db, db_day, get_settings())
        parent = next(row for row in result.habits if row.habit_id is not None)
        assert parent.linked_template_id == series_id
        assert db.get(ActivityState, 1).workouts["settings"]["habit_id"] == parent.template_id
        assert db.get(AssistantPreferences, 1).notifications["habits"] == {
            str(parent.template_id): "08:00", f"{series_id}:1": "09:00",
        }
        assert next(day for day in parent.days if day.date == db_day).state == "met"
        group = next(row for row in result.habits if row.template_id == series_id)
        assert not group.tracked
        assert [item.title for item in group.items] == ["Read"]
    engine.dispose()


def test_task_undo_removes_only_its_linked_credit(client):
    habit = create_habit(client, mode="quota", frequency="weekly", quota_count=3)
    series = create_series(client, habit_id=habit["id"])
    task = get_task(client, series)
    completion = client.post(f'/tasks/{task["id"]}/complete').raise_for_status().json()
    checkoff(client, habit)
    assert cell(get_week(client), habit["id"])["count"] == 2
    client.post(f'/tasks/{task["id"]}/undo-completion', json={
        "undo_token": completion["undo_token"],
    }).raise_for_status()
    assert cell(get_week(client), habit["id"])["count"] == 1


def test_linked_quota_completes_active_session_first_and_undo_restores_it(client):
    series = create_series(client, mode="quota", frequency="weekly", quota_count=3, create_habit=True)
    task = get_task(client, series)
    earlier, active, _ = task["session_tasks"]
    client.patch(f'/tasks/{active["id"]}', json={"status": "in_progress"}).raise_for_status()
    habit = {"id": series["habit_id"]}
    _, checked = checkoff(client, habit)
    assert get_task(client, series)["status"] == "open"
    assert client.get(f'/tasks/{earlier["id"]}').json()["status"] == "open"
    assert client.get(f'/tasks/{active["id"]}').json()["status"] == "completed"
    undo(client, habit, checked)
    assert client.get(f'/tasks/{active["id"]}').json()["status"] == "in_progress"
    assert get_task(client, series)["status"] == "in_progress"


def test_end_series_keeps_habit_and_makes_future_corrections_independent(client):
    series = create_series(client, create_habit=True)
    habit = {"id": series["habit_id"]}
    task = get_task(client, series)
    path, saved = checkoff(client, habit)
    client.post(f'/recurring-templates/{series["id"]}/end').raise_for_status()
    assert client.get(f'/habits/definitions/{habit["id"]}').json()["linked_template_id"] is None
    assert cell(get_week(client), habit["id"])["state"] == "met"
    assert client.post(f'/habits/{-habit["id"]}/undo/{saved["undo_token"]}').status_code == 409
    client.delete(path).raise_for_status()
    assert client.get(f'/tasks/{task["id"]}').json()["status"] == "completed"
