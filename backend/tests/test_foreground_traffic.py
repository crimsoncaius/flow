import json
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier

from fastapi import FastAPI
from fastapi.testclient import TestClient
from sqlalchemy import create_engine

from scripts.foreground_traffic import measure


def test_overlapping_reads_count_only_their_own_sql_and_log_no_private_values(capsys):
    app = FastAPI()
    engine = create_engine("sqlite://")
    app.add_middleware(measure, engine=engine)
    overlap = Barrier(2)

    @app.get("/tasks/{name}")
    def read(name: str):
        with engine.connect() as db:
            db.exec_driver_sql("SELECT 1")
            overlap.wait(timeout=5)
            if name == "private":
                db.exec_driver_sql("SELECT 2")
        return name

    with TestClient(app) as client, ThreadPoolExecutor(2) as pool:
        responses = list(pool.map(client.get, ["/tasks/private?token=secret", "/tasks/other"]))
    output = capsys.readouterr().out
    assert "private" not in output and "secret" not in output
    rows = sorted(map(json.loads, output.splitlines()), key=lambda row: row["sql"], reverse=True)
    assert [row["sql"] for row in rows] == [2, 1]
    assert [row["size"] for row in rows] == [len(response.content) for response in responses]
    assert all(row["path"] == "/tasks/{name}" and row["status"] == 200 for row in rows)
