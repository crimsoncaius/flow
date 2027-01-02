"""Read-only Google Meet spike for a single synthetic call. No Flowbox credentials or database."""

import argparse
import base64
import getpass
import hashlib
import json
import re
import secrets
import sys
import time
import webbrowser
from datetime import UTC, datetime
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlencode, urlsplit

import httpx

from app.services.meet_records import SECOND as SECOND
from app.services.meet_records import Snapshot as Snapshot
from app.services.meet_records import Unavailable as Unavailable
from app.services.meet_records import instant as instant
from app.services.meet_records import nanos, pages, self_identity, session_intervals, sessions


def validate(code, start, end, now):
    if not re.fullmatch("[a-z]{3}-[a-z]{4}-[a-z]{3}", code) or not start < end <= now:
        raise Unavailable("supply a valid test code and closed past window")


def fetch(client, code, start, end, now, host_other=False, previous=None):
    validate(code, start, end, now)
    calls = []
    for call in pages(
        client, "", "conferenceRecords", "name,startTime,endTime", filter=f'space.meeting_code = "{code}"'
    ):
        began = instant(call["startTime"])
        if began >= end:
            continue
        finished = instant(call.get("endTime"))
        if finished <= began or finished > now:
            raise Unavailable("invalid conference times")
        if finished > start:
            calls.append((call["name"], nanos(call["startTime"]), nanos(call["endTime"])))
    if len(calls) != 1:
        raise Unavailable("no visible call" if not calls else "multiple overlapping calls")
    if not host_other:
        return sessions(client, *calls[0])
    record, began, finished = calls[0]
    me = self_identity(client, record)
    roster = {}
    refusal = "cannot establish a unique two-person roster"
    for participant in pages(client, record + "/", "participants", "name,signedinUser(user)"):
        user = participant.get("signedinUser", {}).get("user")
        name = participant.get("name", "")
        if not re.fullmatch(r"users/[\w-]+", user or "") or not re.fullmatch(
            re.escape(record) + r"/participants/[\w-]+", name
        ):
            raise Unavailable(refusal)
        if roster.setdefault(user, name) != name or len(roster) > 2:
            raise Unavailable(refusal)
    if me not in roster or len(roster) != 2 or len(set(roster.values())) != 2:
        raise Unavailable(refusal)
    other = next(user for user in roster if user != me)
    pair = (me, roster[me], other, roster[other])
    if previous and (previous.record != record or previous.roster != pair):
        raise Unavailable("recheck could not verify the same call and pair")
    return Snapshot(record, began, finished, session_intervals(client, record, roster[other]), pair)


def summarize(snapshot):
    intervals = snapshot.intervals
    early = max(0, snapshot.began - intervals[0][0])
    late = max(0, max(left for _, left in intervals) - snapshot.finished)
    invalid = sum(left <= joined for joined, left in intervals)
    result = {
        "status": "unknown",
        "sessions": len(intervals),
        "conference_seconds": round((snapshot.finished - snapshot.began) / SECOND),
        "start_before_ms": (early + 999999) // 1000000,
        "end_after_ms": (late + 999999) // 1000000,
        "zero_duration": sum(left == joined for joined, left in intervals),
        "reversed": sum(left < joined for joined, left in intervals),
        "lost_at_microsecond_precision": sum(a < b and a // 1000 == b // 1000 for a, b in intervals),
    }
    if invalid:
        return {**result, "reason": "nonpositive session duration"}
    merged = []
    for joined, left in intervals:
        if merged and joined <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(merged[-1][1], left))
        else:
            merged.append((joined, left))
    total = sum(b - a for a, b in merged)
    # Measure the intersection separately. Never silently adjust the observed sessions.
    overlap = sum(max(0, min(b, snapshot.finished) - max(a, snapshot.began)) for a, b in merged)
    result.update(
        connection_overlaps_conference=overlap > 0,
        overlap_seconds=round(overlap / SECOND),
        outside_ms=(total - overlap + 999_999) // 1_000_000,
        range_count=len(merged),
        gap_seconds=round((merged[-1][1] - merged[0][0] - total) / SECOND),
        session_union_seconds=round(total / SECOND),
    )
    if snapshot.roster:
        # Report relative lengths only, never the participant or wall-clock endpoints.
        result["range_seconds"] = [round((b - a) / SECOND) for a, b in merged]
        result["gaps_seconds"] = [
            round((b[0] - a[1]) / SECOND) for a, b in zip(merged, merged[1:], strict=False)
        ]
    if early or late:
        return {**result, "reason": "session outside conference"}
    return {**result, "status": "other sessions visible" if snapshot.roster else "matched connection"}


def probe(client, code, start, end, now, *, recheck=False, host_other=False):
    first = fetch(client, code, start, end, now, host_other)
    summary = summarize(first)
    if not recheck:
        return summary
    time.sleep(60)
    try:
        second = fetch(client, code, start, end, datetime.now(UTC), host_other, first)
    except Unavailable as exc:
        if host_other:
            raise
        return {"status": "unknown", "first": summary, "reason": f"recheck: {exc}"}
    if first.record != second.record:
        return {"status": "unknown", "first": summary, "reason": "different conference on recheck"}
    return {
        **summarize(second),
        "first": summary,
        "conference_times_changed": (first.began, first.finished) != (second.began, second.finished),
        "session_times_changed": first.intervals != second.intervals,
    }


def sign_in(path, *, scheduled=False):
    """Desktop OAuth with a one-use loopback listener. Never persist credentials."""
    try:
        config = json.loads(path.read_text())["installed"]
        client_id, secret = config["client_id"], config["client_secret"]
    except (KeyError, OSError, ValueError, TypeError):
        raise Unavailable("expected a Google Desktop OAuth client JSON file") from None
    state = secrets.token_urlsafe(32)
    verifier = secrets.token_urlsafe(64)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
    code = None

    class Callback(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass  # The request URL contains a short-lived authorization code.

        def do_GET(self):
            nonlocal code
            url = urlsplit(self.path)
            params = parse_qs(url.query)
            if url.path == "/" and params.get("state") == [state] and "error" not in params:
                code = params.get("code", [None])[0]
            self.send_response(200 if code else 400)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(b"Return to your terminal for the result. You can close this tab.")

    with HTTPServer(("127.0.0.1", 0), Callback) as server:
        server.timeout = 180
        redirect = f"http://127.0.0.1:{server.server_port}/"
        query = urlencode(
            dict(
                client_id=client_id,
                redirect_uri=redirect,
                response_type="code",
                scope="https://www.googleapis.com/auth/meetings.space.readonly https://www.googleapis.com/auth/userinfo.profile"
                + (" https://www.googleapis.com/auth/calendar.events.readonly" if scheduled else ""),
                access_type="online",
                prompt="select_account consent",
                state=state,
                code_challenge=challenge,
                code_challenge_method="S256",
            )
        )
        if not webbrowser.open("https://accounts.google.com/o/oauth2/v2/auth?" + query):
            raise Unavailable("could not open browser")
        server.handle_request()
    if not code:
        raise Unavailable("consent denied, invalid callback or timeout")
    response = httpx.post(
        "https://oauth2.googleapis.com/token",
        trust_env=False,
        timeout=15,
        data=dict(
            client_id=client_id,
            client_secret=secret,
            code=code,
            code_verifier=verifier,
            grant_type="authorization_code",
            redirect_uri=redirect,
        ),
    )
    if response.status_code != 200:
        raise Unavailable(f"authorization: HTTP {response.status_code}")
    return response.json()["access_token"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", type=Path, required=True, help="local Desktop OAuth client JSON")
    parser.add_argument("--recheck", action="store_true", help="compare a second read after 60 seconds")
    parser.add_argument(
        "--host-other",
        action="store_true",
        help="select the host account to test visibility of the sole other participant in a controlled two-person call",
    )
    args = parser.parse_args()
    try:
        if not sys.stdin.isatty():
            raise Unavailable("use an interactive terminal for private input")
        code = getpass.getpass("Controlled test meeting code (xxx-xxxx-xxx): ").strip()
        start = instant(getpass.getpass("Test window start (ISO with offset): ").strip())
        end = instant(getpass.getpass("Test window end (ISO with offset): ").strip())
        now = datetime.now(UTC)
        validate(code, start, end, now)
        token = sign_in(args.client)
        with httpx.Client(
            headers={"Authorization": f"Bearer {token}"}, timeout=15, trust_env=False
        ) as client:
            result = probe(client, code, start, end, now, recheck=args.recheck, host_other=args.host_other)
    except Unavailable as exc:
        result = {"status": "unknown", "reason": str(exc)}
    except (OSError, EOFError, httpx.HTTPError, webbrowser.Error):
        result = {"status": "unknown", "reason": "input or authentication failed"}
    except (KeyError, TypeError, AttributeError, ValueError, OverflowError):
        result = {"status": "unknown", "reason": "invalid response or input"}
    print(json.dumps(result))
    return 0 if result["status"] in {"matched connection", "other sessions visible"} else 1


if __name__ == "__main__":
    raise SystemExit(main())
