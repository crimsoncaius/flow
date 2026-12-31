"""Run synthetic Dev accounts from backend/ on Windows without Docker."""

import argparse
import os
import secrets
import shutil
import socket
import subprocess
import tempfile
from contextlib import contextmanager
from functools import partial
from pathlib import Path
from unittest.mock import patch

import sqlalchemy as sa
from alembic.config import Config

from alembic import command
from scripts import dev_accounts


@contextmanager
def database():
    binaries = Path(os.environ.get("PG_BIN", r"C:\Program Files\PostgreSQL\17\bin"))
    # An elevated SSH session can give Administrators ownership of the directory.
    # Grant the actual user access for Postgres after it drops elevated privileges.
    root = Path(tempfile.gettempdir()) / ("timebox-dev-" + secrets.token_hex(12))
    root.mkdir()
    try:
        user = subprocess.check_output(["whoami"], text=True).strip()
        subprocess.run(["icacls", root, "/inheritance:r", "/grant:r", f"{user}:(OI)(CI)F"], check=True)
        data = root / "db"

        def run(program, *args):
            subprocess.run([binaries / program, "-D", data, *args], check=True)

        password = secrets.token_hex(32)
        pwfile = root / "password"
        pwfile.write_text(password + "\n", encoding="ascii")
        run("initdb.exe", "-U", "postgres", "-A", "scram-sha-256", "--pwfile", pwfile, "-E", "UTF8")
        pwfile.unlink()
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        try:
            run("pg_ctl.exe", "-l", root / "postgres.log", "-o", f"-h 127.0.0.1 -p {port}", "-w", "start")
            url = f"postgresql://postgres:{password}@127.0.0.1:{port}/postgres"
            with patch.object(dev_accounts.get_settings(), "database_url", url):
                command.upgrade(Config("alembic.ini"), "head")
            admin = sa.create_engine(url)
            planner_password = secrets.token_hex(32)
            runtime = sa.create_engine(
                admin.url.set(username="planner", password=planner_password), pool_size=1, max_overflow=0
            )
            try:
                with admin.begin() as connection:
                    connection.exec_driver_sql(
                        f"CREATE ROLE planner LOGIN NOBYPASSRLS PASSWORD '{planner_password}'"
                    )
                yield admin, runtime
            finally:
                runtime.dispose()
                admin.dispose()
        finally:
            if (data / "postmaster.pid").exists():
                run("pg_ctl.exe", "-m", "fast", "-w", "stop")
    finally:
        if not (root / "db" / "postmaster.pid").exists():
            shutil.rmtree(root)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=18054)
    args = parser.parse_args()
    if not 1024 <= args.port <= 65535:
        parser.error("Choose a port between 1024 and 65535.")
    dev_accounts.API_PORT = args.port
    # PostgreSQL notifications in battle_plan_sync need loop.add_reader on Windows.
    serve = partial(dev_accounts.uvicorn.run, loop="asyncio:SelectorEventLoop")
    with (
        patch.object(dev_accounts, "disposable_database", database),
        patch.object(dev_accounts.uvicorn, "run", serve),
    ):
        dev_accounts.main()
