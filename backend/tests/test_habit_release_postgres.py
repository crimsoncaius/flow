"""Exercise the account upgrade with the real release guard and forced row security."""

import os

import pytest
import sqlalchemy as sa
from alembic.config import Config
from sqlalchemy.orm import Session

from alembic import command
from app.core.config import get_settings
from app.core.time import today_in_tz, utc_now
from app.db.ownership import PLANNER_ISOLATED, sync_installed
from app.models.activity import ActivityState
from app.models.assistant import AssistantPreferences
from app.models.battle_plan import Task
from app.release_schema import migrate, wait_for_schema
from app.schemas.battle_plan import RecurringTemplateCreate
from app.services.accounts import planner_session
from app.services.recurrence import templates
from app.services.task_completion_service import record_dated_completion
from scripts import dev_accounts as dev
from scripts.install_battle_plan_sync import install_schema


def _seed_history(db, title):
    series = templates.create_template(db, RecurringTemplateCreate(
        title=title, mode="scheduled", frequency="daily", start_date=today_in_tz(dev.TIMEZONE),
        track_as_habit=True,
    ), get_settings(), commit=False)
    task = db.scalar(sa.select(Task).where(Task.recurring_template_id == series.id))
    record_dated_completion(db, task.id, utc_now(), credit_habit=False, commit=False)
    db.add(AssistantPreferences(
        id=1, mode="off", categories=[], version=1,
        notifications={"habits": {str(series.id): {"enabled": True}, f"{series.id}:1": {"enabled": False}}},
    ))
    db.get(ActivityState, 1).workouts = {"settings": {"habit_id": series.id}}
    return series.id, task.id


@pytest.mark.skipif(os.getenv("TIMEBOX_RELEASE_POSTGRES") != "1", reason="Requires local PostgreSQL 15+ binaries")
def test_habit_release_preserves_each_account_under_forced_rls(monkeypatch):
    monkeypatch.setattr(get_settings(), "database_url", "sqlite:///:memory:")
    with dev.local_database() as (admin, planner):
        profiles = dev.fixture_profiles()
        dev.prepare_database(admin, planner, profiles)
        install_schema(admin)
        command.downgrade(Config("alembic.ini"), "061_assistant_series")
        with admin.begin() as conn:
            owners = conn.execute(sa.text("SELECT id, email FROM accounts WHERE email IN (:alice, :bob)"), {
                key: profiles[key].email for key in ("alice", "bob")
            }).all()
            assert len(owners) == 2
            conn.exec_driver_sql("CREATE ROLE timebox_migrator LOGIN NOBYPASSRLS")
            conn.exec_driver_sql("GRANT USAGE, CREATE ON SCHEMA public TO timebox_migrator")
            for table in sa.inspect(conn).get_table_names(schema="public"):
                conn.exec_driver_sql(f'ALTER TABLE public."{table}" OWNER TO timebox_migrator')

        # The current planner_session guard requires both new tables, absent on 061.
        expected = {}
        for owner, title in owners:
            with Session(planner, autoflush=False) as db, db.begin():
                db.execute(sa.text("SELECT set_config('timebox.account_id', :owner, true)"), {"owner": str(owner)})
                expected[owner] = _seed_history(db, title)

        migrator = sa.create_engine(admin.url.set(username="timebox_migrator"))
        try:
            # Fail after a reminder and workout have been remapped and the first
            # completion has been copied. All DDL and data must roll back together.
            def interrupt_copy(conn, cursor, statement, parameters, context, executemany):
                if statement.startswith("INSERT INTO habit_ticks"):
                    raise RuntimeError("interrupted history copy")

            sa.event.listen(migrator, "after_cursor_execute", interrupt_copy)
            with pytest.raises(RuntimeError, match="interrupted history copy"):
                migrate(migrator)
            sa.event.remove(migrator, "after_cursor_execute", interrupt_copy)
            with admin.connect() as conn:
                assert conn.scalar(sa.text("SELECT version_num FROM alembic_version")) == "061_assistant_series"
                assert not sa.inspect(conn).has_table("habit_definitions")
                assert not sa.inspect(conn).has_table("habit_ticks")
                for owner, (series, _) in expected.items():
                    settings = conn.execute(sa.text("""
                        SELECT a.workouts, p.notifications FROM activity_state a
                        JOIN assistant_preferences p USING (account_id) WHERE account_id = :owner
                    """), {"owner": owner}).one()
                    assert settings.workouts["settings"]["habit_id"] == series
                    assert str(series) in settings.notifications["habits"]

            migrate(migrator)
            migrate(migrator)
            wait_for_schema(planner, timeout=0)
        finally:
            migrator.dispose()

        with planner.connect() as conn:
            assert conn.scalar(PLANNER_ISOLATED)
            assert sync_installed(conn)
            assert conn.scalar(sa.text("SELECT count(*) FROM habit_definitions")) == 0
            assert conn.scalar(sa.text("SELECT count(*) FROM habit_ticks")) == 0
        for owner, title in owners:
            with planner_session(planner, owner) as db:
                series, task = expected[owner]
                row = db.execute(sa.text("""
                    SELECT h.id, h.title, h.linked_template_id, t.task_id
                    FROM habit_definitions h JOIN habit_ticks t ON t.habit_id = h.id
                """)).one()
                assert (row.title, row.linked_template_id, row.task_id) == (title, series, task)
                assert db.get(ActivityState, 1).workouts["settings"]["habit_id"] == -row.id
                assert db.get(AssistantPreferences, 1).notifications["habits"] == {
                    str(-row.id): {"enabled": True}, f"{series}:1": {"enabled": False},
                }
