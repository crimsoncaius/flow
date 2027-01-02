"""Offline #307 experiment. All events, calendars and Meet responses are synthetic."""

import base64
import json

import httpx
import pytest

from app.services.google_calendar_source import normalize
from scripts.meet_attendance_probe import Unavailable, nanos
from scripts.scheduled_meet_probe import (
    EVENTS,
    EarlyConference,
    NoMatch,
    candidate,
    event_id,
    neighbors,
    scheduled,
)


def stamp(clock):
    return f"2027-01-01T{clock}:00Z"


def event(uid="series", start="10:00", end="11:00"):
    return {
        "id": uid + start.replace(":", ""),
        "iCalUID": uid,
        "etag": "original",
        "start": {"dateTime": stamp(start)},
        "end": {"dateTime": stamp(end)},
        "originalStartTime": {"dateTime": stamp(start)},
        "conferenceData": {
            "conferenceSolution": {"key": {"type": "hangoutsMeet"}},
            "conferenceId": "abc-defg-hij",
        },
    }


def call(start="10:03", end="10:50", name="one"):
    return {"name": "conferenceRecords/" + name, "startTime": stamp(start), "endTime": stamp(end)}


def run(*others, target=None, calls=None, saved=None, fail_page=False):
    target = event() if target is None else target
    saved = saved or normalize(target, "primary")
    occurrences = {("primary", target["id"]): target}
    occurrences.update({(str(i), e["id"]): e for i, e in enumerate(others)})
    records = [call()] if calls is None else calls

    def respond(request):
        assert request.method == "GET"
        assert request.url.path == "/v2/conferenceRecords"
        assert request.url.params["filter"] == 'space.meeting_code = "abc-defg-hij"'
        if "pageToken" in request.url.params:
            if fail_page:
                return httpx.Response(403)
            return httpx.Response(200, json={"conferenceRecords": records[1:]})
        return httpx.Response(200, json={"conferenceRecords": records[:1], "nextPageToken": "more"})

    with httpx.Client(transport=httpx.MockTransport(respond)) as client:
        try:
            return candidate(saved, target, lambda *_: occurrences, client, nanos(stamp("14:00")))[0]
        except NoMatch:
            return None


def test_structured_provider_and_code_are_dropped_by_import():
    raw = event()
    assert "conferenceData" not in normalize(raw, "primary")
    assert run() == "conferenceRecords/one"
    raw["conferenceData"]["conferenceSolution"]["key"]["type"] = "addOn"
    assert run(target=raw) is None
    del raw["conferenceData"]
    raw["summary"] = "abc-defg-hij"
    assert run(target=raw) is None


def test_copies_and_recurring_occurrences():
    copy = event()
    copy["id"] = "copy"
    copy["start"]["dateTime"] = "2027-01-01T18:00:00+08:00"
    later = event("series", "11:00", "12:00")
    assert run(copy, later, calls=[call("11:00", "11:45", "two"), call()]) == "conferenceRecords/one"
    assert run(copy, later, calls=[call("10:55", "11:10")]) is None


@pytest.mark.parametrize("change", ["cancelled", "moved", "revision", "missing", "declined", "all_day"])
def test_unavailable_or_changed_source(change):
    raw = event()
    saved = normalize(raw, "primary")
    if change == "cancelled":
        raw["status"] = "cancelled"
    elif change == "moved":
        raw["start"]["dateTime"] = stamp("10:01")
    elif change == "revision":
        raw["etag"] = "new"
        raw["conferenceData"]["conferenceId"] = "xyz-abcd-efg"
    elif change == "missing":
        raw["id"] = "replacement"
    elif change == "declined":
        raw["attendees"] = [{"self": True, "responseStatus": "declined"}]
    else:
        raw["start"] = {"date": "2027-01-01"}
    assert run(target=raw, saved=saved) is None


def test_conflicting_copy_or_distinct_occurrence():
    copy = event()
    copy["conferenceData"]["conferenceId"] = "xyz-abcd-efg"
    assert run(copy) is None
    assert run(event("other")) is None
    other = event("other")
    other["conferenceData"]["conferenceId"] = "xyz-abcd-efg"
    assert run(other) == "conferenceRecords/one"


@pytest.mark.parametrize(
    "calls",
    [
        [],
        [call("09:00", "10:00")],
        [call("11:00", "12:00")],
        [call(), call("10:55", "11:02", "restart")],
        [call("10:05", "10:04")],
        [call("10:00", "15:00")],
    ],
)
def test_no_unique_finished_call(calls):
    assert run(calls=calls) is None


def test_incomplete_evidence():
    with pytest.raises(Unavailable, match="HTTP 403"):
        run(fail_page=True)
    active = call()
    del active["endTime"]
    with pytest.raises(Unavailable, match="missing timestamp"):
        run(calls=[active])


def test_reject_previous_overrun_even_if_previous_event_is_missing():
    # A prior appointment ran late. Without its event, the next plan looks unique.
    overrun = call("09:10", "10:01")
    assert run(calls=[overrun]) is None
    assert run(event("prior", "09:00", "10:00"), calls=[overrun]) is None


def test_conservative_start_rule():
    assert run(calls=[call("09:59", "10:50")]) is None
    assert run(calls=[call("10:00", "11:02")]) == "conferenceRecords/one"


def test_standalone_without_recurrence_fields():
    raw = event()
    del raw["originalStartTime"]
    assert run(target=raw) == "conferenceRecords/one"


def test_private_reference():
    encoded = base64.urlsafe_b64encode(b"test123 synthetic@example.invalid").decode().rstrip("=")
    assert event_id("https://calendar.google.com/calendar/u/0/r/eventedit/" + encoded) == "test123"
    assert event_id("https://calendar.google.com/calendar/event?eid=" + encoded) == "test123"
    assert event_id("test123") == "test123"


@pytest.mark.parametrize(
    "value", ["https://example.invalid/eventedit/test123", "../path", "https://calendar.google.com/calendar/"]
)
def test_reject_untrusted_reference(value):
    with pytest.raises(Unavailable):
        event_id(value)


def scheduled_run(mode):
    raw = event()
    if mode == "no_revision":
        raw.pop("etag")
    key = raw["id"]

    def respond(request):
        url = request.url
        fields = url.params["fields"]
        assert request.method == "GET"
        assert all(
            word not in fields for word in ["summary", "description", "displayName", "email", "location"]
        )
        if str(url).split("?")[0] == EVENTS + "/" + key:
            assert url.params["maxAttendees"] == "1"
            return httpx.Response(200, json=raw)
        if str(url).split("?")[0] == EVENTS:
            assert url.params["singleEvents"] == "true"
            assert "attendees" not in fields
            assert url.params["timeMin"] == stamp("10:03").replace("Z", "+00:00")
            assert url.params["timeMax"] == stamp("10:50").replace("Z", "+00:00")
            if mode == "missing_source":
                return httpx.Response(200, json={"items": []})
            if "pageToken" not in url.params:
                return httpx.Response(
                    200,
                    json={
                        "items": [dict(raw, etag="changed") if mode == "changed" else raw],
                        "nextPageToken": "more",
                    },
                )
            if mode == "denied":
                return httpx.Response(403, text="do not print")
            if mode == "loop":
                return httpx.Response(200, json={"nextPageToken": "more"})
            return httpx.Response(200, json={"items": [event("other")] if mode == "conflict" else []})
        if url.path == "/v2/conferenceRecords":
            assert url.params["filter"] == 'space.meeting_code = "abc-defg-hij"'
            records = {
                "empty": [],
                "late": [call("11:01", "11:30")],
                "early": [call("09:59", "10:30")],
                "invalid": [call("10:05", "10:03")],
                "restart": [call(), call("10:51", "10:55", "two")],
            }.get(mode, [call()])
            return httpx.Response(200, json={"conferenceRecords": records})
        assert mode in ("success", "absent"), "should stop before participant lookup"
        if url.path == "/v1/people/me":
            return httpx.Response(200, json={"resourceName": "people/123"})
        if url.path.endswith("/participants"):
            rows = [
                {"name": "conferenceRecords/one/participants/other", "signedinUser": {"user": "users/456"}}
            ]
            if mode == "success":
                rows.append(
                    {"name": "conferenceRecords/one/participants/self", "signedinUser": {"user": "users/123"}}
                )
            return httpx.Response(200, json={"participants": rows})
        assert url.path == "/v2/conferenceRecords/one/participants/self/participantSessions"
        return httpx.Response(
            200,
            json={
                "participantSessions": [
                    {"startTime": stamp("10:05"), "endTime": stamp("10:10")},
                    {"startTime": stamp("10:11"), "endTime": stamp("10:13")},
                ]
            },
        )

    with httpx.Client(transport=httpx.MockTransport(respond)) as client:
        return scheduled(client, key, nanos(stamp("14:00")))


def test_scheduled_self_only():
    result = scheduled_run("success")
    assert result["calendar_match"] == "single candidate"
    assert result["status"] == "matched connection"
    assert (result["session_union_seconds"], result["gap_seconds"]) == (420, 60)
    assert all(
        word not in json.dumps(result)
        for word in ["2027", "users/", "participants/", "abc-defg-hij", "series", "conferenceRecords/"]
    )


def test_calendar_match_separate_from_self_presence():
    result = scheduled_run("absent")
    assert result["calendar_match"] == "single candidate"
    assert result["status"] == "unknown"
    assert "sessions" not in result


@pytest.mark.parametrize("mode", ["conflict", "denied", "loop", "changed"])
def test_window_rejected_before_sessions(mode):
    with pytest.raises(Unavailable) as exc:
        scheduled_run(mode)
    assert "do not print" not in str(exc.value)


def test_bound_scan():
    with pytest.raises(Unavailable, match="limit"):
        neighbors(None, nanos(stamp("10:00")), nanos(stamp("11:01")))


@pytest.mark.parametrize(
    ("mode", "reason"),
    [
        ("no_revision", "missing revision or changed source event"),
        ("empty", "Meet returned no visible records for the event code"),
        ("late", "no visible conference overlaps the scheduled window"),
        ("early", "conference began before scheduled start"),
        ("invalid", "invalid or future conference end"),
        ("restart", "multiple overlapping conference records"),
        ("missing_source", "source event missing from Calendar window"),
        ("changed", "Calendar revision differs between reads"),
        ("conflict", "multiple Calendar occurrences overlap the call"),
    ],
)
def test_sanitized_rejection_before_participant_lookup(mode, reason):
    with pytest.raises(NoMatch) as exc:
        scheduled_run(mode)
    assert str(exc.value) == reason


@pytest.mark.parametrize("recurring", [True, False])
@pytest.mark.parametrize("zone", ["offset", "named"])
def test_revised_slot_compares_current_start_in_utc(recurring, zone):
    raw = event(start="09:00", end="09:05")
    if not recurring:
        raw.pop("originalStartTime")
    raw["start"] = (
        {"dateTime": "2027-01-01T18:00:00+08:00"}
        if zone == "offset"
        else {"dateTime": "2027-01-01T18:00:00", "timeZone": "Asia/Singapore"}
    )
    raw["end"] = {"dateTime": stamp("10:05")}
    on_time = dict(call(end="10:04"), startTime="2027-01-01T10:00:16Z")
    assert run(target=raw, calls=[on_time]) == "conferenceRecords/one"
    assert run(target=raw, calls=[call("09:00", "09:05", "old"), on_time]) == "conferenceRecords/one"
    assert run(target=raw, calls=[call("09:59", "10:04")]) is None


def test_early_conference_reports_only_relative_durations():
    with pytest.raises(EarlyConference) as exc:
        scheduled_run("early")
    assert exc.value.diagnostics == {
        "conference_early_ms": 60_000,
        "conference_seconds": 1860,
        "scheduled_seconds": 3600,
        "scheduled_overlap_seconds": 1800,
    }


def test_submillisecond_early_call_still_rejected():
    early = dict(call(), startTime="2027-01-01T09:59:59.999999999Z")
    assert run(calls=[early]) is None
