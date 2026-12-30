"""Keep Habit schedules and history independent from recurring tasks."""

import datetime as dt
import json
from zoneinfo import ZoneInfo

import sqlalchemy as sa

from alembic import op

revision = "062_independent_habits"
down_revision = "061_assistant_series"
branch_labels = depends_on = None
ACCOUNT = "nullif(current_setting('timebox.account_id', true), '')::uuid"


def _owner(scoped):
    if not scoped:
        return []
    return [sa.Column(
        "account_id", sa.Uuid(), sa.ForeignKey("accounts.id"),
        primary_key=True, nullable=False, server_default=sa.text(ACCOUNT),
    )]


def _reference(scoped, table, column, target, action):
    # Declare keys on the empty table. Adding them later asks PostgreSQL to scan
    # the protected parent tables as the migration role to validate existing rows.
    prefix = ["account_id"] if scoped else []
    if scoped and action == "SET NULL":
        action = f"SET NULL ({column})"
    return sa.ForeignKeyConstraint(
        [*prefix, column], [f"{target}.{key}" for key in [*prefix, "id"]],
        name=f"fk_{table}_{column}", ondelete=action,
    )


def upgrade():
    db = op.get_bind()
    scoped = db.dialect.name == "postgresql" and any(
        col["name"] == "account_id" for col in sa.inspect(db).get_columns("recurring_templates")
    )
    op.create_table(
        "habit_definitions",
        *_owner(scoped),
        sa.Column("id", sa.Integer(), primary_key=True, autoincrement=True),
        sa.Column("title", sa.Text(), nullable=False),
        sa.Column("mode", sa.String(16), nullable=False),
        sa.Column("frequency", sa.String(16), nullable=False),
        sa.Column("interval", sa.Integer(), nullable=False),
        sa.Column("weekdays", sa.JSON(), nullable=False),
        sa.Column("month_day", sa.Integer()),
        sa.Column("quota_count", sa.Integer()),
        sa.Column("start_date", sa.Date(), nullable=False),
        sa.Column("end_date", sa.Date()),
        sa.Column("cycle_limit", sa.Integer()),
        sa.Column("linked_template_id", sa.Integer()),
        sa.Column("linked_at", sa.DateTime(timezone=True)),
        sa.Column("migrated_template_id", sa.Integer()),
        sa.Column("archived_at", sa.DateTime(timezone=True)),
        sa.Column("creation_id", sa.String(36)),
        sa.Column("creation_digest", sa.String(64)),
        _reference(scoped, "habit_definitions", "linked_template_id", "recurring_templates", "SET NULL"),
        _reference(scoped, "habit_definitions", "migrated_template_id", "recurring_templates", "SET NULL"),
        sqlite_autoincrement=True,
    )
    op.create_table(
        "habit_ticks",
        *_owner(scoped),
        sa.Column("id", sa.Integer(), primary_key=True, autoincrement=True),
        sa.Column("habit_id", sa.Integer(), nullable=False),
        sa.Column("day", sa.Date(), nullable=False),
        sa.Column("task_id", sa.Integer()),
        sa.Column("completion_token", sa.Text()),
        sa.Column("removed_at", sa.DateTime(timezone=True)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.Column("undo_token", sa.String(36)),
        sa.Column("reopened_task", sa.JSON()),
        _reference(scoped, "habit_ticks", "habit_id", "habit_definitions", "CASCADE"),
        _reference(scoped, "habit_ticks", "task_id", "tasks", "SET NULL"),
        sqlite_autoincrement=True,
    )
    prefix = ["account_id"] if scoped else []
    for col in ("linked_template_id", "migrated_template_id", "creation_id"):
        op.create_index(f"uq_habit_definitions_{col}", "habit_definitions", [*prefix, col], unique=True)
    op.create_index("uq_habit_ticks_undo_token", "habit_ticks", [*prefix, "undo_token"], unique=True)
    op.create_index("ix_habit_ticks_habit_day", "habit_ticks", [*prefix, "habit_id", "day"])
    op.create_index(
        "ix_habit_ticks_active_task", "habit_ticks", [*prefix, "task_id"], unique=True,
        sqlite_where=sa.text("removed_at IS NULL"), postgresql_where=sa.text("removed_at IS NULL"),
    )
    if scoped:
        for table in ("habit_definitions", "habit_ticks"):
            op.execute(f"ALTER TABLE {table} ENABLE ROW LEVEL SECURITY")
            op.execute(f"ALTER TABLE {table} FORCE ROW LEVEL SECURITY")
            op.execute(f"CREATE POLICY planner_owner ON {table} USING (account_id = {ACCOUNT}) "
                       f"WITH CHECK (account_id = {ACCOUNT})")
            op.execute(f"GRANT SELECT, INSERT, UPDATE, DELETE ON {table} TO planner")
            op.execute(f"GRANT USAGE, SELECT ON SEQUENCE {table}_id_seq TO planner")

    _copy_history(db, scoped)


def _tracked_series(db, templates, scoped):
    source = sa.select(templates).where(templates.c.track_as_habit.is_(True))
    if not scoped:
        yield from db.execute(source).mappings()
        return

    # The release guard sets row_security=off so an unscoped read fails.
    # Enumerate the control table first, then use normal planner policies for
    # both reads and writes while copying each account's history.
    accounts = db.scalars(sa.text("SELECT id FROM accounts")).all()
    rls, owner = db.execute(sa.text(
        "SELECT current_setting('row_security'), current_setting('timebox.account_id', true)"
    )).one()
    db.execute(sa.text("SET LOCAL row_security = on"))
    for account_id in accounts:
        db.execute(sa.text("SELECT set_config('timebox.account_id', :owner, true)"), {"owner": str(account_id)})
        yield from db.execute(source.where(templates.c.account_id == account_id)).mappings()
    db.execute(sa.text(
        "SELECT set_config('timebox.account_id', :owner, true), set_config('row_security', :rls, true)"
    ), {"owner": owner or "", "rls": rls})


def _copy_history(db, scoped):
    meta = sa.MetaData()
    definitions, ticks, templates, tasks, occurrences, activity, operations, preferences = (
        sa.Table(name, meta, autoload_with=db, resolve_fks=False) for name in (
            "habit_definitions", "habit_ticks", "recurring_templates", "tasks",
            "recurrence_occurrences", "activity_state", "task_completion_operations", "assistant_preferences",
        )
    )
    from app.core.config import get_settings

    default_zone = get_settings().app_timezone
    for series in _tracked_series(db, templates, scoped):
        owner = {"account_id": series["account_id"]} if scoped else {}
        zone_query = sa.select(activity.c.reporting_timezone)
        task_join = tasks.outerjoin(occurrences, occurrences.c.task_id == tasks.c.id)
        if scoped:
            zone_query = zone_query.where(activity.c.account_id == series["account_id"])
            task_join = tasks.outerjoin(
                occurrences, sa.and_(occurrences.c.task_id == tasks.c.id,
                                     occurrences.c.account_id == tasks.c.account_id),
            )
        zone = ZoneInfo(db.scalar(zone_query.limit(1)) or default_zone)
        rule = {key: series[key] for key in (
            "title", "mode", "frequency", "interval", "month_day", "quota_count", "start_date", "end_date", "cycle_limit",
        )}
        habit_id = db.execute(definitions.insert().values(
            **owner, **rule, weekdays=json.loads(series["weekdays_json"]),
            linked_template_id=None if series["ended_at"] else series["id"],
            migrated_template_id=series["id"], archived_at=series["ended_at"],
        ).returning(definitions.c.id)).scalar_one()
        # Only whole-series keys change. Checklist reminders keep their series:item key.
        settings = db.scalar(sa.select(preferences.c.notifications).filter_by(**owner).limit(1))
        reminders = (settings or {}).get("habits") or {}
        if str(series["id"]) in reminders:
            reminders[str(-habit_id)] = reminders.pop(str(series["id"]))
            db.execute(preferences.update().filter_by(**owner).values(notifications=settings))
        workouts = db.scalar(sa.select(activity.c.workouts).filter_by(**owner).limit(1))
        if ((workouts or {}).get("settings") or {}).get("habit_id") == series["id"]:
            workouts["settings"]["habit_id"] = -habit_id
            db.execute(activity.update().filter_by(**owner).values(workouts=workouts))
        query = sa.select(tasks, occurrences.c.cycle_start).select_from(task_join).where(
            tasks.c.recurring_template_id == series["id"],
            tasks.c.status == "completed", tasks.c.deleted_at.is_(None),
            tasks.c.completed_at.is_not(None), tasks.c.recurrence_kind.in_(("scheduled", "quota_session")),
        )
        if scoped:
            query = query.where(tasks.c.account_id == series["account_id"])
        for task in db.execute(query).mappings():
            completed = task["completed_at"]
            if completed.tzinfo is None:
                completed = completed.replace(tzinfo=dt.UTC)
            day = (task["cycle_start"] if series["mode"] == "scheduled" else None)
            day = day or task["completion_local_date"] or completed.astimezone(zone).date()
            token_query = sa.select(operations.c.token).where(
                operations.c.root_task_id == task["id"], operations.c.undone_at.is_(None),
                operations.c.completed_task_version == task["version"],
            ).order_by(operations.c.created_at.desc()).limit(1)
            if scoped:
                token_query = token_query.where(operations.c.account_id == series["account_id"])
            db.execute(ticks.insert().values(**owner, habit_id=habit_id, task_id=task["id"], day=day,
                                             created_at=completed, completion_token=db.scalar(token_query)))


def downgrade():
    op.drop_table("habit_ticks")
    op.drop_table("habit_definitions")
