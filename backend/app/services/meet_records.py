"""Read-only matching of one Calendar occurrence to a visible Meet conference."""

import re
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

import httpx

from app.services.google_calendar_source import API, normalize

MEET = "https://meet.googleapis.com/v2/"
SELF = "https://people.googleapis.com/v1/people/me"


class Unavailable(Exception):
    """Only fixed diagnostic messages, never Google response content."""


def instant(value):
    if not isinstance(value, str):
        raise Unavailable("missing timestamp")
    try:
        parsed = datetime.fromisoformat(value)
    except ValueError:
        raise Unavailable("invalid timestamp") from None
    if parsed.tzinfo is None:
        raise Unavailable("timestamp needs UTC offset")
    return parsed.astimezone(UTC)


def read(client, stage, url, **params):
    try:
        response = client.get(url, params=params)
        if response.status_code != 200:
            raise Unavailable(f"{stage}: HTTP {response.status_code}")
        body = response.json()
    except (httpx.HTTPError, ValueError):
        raise Unavailable(f"{stage}: transport or decoding failure") from None
    if not isinstance(body, dict):
        raise Unavailable(f"{stage}: invalid response")
    return body


def pages(client, parent, collection, fields, **params):
    seen = set()
    while True:
        body = read(
            client,
            collection,
            MEET + parent + collection,
            fields=f"nextPageToken,{collection}({fields})",
            **params,
        )
        yield from body.get(collection, [])
        token = body.get("nextPageToken")
        if not token:
            return
        if token in seen:
            raise Unavailable(f"{collection}: repeated page token")
        seen.add(token)
        params["pageToken"] = token


SECOND = 1_000_000_000


def nanos(value):
    """Keep the last three fractional digits that datetime would discard."""
    parsed = instant(value)
    fraction = re.search(r"\.(\d+)(?:Z|[+-]\d\d:\d\d)$", value)
    digits = fraction[1] if fraction else ""
    if len(digits) > 9:
        raise Unavailable("unsupported timestamp precision")
    seconds = (parsed.replace(microsecond=0) - datetime(1970, 1, 1, tzinfo=UTC)) // timedelta(seconds=1)
    return seconds * SECOND + parsed.microsecond * 1000 + int(digits.ljust(9, "0")[6:])


@dataclass(frozen=True, repr=False)
class Snapshot:
    record: str
    began: int
    finished: int
    intervals: tuple[tuple[int, int], ...]
    roster: tuple = ()


def self_identity(client, record):
    if not re.fullmatch(r"conferenceRecords/[\w-]+", record):
        raise Unavailable("invalid record name")

    # Test the documented interoperability without requesting names or email addresses.
    person = read(client, "identity", SELF, personFields="metadata", fields="resourceName")
    match = re.fullmatch(r"people/(\d+)", person.get("resourceName", ""))
    if not match:
        raise Unavailable("unresolved People identity")
    return "users/" + match[1]


def sessions(client, record, began, finished):
    me = self_identity(client, record)
    matches = [
        p["name"]
        for p in pages(client, record + "/", "participants", "name,signedinUser(user)")
        if p.get("signedinUser", {}).get("user") == me
    ]
    if len(matches) != 1:
        raise Unavailable("no unique signed-in identity match")
    return Snapshot(record, began, finished, session_intervals(client, record, matches[0]))


def session_intervals(client, record, target):
    if not re.fullmatch(re.escape(record) + r"/participants/[\w-]+", target):
        raise Unavailable("invalid participant name")
    intervals = []
    for session in pages(client, target + "/", "participantSessions", "startTime,endTime"):
        intervals.append((nanos(session.get("startTime")), nanos(session.get("endTime"))))
    if not intervals:
        raise Unavailable("no visible sessions")
    return tuple(sorted(intervals))


EVENTS = API + "/calendars/primary/events"
FIELDS = (
    "id,iCalUID,etag,status,transparency,start,end,originalStartTime,"
    "conferenceData(conferenceId,conferenceSolution(key(type)))"
)


def meet_code(event):
    data = event.get("conferenceData") or {}
    if data.get("conferenceSolution", {}).get("key", {}).get("type") != "hangoutsMeet":
        return None
    code = data.get("conferenceId") or ""
    return code if re.fullmatch("[a-z]{3}-[a-z]{4}-[a-z]{3}", code) else None


class NoMatch(Unavailable):
    """A fixed, sanitized reason for declining a proposed match."""


class EarlyConference(NoMatch):
    """Only relative durations may leave the failed match."""

    def __init__(self, start, end, scheduled_start, scheduled_end):
        super().__init__("conference began before scheduled start")
        self.diagnostics = {
            "conference_early_ms": (scheduled_start - start + 999_999) // 1_000_000,
            "conference_seconds": round((end - start) / SECOND),
            "scheduled_seconds": round((scheduled_end - scheduled_start) / SECOND),
            "scheduled_overlap_seconds": round((min(end, scheduled_end) - scheduled_start) / SECOND),
        }


def candidate(saved, event, load_window, client, now):
    """Require a complete, single-account set of expanded events and a code-filtered Meet read."""
    source = (saved["calendar_id"], saved["event_id"])
    if not event or event.get("id") != source[1]:
        raise NoMatch("source reference mismatch")
    current = normalize(event, source[0])
    # The import drops the code. A changed revision could mean a replaced link.
    if (
        not saved["etag"]
        or not current["eligible"]
        or any(saved[key] != current[key] for key in ("identity", "start", "end", "etag"))
    ):
        raise NoMatch("missing revision or changed source event")
    code = meet_code(event)
    if not code or nanos(current["end"]) > now:
        raise NoMatch("no usable code or scheduled end still pending")
    saw_record = False
    matches = set()
    for call in pages(
        client, "", "conferenceRecords", "name,startTime,endTime", filter=f'space.meeting_code = "{code}"'
    ):
        saw_record = True
        start = nanos(call["startTime"])
        if start >= nanos(current["end"]):
            continue
        end = nanos(call.get("endTime"))
        if end <= start or end > now:
            raise NoMatch("invalid or future conference end")
        if end > nanos(current["start"]):
            matches.add((call["name"], start, end))
    if not saw_record:
        raise NoMatch("Meet returned no visible records for the event code")
    if not matches:
        raise NoMatch("no visible conference overlaps the scheduled window")
    if len(matches) != 1:
        raise NoMatch("multiple overlapping conference records")
    record, start, end = matches.pop()
    if start < nanos(current["start"]):
        raise EarlyConference(start, end, nanos(current["start"]), nanos(current["end"]))
    occurrences = load_window(start, end)
    if source not in occurrences:
        raise NoMatch("source event missing from Calendar window")
    if occurrences[source].get("etag") != saved["etag"]:
        raise NoMatch("Calendar revision differs between reads")
    windows = set()
    for (calendar, _), raw in occurrences.items():
        row = normalize(raw, calendar)
        same = row["identity"] == current["identity"]
        if same and (
            meet_code(raw) != code
            or not row["eligible"]
            or (row["start"], row["end"]) != (current["start"], current["end"])
        ):
            raise NoMatch("inconsistent Calendar occurrence details")
        if meet_code(raw) == code and raw.get("status") != "cancelled":
            if not row["start"] or not row["end"] or row["start"] >= row["end"]:
                raise NoMatch("same-code event has no valid timed interval")
            windows.add((row["identity"], nanos(row["start"]), nanos(row["end"])))

    possible = {identity for identity, a, b in windows if start < b and end > a}
    if current["identity"] not in possible:
        raise NoMatch("source occurrence no longer matches the call")
    if len(possible) > 1:
        raise NoMatch("multiple Calendar occurrences overlap the call")
    return record, start, end


def neighbors(client, start, end, *, limit_hours=1):
    # Calendar list bounds have second precision. Round outwards, then compare exact times.
    if end - start > limit_hours * 3600 * SECOND:
        raise Unavailable("call exceeds lookup limit")
    params = dict(
        singleEvents="true",
        fields=f"nextPageToken,items({FIELDS})",
        timeMin=datetime.fromtimestamp(start // SECOND, UTC).isoformat(),
        timeMax=datetime.fromtimestamp(-(-end // SECOND), UTC).isoformat(),
    )
    rows = {}
    seen = set()
    while True:
        page = read(client, "calendar window", EVENTS, **params)
        for raw in page.get("items", []):
            key = ("primary", raw["id"])
            if key in rows and rows[key] != raw:
                raise Unavailable("conflicting calendar copies")
            rows[key] = raw
        token = page.get("nextPageToken")
        if not token:
            return rows
        if token in seen:
            raise Unavailable("calendar window incomplete")
        seen.add(token)
        params["pageToken"] = token
