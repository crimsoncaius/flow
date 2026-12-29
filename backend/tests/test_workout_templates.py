"""Templates are versioned snapshots. Only a workout owns performed sets and time."""

from uuid import uuid4

import pytest

from tests.test_workout_plugin import URL, change, configure, planner, read  # noqa: F401


def active(snapshot):
    return next(w for w in snapshot["workouts"].values() if w["status"] == "active")


def reject(client, action, *, status=409, headers=None, **fields):
    before = read(client)
    body = dict(operation_id=str(uuid4()), revision=before["revision"], action=action, **fields)
    result = client.post(URL, json=body, headers=headers)
    assert result.status_code == status, result.text
    after = read(client)
    assert after["revision"] == before["revision"]
    assert after["current"] == before["current"]
    assert after["templates"] == before["templates"]


@pytest.fixture
def plan(planner):  # noqa: F811
    configure(planner, enabled=True)
    workout = active(change(planner, "start", name="Morning Workout"))["id"]
    change(planner, "add", workout=workout, exercises=["bench", "row", "pullup", "curl"], notes="Seat 4")
    change(
        planner,
        "log",
        workout=workout,
        exercise="bench",
        sets=[
            dict(weight=40, reps=8, kind="warm-up"),
            dict(weight=155, unit="lb", reps=6, notes="Pause"),
            dict(weight=190, unit="lb", reps=6, done=False),
        ],
    )
    change(planner, "log", workout=workout, exercise="row", sets=[dict(weight=50, reps=10)])
    change(planner, "log", workout=workout, exercise="pullup", sets=[dict(reps=8)])
    before = change(planner, "finish", workout=workout)["workouts"][workout]
    change(planner, "save_template", workout=workout, name="Upper")
    saved = read(planner)
    (template,) = saved["templates"].values()
    linked = saved["workouts"][workout]
    assert linked["template_id"] == template["id"] and linked["template_version"] == 1
    assert linked["name"] == "Morning Workout" and linked["exercises"] == before["exercises"]
    assert linked["intervals"] == before["intervals"]
    assert [e["id"] for e in template["exercises"]] == ["bench", "row", "pullup"]
    for row in template["exercises"]:
        assert not row["notes"]
        for entry in row["sets"]:
            assert not entry["done"] and not entry["notes"] and not entry["id"] and not entry["completed"]
    return template


def start_fields(template):
    return dict(
        template_id=template["id"],
        template_version=template["version"],
        planned_ids=[str(uuid4()) for row in template["exercises"] for _ in row["sets"]],
    )


def test_start_replace_skip_update_repeat_and_save_a_copy(planner, plan):  # noqa: F811
    fields = start_fields(plan)
    started = active(change(planner, "start", **fields))
    assert started["name"] == "Upper"
    assert all(e["metrics"]["count"] == 0 and not e["records"] for e in started["exercises"])
    bench, row, pullup = started["exercises"]
    assert [s["id"] for e in started["exercises"] for s in e["sets"]] == fields["planned_ids"]
    warmup, work = bench["sets"]
    assert warmup["kind"] == "warm-up" and work["unit"] == "lb" and work["weight"] == "155"
    key = started["id"]
    change(
        planner,
        "edit",
        workout=key,
        exercise="bench",
        set_id=work["id"],
        expected_set=work,
        sets=[dict(weight=160, unit="lb", reps=6)],
    )
    reject(planner, "replace", workout=key, exercise="bench", replacement="squat")
    reject(planner, "replace", workout=key, exercise="row", replacement="pullup")
    change(planner, "replace", workout=key, exercise="row", replacement="squat")
    change(planner, "log", workout=key, exercise="squat", sets=[dict(weight=100, reps=5)])
    change(planner, "finish", workout=key)
    saved = read(planner)
    assert saved["templates"][plan["id"]] == plan
    bench, squat, skipped = saved["workouts"][key]["exercises"]
    assert bench["metrics"]["count"] == 1 and bench["sets"][0]["id"] == work["id"]
    assert bench["sets"][0]["weight"] == "160" and bench["sets"][0]["completed"]
    assert squat["id"] == "squat" and squat["metrics"]["count"] == 1
    assert skipped["id"] == "pullup" and skipped["sets"] == [] and skipped["metrics"]["count"] == 0
    repeat = active(change(planner, "start", repeat=key, performed_only=True))
    assert [e["id"] for e in repeat["exercises"]] == ["bench", "squat"]
    assert repeat["template_id"] == plan["id"] and repeat["name"] == "Upper"
    assert not any(e["sets"] for e in repeat["exercises"])
    change(planner, "finish", workout=repeat["id"])
    reject(planner, "save_template", workout=repeat["id"], name="Empty")
    update = dict(workout=key, template_id=plan["id"], template_version=1)
    change(planner, "save_template", **update)
    saved = read(planner)
    updated = saved["templates"][plan["id"]]
    assert updated["version"] == saved["workouts"][key]["template_version"] == 2
    assert [e["id"] for e in updated["exercises"]] == ["bench", "squat"]
    reject(planner, "save_template", **update)
    reject(planner, "start", **start_fields(plan))
    old = next(w for w in saved["workouts"].values() if w["name"] == "Morning Workout")
    reject(planner, "save_template", workout=old["id"], template_id=plan["id"], template_version=2)
    change(planner, "save_template", workout=key, name="Variation")
    copies = read(planner)["templates"]
    assert len(copies) == 2 and copies[plan["id"]] == updated


def test_stale_or_malformed_start_never_opens_an_activity(planner, plan):  # noqa: F811
    fields = start_fields(plan)
    reject(planner, "start", **(fields | dict(planned_ids=[])))
    reject(planner, "start", **(fields | dict(planned_ids=[str(uuid4())] * 4)))
    reject(planner, "start", **fields, repeat="another", status=422)
    reject(planner, "start", **fields, headers={"X-Timebox-Source": "mcp"}, status=403)
    assert "templates" not in planner.get(URL, headers={"X-Timebox-Source": "mcp"}).json()
    configure(planner, enabled=False)
    assert read(planner)["templates"] == {}
    configure(planner, enabled=True)
    assert read(planner)["templates"][plan["id"]] == plan


def test_custom_exercise_identity_survives_new_session_and_source_discard(planner):  # noqa: F811
    configure(planner, enabled=True)
    movement = dict(name="My hold", equipment="Ring", mode="seconds")
    change(planner, "create", custom=movement)
    change(planner, "create", custom=movement)
    a, b = [k for k, v in read(planner)["library"].items() if v["name"] == movement["name"]]
    key = active(change(planner, "start"))["id"]
    change(planner, "add", workout=key, exercises=[a, b])
    change(planner, "log", workout=key, exercise=b, sets=[dict(seconds=60)])
    change(planner, "finish", workout=key)
    saved = change(planner, "save_template", workout=key, name="Holds")
    (plan,) = saved["templates"].values()
    change(planner, "discard", workout=key)
    started = active(change(planner, "start", **start_fields(plan)))
    (exercise,) = started["exercises"]
    assert exercise["id"] == b
    assert exercise["sets"][0]["seconds"] == 60 and not exercise["sets"][0]["done"]


def test_finish_retains_independent_unfinished_sets(planner, plan):  # noqa: F811
    fields = start_fields(plan)
    started = active(change(planner, "start", **fields))
    assert started["planned_ids"] == fields["planned_ids"]
    key = started["id"]
    change(planner, "log", workout=key, exercise="bench", sets=[dict(weight=55, reps=5, done=False)])
    saved = change(planner, "finish", workout=key)["workouts"][key]
    assert "planned_ids" not in saved
    (bench,) = saved["exercises"][0]["sets"]
    assert bench["weight"] == "55" and not bench["done"]


@pytest.mark.parametrize("hour,daypart", [(3, "Morning"), (4, "Afternoon"), (10, "Evening"), (17, "Morning")])
def test_daypart_uses_reporting_zone(hour, daypart):
    from datetime import UTC, datetime

    from app.services.workouts import session_label

    assert session_label(datetime(2026, 1, 1, hour, tzinfo=UTC), "Asia/Singapore") == f"{daypart} Workout"
