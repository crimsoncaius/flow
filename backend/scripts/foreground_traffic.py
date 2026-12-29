"""Optional request accounting for the disposable Dev server only."""

import json
from contextvars import ContextVar
from time import time

from sqlalchemy import Engine, event
from starlette.datastructures import Headers
from starlette.types import ASGIApp, Receive, Scope, Send


def measure(app: ASGIApp, engine: Engine) -> ASGIApp:
    # FastAPI copies the request context into its synchronous workers. Mutate
    # the same counter there, keeping overlapping long polls independent.
    current: ContextVar[dict | None] = ContextVar("traffic", default=None)

    @event.listens_for(engine, "before_cursor_execute")
    def count_sql(*args):
        row = current.get()
        if row is not None:
            row["sql"] += 1

    async def measured(scope: Scope, receive: Receive, send: Send):
        if scope["type"] != "http":
            return await app(scope, receive, send)
        agent = Headers(scope=scope).get("user-agent", "").partition("/")[0]
        client = {"Mozilla": "web", "Timebox": "ios", "okhttp": "android"}.get(agent, "other")
        row = dict(client=client, sql=0, size=0, status=0)
        token = current.set(row)

        async def relay(message):
            if message["type"] == "http.response.start":
                row["status"] = message["status"]
            elif message["type"] == "http.response.body":
                row["size"] += len(message.get("body", b""))
            await send(message)

        try:
            await app(scope, receive, relay)
        finally:
            current.reset(token)
            # Never print raw URLs, identifiers, headers or payloads.
            row["path"] = getattr(scope.get("route"), "path", "unmatched")
            row["end"] = time()
            print(json.dumps(row), flush=True)

    return measured
