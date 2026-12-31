"""Exercise the Windows fixture without Docker or an existing database."""

import os
import sys
from pathlib import Path

import pytest
import sqlalchemy as sa

from scripts import windows_dev_accounts as windows

pytestmark = pytest.mark.skipif(
    sys.platform != "win32"
    or not (Path(os.environ.get("PG_BIN", r"C:\Program Files\PostgreSQL\17\bin")) / "initdb.exe").exists(),
    reason="requires native Windows PostgreSQL",
)


def test_disposable_cluster_stops_on_error():
    with pytest.raises(RuntimeError, match="simulated shutdown"):
        with windows.database() as (admin, runtime):
            with admin.connect() as db:
                root = Path(db.scalar(sa.text("SHOW data_directory"))).parent
                assert db.scalar(sa.text("SHOW listen_addresses")) == "127.0.0.1"
            with runtime.connect() as db:
                assert db.scalar(sa.text("SELECT current_user")) == "planner"
                assert not db.scalar(sa.text("SELECT rolbypassrls FROM pg_roles WHERE rolname=current_user"))
            raise RuntimeError("simulated shutdown")
    assert not root.exists()
