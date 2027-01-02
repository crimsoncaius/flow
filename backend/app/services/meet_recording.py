"""On-demand personal Meet evidence for primary-calendar plans. No background collection."""

import datetime as dt
from zoneinfo import ZoneInfo

from app.models.activity import ActivityState
from app.models.time_block import TimeBlock
from app.schemas.time_block import RecordPlannedRequest
from app.services import google_calendar as calendar
from app.services import google_calendar_source as google
from app.services import meet_records as meet
from app.services import planned_intervals as plans
from app.services import planned_recording as recording

STALE = "The plan or recording changed. Review Meet times again."
MANUAL = "Couldn’t verify Meet times. Record manually if you attended."
ENABLE = "Enable Meet times in Google Calendar settings first."


def connection_ranges(client, saved, now):
    # Scope the lookup to the signed-in account's primary calendar.
    raw = meet.read(
        client,
        "event",
        google.API + google.event_path("primary", saved["event_id"]),
        fields=meet.FIELDS + ",attendees(self,responseStatus)",
        maxAttendees=1,
    )

    def window(start, end):
        events = meet.neighbors(client, start, end, limit_hours=24)
        return {(saved["calendar_id"], key): event for (_, key), event in events.items()}

    match = meet.candidate(saved, raw, window, client, meet.nanos(now.isoformat()))
    snapshot = meet.sessions(client, *match)
    merged = []
    for start, end in snapshot.intervals:
        if not snapshot.began <= start < end <= snapshot.finished:
            raise meet.Unavailable("session outside conference")
        if merged and start <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(merged[-1][1], end))
        else:
            merged.append((start, end))
    epoch = dt.datetime(1970, 1, 1, tzinfo=dt.UTC)
    return [
        (epoch + dt.timedelta(microseconds=(a + 999) // 1000), epoch + dt.timedelta(microseconds=b // 1000))
        for a, b in merged
    ]


def uncovered(db, start, end):
    for row in db.scalars(recording.overlapping_actuals(start, end)):
        if start < plans.utc(row.start_at):
            yield start, plans.utc(row.start_at)
        if row.end_at is None:
            return
        start = max(start, plans.utc(row.end_at))
    if start < end:
        yield start, end


def review(db, settings, now, block_id, preview):
    state = recording.lock(db) if preview is not None else db.get(ActivityState, 1)
    conn = calendar.connection(db)
    if not conn.credentials or not conn.data.get("meet_enabled"):
        raise ValueError(ENABLE)
    row = calendar.linked(db, block_id)
    primary = conn.data["account"]
    if not row or row.account != primary or primary not in conn.data.get("selected", []):
        raise ValueError(MANUAL)
    saved = row.data.get("copies", {}).get(primary)
    block = db.get(TimeBlock, block_id, with_for_update=preview is not None)
    zone = ZoneInfo(plans.zone_name(db, settings.app_timezone))
    start, end = plans.interval(block, zone.key)
    if (
        not saved
        or not saved.get("eligible")
        or end > now
        or (start.isoformat(), end.isoformat()) != (saved["start"], saved["end"])
    ):
        raise ValueError(MANUAL)
    guard = calendar.digest(
        [
            db.info.get("calendar_owner"),
            conn.credentials,
            state.cursor if state else 0,
            block_id,
            row.id,
            saved,
            block.task_id,
            block.task_type_id,
            block.name,
            block.note,
            zone.key,
        ]
    )
    if preview is not None:
        try:
            data = google.unseal(settings, preview)
            if data["meet"] != guard or dt.datetime.fromisoformat(data["expires"]) <= now:
                raise ValueError
            interval = tuple(dt.datetime.fromisoformat(data[key]) for key in ("start", "end"))
        except (KeyError, TypeError, ValueError) as exc:
            raise ValueError(STALE) from exc
        recording.record(db, block_id, settings, now, RecordPlannedRequest(), uncovered=interval)
        return {"message": "Recorded Meet time."}

    reader = calendar.reader(settings, conn)
    try:
        ranges = connection_ranges(reader.client, saved, now)
    finally:
        reader.close()
    choices = []
    for left, right in ranges:
        for a, b in uncovered(db, left, right):
            token = google.seal(
                settings,
                {
                    "meet": guard,
                    "start": a.isoformat(),
                    "end": b.isoformat(),
                    "expires": (now + dt.timedelta(minutes=5)).isoformat(),
                },
            )
            first, last = a.astimezone(zone), b.astimezone(zone)
            if first.date() == last.date() and first.utcoffset() == last.utcoffset():
                label = f"{first:%d %b %H:%M:%S} – {last:%H:%M:%S %Z}"
            else:
                label = f"{first:%d %b %H:%M:%S %Z} – {last:%d %b %H:%M:%S %Z}"
            choices.append({"label": label, "preview": token})
    return {
        "choices": choices,
        "message": (
            "Choose time you attended. Saved time is excluded. Recording keeps the Task open."
            if choices
            else "This time is already recorded."
        ),
    }
