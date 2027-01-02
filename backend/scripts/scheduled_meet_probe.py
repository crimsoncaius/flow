"""Read-only, primary-calendar probe for a controlled scheduled Meet call."""

import argparse
import base64
import getpass
import json
import re
import sys
import webbrowser
from datetime import UTC, datetime
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

import httpx

from app.services.google_calendar_source import normalize
from app.services.meet_records import EVENTS as EVENTS
from app.services.meet_records import FIELDS, EarlyConference, Unavailable, meet_code, nanos, read, sessions
from app.services.meet_records import NoMatch as NoMatch
from app.services.meet_records import candidate as candidate
from app.services.meet_records import neighbors as neighbors
from scripts.meet_attendance_probe import (
    sign_in,
    summarize,
)


def event_id(reference):
    """Decode a Calendar UI reference locally. Never send a supplied URL or calendar address."""
    if reference.startswith("https://"):
        url = urlsplit(reference)
        if url.netloc != "calendar.google.com":
            raise Unavailable("expected a Google Calendar event reference")
        token = parse_qs(url.query).get("eid", [""])[0] or url.path.partition("/eventedit/")[2].rstrip("/")
        if not re.fullmatch(r"[A-Za-z0-9_-]+={0,2}", token):
            raise Unavailable("unsupported Calendar link")
        decoded = base64.b64decode(token + "=" * (-len(token) % 4), altchars=b"-_", validate=True)
        reference, separator, _ = decoded.partition(b" ")
        if not separator:
            raise Unavailable("unsupported Calendar reference")
        reference = reference.decode("ascii")
    if not re.fullmatch(r"[a-zA-Z0-9_-]{5,1024}", reference):
        raise Unavailable("invalid event reference")
    return reference


def scheduled(client, key, now):
    raw = read(
        client,
        "calendar event",
        EVENTS + "/" + key,
        maxAttendees=1,
        fields=FIELDS + ",attendees(self,responseStatus)",
    )
    saved = normalize(raw, "primary")
    if raw["id"] != key or not saved["eligible"] or not meet_code(raw):
        raise Unavailable("no eligible structured Meet event")
    if nanos(saved["end"]) > now:
        raise Unavailable("wait for scheduled end")
    match = candidate(saved, raw, lambda a, b: neighbors(client, a, b), client, now)
    result = {"calendar_match": "single candidate"}
    try:
        result.update(summarize(sessions(client, *match)))
    except Unavailable as exc:
        result.update(status="unknown", reason=str(exc))
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", required=True, type=Path)
    args = parser.parse_args()
    try:
        if not sys.stdin.isatty():
            raise Unavailable("use an interactive terminal")
        key = event_id(getpass.getpass("Private primary Calendar event edit link or event ID: ").strip())
        token = sign_in(args.client, scheduled=True)
        with httpx.Client(
            headers={"Authorization": f"Bearer {token}"}, trust_env=False, timeout=15
        ) as client:
            result = scheduled(client, key, nanos(datetime.now(UTC).isoformat()))
    except EarlyConference as exc:
        result = {"status": "unknown", "reason": str(exc), **exc.diagnostics}
    except Unavailable as exc:
        result = {"status": "unknown", "reason": str(exc)}
    except (
        OSError,
        EOFError,
        httpx.HTTPError,
        webbrowser.Error,
        KeyError,
        TypeError,
        AttributeError,
        ValueError,
        OverflowError,
    ):
        result = {"status": "unknown", "reason": "invalid input, response or authorization failure"}
    print(json.dumps(result))
    return 0 if result["status"] == "matched connection" else 1


if __name__ == "__main__":
    raise SystemExit(main())
