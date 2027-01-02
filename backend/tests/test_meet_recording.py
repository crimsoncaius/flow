import datetime as dt
from urllib.parse import parse_qs, urlparse

import httpx
import pytest
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.routes import google_calendar as routes
from app.db.session import get_engine
from app.models.google_calendar import GoogleCalendarConnection
from app.models.time_block import BlockLane, TimeBlock
from app.services import google_calendar as calendar
from app.services import google_calendar_source as source
from tests.test_google_calendar_move import AUTH, CALENDAR, NOW, move_fixture  # noqa: F401

END = NOW + dt.timedelta(days=2)


def enable(client, monkeypatch, grant=True):
    scopes = [*source.SCOPES, source.MOVE_SCOPE] + (source.MEET_SCOPES if grant else [])
    monkeypatch.setattr(
        source,
        "token",
        lambda *_args, **_kwargs: dict(access_token="fake", refresh_token="fake", scope=" ".join(scopes)),
    )
    monkeypatch.setattr(source.GoogleReader, "calendars", lambda self: [{"id": CALENDAR, "primary": True}])
    query = parse_qs(
        urlparse(client.post("/google-calendar/connect?meet=true", headers=AUTH).json()["url"]).query
    )
    assert set(query["scope"][0].split()) == {*source.SCOPES, source.MOVE_SCOPE, *source.MEET_SCOPES}
    assert client.get(
        "/google-calendar/callback", params={"state": query["state"][0], "code": "synthetic"}
    ).is_success


def request(client, block, token=None):
    return client.post("/google-calendar/meet", headers=AUTH, json={"block_id": block, "preview": token})


def test_denial_keeps_connection(client, move_fixture, monkeypatch):
    enable(client, monkeypatch, False)
    assert request(client, move_fixture[0]).status_code == 409
    with Session(get_engine()) as db:
        conn = db.get(GoogleCalendarConnection, 1)
        assert conn.credentials == "test-token" and not conn.data.get("meet_enabled")


@pytest.fixture
def meeting(client, move_fixture, monkeypatch):
    enable(client, monkeypatch)
    monkeypatch.setattr(routes, "utc_now", lambda: END)
    block, _, remote, _ = move_fixture
    raw = remote["event"]
    raw["conferenceData"] = {
        "conferenceId": "abc-defg-hij",
        "conferenceSolution": {"key": {"type": "hangoutsMeet"}},
    }

    def span(a, b):
        return {"startTime": f"2030-01-02T10:{a:02}:00Z", "endTime": f"2030-01-02T10:{b:02}:00Z"}

    def respond(req):
        assert req.method == "GET"
        path = req.url.path
        if path.endswith("/events"):
            body = {"items": [raw]}
        elif "/events/" in path:
            body = raw
        elif path.endswith("/conferenceRecords"):
            body = {"conferenceRecords": [{"name": "conferenceRecords/test", **span(1, 58)}]}
        elif path.endswith("/participants"):
            body = {
                "participants": [
                    {"name": "conferenceRecords/test/participants/me", "signedinUser": {"user": "users/123"}}
                ]
            }
        elif path.endswith("/participantSessions"):
            body = {"participantSessions": [span(2, 11), span(9, 15), span(25, 35)]}
        else:
            assert path == "/v1/people/me"
            body = {"resourceName": "people/123"}
        return httpx.Response(200, json=body)

    def reader(*args):
        obj = source.GoogleReader("fake")
        obj.close()
        obj.client = httpx.Client(transport=httpx.MockTransport(respond))
        return obj

    monkeypatch.setattr(calendar, "reader", reader)
    return block


def actuals(db):
    return list(
        db.scalars(select(TimeBlock).where(TimeBlock.lane == BlockLane.actual).order_by(TimeBlock.start_at))
    )


def test_meet_confirmation(client, meeting):
    response = request(client, meeting)
    assert response.status_code == 200, response.text
    choices = response.json()["choices"]
    assert len(choices) == 2 and "users/" not in response.text and "abc-defg" not in response.text
    with Session(get_engine()) as db:
        assert not actuals(db)
    token = choices[0]["preview"]
    assert request(client, meeting, token + "bad").status_code == 409
    assert request(client, meeting, token).status_code == 200
    assert request(client, meeting, token).status_code == 409
    remaining = request(client, meeting).json()["choices"]
    assert len(remaining) == 1
    assert request(client, meeting, remaining[0]["preview"]).status_code == 200
    assert not request(client, meeting).json()["choices"]
    with Session(get_engine()) as db:
        rows = actuals(db)
        assert [(a.start_at.minute, a.end_at.minute) for a in rows] == [(2, 15), (25, 35)]
        assert all(a.planned_block_id == meeting for a in rows)


def test_meet_expiry(client, meeting, monkeypatch):
    token = request(client, meeting).json()["choices"][0]["preview"]
    monkeypatch.setattr(routes, "utc_now", lambda: END + dt.timedelta(minutes=6))
    assert request(client, meeting, token).status_code == 409


def test_running_and_partial_time_are_preserved(client, meeting):
    original = request(client, meeting).json()["choices"][0]["preview"]
    with Session(get_engine()) as db:
        plan = db.get(TimeBlock, meeting)
        start = dt.datetime(2030, 1, 2, 10, tzinfo=dt.UTC)
        for left, right in [(5, 8), (28, None)]:
            db.add(
                TimeBlock(
                    lane=BlockLane.actual,
                    task_type_id=plan.task_type_id,
                    name="Already tracked",
                    start_at=start.replace(minute=left),
                    end_at=start.replace(minute=right) if right else None,
                )
            )
        db.commit()
    assert request(client, meeting, original).status_code == 409
    choices = request(client, meeting).json()["choices"]
    assert len(choices) == 3
    assert request(client, meeting, choices[-1]["preview"]).is_success
    with Session(get_engine()) as db:
        assert [(r.start_at.minute, r.end_at.minute if r.end_at else None) for r in actuals(db)] == [
            (5, 8),
            (25, 28),
            (28, None),
        ]


def test_changed_plan_requires_new_review(client, meeting):
    token = request(client, meeting).json()["choices"][0]["preview"]
    with Session(get_engine()) as db:
        db.get(TimeBlock, meeting).note = "Revised"
        db.commit()
    assert request(client, meeting, token).status_code == 409
    with Session(get_engine()) as db:
        assert not actuals(db)


def test_disabling_meet_invalidates_preview_and_retains_moves(client, meeting):
    preview = request(client, meeting).json()["choices"][0]["preview"]
    query = parse_qs(
        urlparse(client.post("/google-calendar/connect?meet=false", headers=AUTH).json()["url"]).query
    )
    assert set(query["scope"][0].split()) == {*source.SCOPES, source.MOVE_SCOPE}
    assert client.get(
        "/google-calendar/callback", params={"state": query["state"][0], "code": "synthetic"}
    ).is_success
    assert request(client, meeting, preview).status_code == 409
    with Session(get_engine()) as db:
        data = db.get(GoogleCalendarConnection, 1).data
        assert data["moves_enabled"] and not data["meet_enabled"]
        assert not actuals(db)


def test_meet_keeps_linked_task_open(client, meeting):
    with Session(get_engine()) as db:
        type_id = db.get(TimeBlock, meeting).task_type_id
    response = client.post("/tasks", headers=AUTH, json={"title": "Follow up", "task_type_id": type_id})
    assert response.is_success, response.text
    task = response.json()
    with Session(get_engine()) as db:
        db.get(TimeBlock, meeting).task_id = task["id"]
        db.commit()
    token = request(client, meeting).json()["choices"][0]["preview"]
    assert request(client, meeting, token).is_success
    with Session(get_engine()) as db:
        from app.models.battle_plan import Task

        assert actuals(db)[0].task_id == task["id"]
        assert db.get(Task, task["id"]).completed_at is None
