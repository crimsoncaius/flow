import base64
import hashlib
import json
from threading import Thread
from urllib.parse import parse_qs, urlsplit

import httpx
import pytest

from scripts import meet_attendance_probe as spike

CALL = "conferenceRecords/test"
SELF = CALL + "/participants/self"
CODE = "abc-defg-hij"


def at(clock):
    return f"2027-01-01T{clock}:00Z"


def interval(start, end):
    return {"startTime": at(start), "endTime": at(end)}


@pytest.fixture
def replies():
    return {
        "conferenceRecords": {"conferenceRecords": [{"name": CALL, **interval("09:55", "11:10")}]},
        "me": {"resourceName": "people/123"},
        "participants": {
            "participants": [
                {"signedinUser": {"user": "users/456"}},
                {"anonymousUser": {}},
                {"phoneUser": {}},
            ],
            "nextPageToken": "more",
        },
        "participants:more": {"participants": [{"name": SELF, "signedinUser": {"user": "users/123"}}]},
        "participantSessions": {"participantSessions": [interval("10:45", "10:55")], "nextPageToken": "more"},
        "participantSessions:more": {
            "participantSessions": [
                interval("10:25", "10:35"),
                interval("10:05", "10:30"),
            ]
        },
    }


def run(replies, *, host_other=False, session_reads=None, recheck=False):
    def handle(request):
        assert request.method == "GET"
        url = request.url
        key = url.path.split("/")[-1]
        assert url.host == ("people.googleapis.com" if key == "me" else "meet.googleapis.com")
        if key == "conferenceRecords":
            assert url.params["filter"] == f'space.meeting_code = "{CODE}"'
        if key == "participantSessions":
            if session_reads is not None:
                session_reads.append(True)
            assert url.path == f"/v2/{OTHER if host_other else SELF}/participantSessions"
        assert "displayName" not in url.params["fields"]
        if "pageToken" in url.params:
            key += ":" + url.params["pageToken"]
        body = replies[key]
        if isinstance(body, int):
            return httpx.Response(body, text="sensitive error content")
        return httpx.Response(200, json=body)

    with httpx.Client(transport=httpx.MockTransport(handle)) as client:
        return spike.probe(
            client,
            CODE,
            *[spike.instant(at(t)) for t in ("10:00", "11:00", "12:00")],
            host_other=host_other,
            recheck=recheck,
        )


def test_rejoin_and_two_devices(replies):
    result = run(replies)
    assert result["session_union_seconds"] == 2400
    assert result["sessions"] == 3
    assert result["range_count"] == 2
    assert result["gap_seconds"] == 600
    assert "2027" not in json.dumps(result)
    assert "users/" not in json.dumps(result)


def test_solo_and_reused_code(replies):
    replies["participants"]["participants"] = []
    replies["conferenceRecords"]["conferenceRecords"].append(
        {"name": "conferenceRecords/other", **interval("09:00", "10:00")}
    )
    replies["participantSessions"] = {"participantSessions": [interval("09:56", "11:05")]}
    result = run(replies)
    assert result["session_union_seconds"] == 69 * 60


@pytest.mark.parametrize(
    ("key", "value", "reason"),
    [
        ("conferenceRecords", {}, "no visible call"),
        ("conferenceRecords", 403, "conferenceRecords: HTTP 403"),
        ("me", 401, "identity: HTTP 401"),
        ("me", {"resourceName": "people/999"}, "no unique"),
        ("participants:more", {}, "no unique"),
        ("participants:more", 403, "participants: HTTP 403"),
        ("participantSessions:more", 429, "participantSessions: HTTP 429"),
        ("participantSessions:more", {"nextPageToken": "more"}, "repeated page"),
        ("participantSessions", {}, "no visible sessions"),
        ("participantSessions", {"participantSessions": [{"startTime": at("10:02")}]}, "missing timestamp"),
    ],
)
def test_unknown(replies, key, value, reason):
    replies[key] = value
    with pytest.raises(spike.Unavailable, match=reason) as exc:
        run(replies)
    assert "sensitive" not in str(exc.value)


def test_ambiguous_on_later_page(replies):
    replies["conferenceRecords"]["nextPageToken"] = "more"
    replies["conferenceRecords:more"] = {
        "conferenceRecords": [{"name": "conferenceRecords/other", **interval("10:30", "11:00")}]
    }
    with pytest.raises(spike.Unavailable, match="multiple"):
        run(replies)


@pytest.mark.parametrize("mode", ["approved", "denied", "wrong-state"])
def test_loopback(tmp_path, monkeypatch, mode, capsys):
    path = tmp_path / "client.json"
    path.write_text(json.dumps({"installed": {"client_id": "fake", "client_secret": "fake"}}))
    query = {}
    responses = []

    def browser(url):
        query.update(parse_qs(urlsplit(url).query))
        assert query["access_type"] == ["online"]
        assert query["code_challenge_method"] == ["S256"]
        assert query["redirect_uri"][0].startswith("http://127.0.0.1:")
        state = "wrong" if mode == "wrong-state" else query["state"][0]
        params = {"error": "access_denied"} if mode == "denied" else {"code": "fake-code"}
        responses.append(
            httpx.get(query["redirect_uri"][0], params={"state": state, **params}, trust_env=False)
        )

    def launch(url):
        thread = Thread(target=browser, args=(url,))
        thread.start()
        threads.append(thread)
        return True

    def exchange(url, *, data, **kwargs):
        assert mode == "approved"
        assert url == "https://oauth2.googleapis.com/token"
        digest = hashlib.sha256(data["code_verifier"].encode()).digest()
        assert query["code_challenge"] == [base64.urlsafe_b64encode(digest).decode().rstrip("=")]
        assert data["code"] == "fake-code"
        return httpx.Response(200, json={"access_token": "fake-token"})

    threads = []
    monkeypatch.setattr(spike.webbrowser, "open", launch)
    monkeypatch.setattr(spike.httpx, "post", exchange)
    if mode == "approved":
        assert spike.sign_in(path) == "fake-token"
    else:
        with pytest.raises(spike.Unavailable):
            spike.sign_in(path)
    threads[0].join()
    assert responses[0].status_code == (200 if mode == "approved" else 400)
    assert capsys.readouterr() == ("", "")


def test_host_boundary_offsets(replies):
    replies["participantSessions"] = {
        "participantSessions": [
            {
                "startTime": "2027-01-01T17:54:59.999999999+08:00",
                "endTime": "2027-01-01T11:10:00.201001Z",
            }
        ]
    }
    result = run(replies)
    assert result["status"] == "unknown"
    assert result["start_before_ms"] == 1
    assert result["end_after_ms"] == 202
    assert result["session_union_seconds"] == result["conference_seconds"] == 4500
    assert "2027" not in json.dumps(result)


def test_invalid_durations(replies):
    replies["participantSessions"] = {
        "participantSessions": [interval("10:00", "10:00"), interval("10:10", "10:05")]
    }
    result = run(replies)
    assert result["status"] == "unknown"
    assert result["zero_duration"] == result["reversed"] == 1
    assert "session_union_seconds" not in result


def test_precision(replies):
    replies["participantSessions"] = {
        "participantSessions": [
            {
                "startTime": "2027-01-01T10:00:00.000000001Z",
                "endTime": "2027-01-01T10:00:00.000000002Z",
            }
        ]
    }
    assert run(replies)["lost_at_microsecond_precision"] == 1


def test_guest_pattern(replies):
    replies["participantSessions"] = {
        "participantSessions": [
            interval("10:00", "10:02"),
            {"startTime": "2027-01-01T10:02:35Z", "endTime": "2027-01-01T10:03:35Z"},
        ]
    }
    result = run(replies)
    assert result["status"] == "matched connection"
    assert (result["range_count"], result["session_union_seconds"], result["gap_seconds"]) == (2, 180, 35)


@pytest.mark.parametrize("changed", ["conference", "sessions", "neither", "record"])
def test_recheck(monkeypatch, changed):
    first = spike.Snapshot(CALL, 10, 10000, ((9, 9000),))
    second = spike.Snapshot(
        "different" if changed == "record" else CALL,
        9 if changed == "conference" else 10,
        10000,
        ((10 if changed == "sessions" else 9, 9000),),
    )
    snapshots = iter([first, second])
    monkeypatch.setattr(spike, "fetch", lambda *args: next(snapshots))
    monkeypatch.setattr(spike.time, "sleep", lambda seconds: None)
    result = spike.probe(None, None, None, None, None, recheck=True)
    assert result["first"]["status"] == "unknown"
    assert CALL not in json.dumps(result)
    if changed == "record":
        assert result["reason"] == "different conference on recheck"
        return
    assert result["conference_times_changed"] == (changed == "conference")
    assert result["session_times_changed"] == (changed == "sessions")
    assert (result["status"] == "matched connection") == (changed != "neither")


def test_continuous_host_with_early_join(replies):
    # Synthetic times reproduce the rounded observations without assuming identical ends.
    replies["conferenceRecords"]["conferenceRecords"][0].update(
        startTime="2027-01-01T10:00:00Z", endTime="2027-01-01T10:03:50Z"
    )
    replies["participantSessions"] = {
        "participantSessions": [
            {"startTime": "2027-01-01T09:59:59.584Z", "endTime": "2027-01-01T10:03:49.900Z"}
        ]
    }
    result = run(replies)
    assert result["status"] == "unknown"
    assert result["reason"] == "session outside conference"
    assert result["connection_overlaps_conference"]
    assert result["start_before_ms"] == result["outside_ms"] == 416
    assert result["end_after_ms"] == result["gap_seconds"] == 0
    assert result["sessions"] == result["range_count"] == 1
    assert result["conference_seconds"] == result["session_union_seconds"] == result["overlap_seconds"] == 230


def test_disjoint_session_is_not_connection_evidence(replies):
    replies["participantSessions"] = {"participantSessions": [interval("09:00", "09:01")]}
    result = run(replies)
    assert result["status"] == "unknown"
    assert not result["connection_overlaps_conference"]
    assert result["overlap_seconds"] == 0
    assert result["outside_ms"] == 60_000


def test_overlap_counts_simultaneous_devices_once():
    second = spike.SECOND
    snapshot = spike.Snapshot(
        CALL, second, 6 * second, ((0, 3 * second), (second, 4 * second), (5 * second, 7 * second))
    )
    result = spike.summarize(snapshot)
    assert result["session_union_seconds"] == 6
    assert result["overlap_seconds"] == 4
    assert result["outside_ms"] == 2000
    assert result["gap_seconds"] == 1


OTHER = CALL + "/participants/other"


@pytest.fixture
def pair(replies):
    replies["participants"]["participants"] = [{"name": OTHER, "signedinUser": {"user": "users/456"}}]
    replies["participantSessions"] = {
        "participantSessions": [
            interval("10:00", "10:02"),
            {"startTime": "2027-01-01T10:02:35Z", "endTime": "2027-01-01T10:03:35Z"},
        ]
    }
    return replies


def test_host_other_only_relative_diagnostics(pair, monkeypatch):
    pair["participants:more"]["participants"].extend(pair["participants"]["participants"])
    monkeypatch.setattr(spike.time, "sleep", lambda _: None)
    result = run(pair, host_other=True, recheck=True)
    assert result["status"] == "other sessions visible"
    assert result["range_seconds"] == [120, 60]
    assert result["gaps_seconds"] == [35]
    assert result["session_union_seconds"] == 180
    assert result["first"]["range_count"] == 2
    assert not result["session_times_changed"]
    for private in (CALL, "users/", "2027", CODE, "people/"):
        assert private not in json.dumps(result)


@pytest.mark.parametrize(
    "problem",
    [
        "solo",
        "third",
        "anonymous",
        "phone",
        "missing_self",
        "same_resource",
        "duplicate_identity",
        "wrong_call",
        "denied_page",
    ],
)
def test_host_other_refuses_ambiguous_roster_before_sessions(pair, problem):
    first = pair["participants"]["participants"]
    last = pair["participants:more"]["participants"]
    if problem == "solo":
        first.clear()
    elif problem == "third":
        last.append({"name": OTHER + "2", "signedinUser": {"user": "users/789"}})
    elif problem in ("anonymous", "phone"):
        last.append({"name": OTHER + "2", problem + "User": {}})
    elif problem == "missing_self":
        pair["me"]["resourceName"] = "people/999"
    elif problem == "same_resource":
        first[0]["name"] = SELF
    elif problem == "duplicate_identity":
        last.append({"name": OTHER + "2", "signedinUser": {"user": "users/456"}})
    elif problem == "wrong_call":
        first[0]["name"] = "conferenceRecords/different/participants/other"
    else:
        pair["participants:more"] = 403
    reads = []
    with pytest.raises(spike.Unavailable, match="roster|HTTP 403"):
        run(pair, host_other=True, session_reads=reads)
    assert not reads


def test_host_other_recheck_refuses_changed_pair(pair, monkeypatch):
    def swap(_):
        pair["participants"]["participants"][0]["signedinUser"]["user"] = "users/789"

    monkeypatch.setattr(spike.time, "sleep", swap)
    reads = []
    with pytest.raises(spike.Unavailable, match="same call and pair"):
        run(pair, host_other=True, session_reads=reads, recheck=True)
    assert len(reads) == 1


def test_host_visibility_rounds_union_independently_of_ranges():
    # Synthetic relative durations demonstrate rounding, not reconstructed live values.
    ms = spike.SECOND // 1000
    first = 120_600 * ms
    second_start = first + 34 * spike.SECOND
    snapshot = spike.Snapshot(
        CALL, 0, 230 * spike.SECOND, ((0, first), (second_start, second_start + 60_600 * ms)), (SELF, OTHER)
    )
    result = spike.summarize(snapshot)
    assert result["status"] == "other sessions visible"
    assert result["sessions"] == result["range_count"] == 2
    assert result["range_seconds"] == [121, 61]
    assert result["session_union_seconds"] == result["overlap_seconds"] == 181
    assert result["gaps_seconds"] == [34]
    assert result["outside_ms"] == 0
