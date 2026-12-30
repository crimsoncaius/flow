from __future__ import annotations

import datetime as dt
import hashlib
import json
from collections import Counter
from dataclasses import dataclass
from uuid import uuid4

from sqlalchemy import func, select, text, update
from sqlalchemy.orm import Session

from app.core.config import Settings, get_settings
from app.core.time import as_utc, utc_now
from app.db.scoped_admission import scope_key
from app.models.battle_plan import (
    RecurrenceFrequency,
    RecurrenceMode,
    RecurrenceOccurrence,
    RecurrenceStatus,
    RecurringTemplate,
    Task,
    TaskStatus,
)
from app.models.habit import HabitDefinition, HabitTick
from app.schemas.battle_plan import (
    HabitDayRead,
    HabitDefinitionPatch,
    HabitDefinitionRead,
    HabitDefinitionWrite,
    HabitRead,
    HabitTotalRead,
    RecurrenceRuleFields,
)
from app.services import activity_journal
from app.services import task_completion_service as completion
from app.services.recurrence.common import Window, _date_in_tz, _json_list
from app.services.recurrence.synchronization import _derive_quota_parents, synchronize
from app.services.recurrence.windows import iter_windows
from app.services.reporting import reporting_settings

RULE_FIELDS = tuple(RecurrenceRuleFields.model_fields)
NOT_FOUND = "Habit not found"
UNDO_CONFLICT = "Habit changed. Undo is no longer available."
NO_PERIOD = "No Habit Period on this day"


def _save(db: Session, commit: bool) -> None:
    db.commit() if commit else db.flush()


def _habit(db: Session, habit_id: int, *, lock: bool = False) -> HabitDefinition:
    row = db.get(
        HabitDefinition, habit_id, populate_existing=lock,
        with_for_update={"key_share": True} if lock else None,
    )
    if row is None or row.archived_at:
        raise ValueError(NOT_FOUND)
    return row


def _template(db: Session, template_id: int, *, lock: bool = False) -> RecurringTemplate:
    row = db.get(
        RecurringTemplate, template_id, populate_existing=lock,
        with_for_update={"key_share": True} if lock else None,
    )
    if row is None:
        raise ValueError("Recurring template not found")
    return row


def linked_habit(db: Session, template_id: int) -> HabitDefinition | None:
    return db.scalar(select(HabitDefinition).where(
        HabitDefinition.linked_template_id == template_id,
        HabitDefinition.archived_at.is_(None),
    ))


def _unlink(db: Session, habit: HabitDefinition) -> None:
    if habit.linked_template_id is None:
        return
    # Past checks survive independently. Later corrections on one side must
    # never reopen or erase the other side after a link has ended.
    db.execute(update(HabitTick).where(
        HabitTick.habit_id == habit.id, HabitTick.task_id.is_not(None),
    ).values(task_id=None, completion_token=None, reopened_task=None, undo_token=None))
    habit.linked_template_id = None
    habit.linked_at = None


def _set_link(db: Session, habit: HabitDefinition, template: RecurringTemplate) -> None:
    if habit.linked_template_id == template.id:
        return
    occupied = linked_habit(db, template.id)
    if occupied is not None and occupied.id != habit.id:
        raise ValueError("This recurring task already has a linked habit")
    if template.track_as_habit and migrated_id(db, template.id) is None:
        raise ValueError("This recurring task is already tracked as a habit")
    if template.status == RecurrenceStatus.ended:
        raise ValueError("Link an active or paused recurring task")
    _unlink(db, habit)
    habit.linked_template_id = template.id
    habit.linked_at = utc_now()


def link_from_series(
    db: Session, template: RecurringTemplate, habit_id: int | None, *, create_habit: bool = False,
) -> None:
    template = _template(db, template.id, lock=True)
    if create_habit:
        if linked_habit(db, template.id) is not None or (template.track_as_habit and migrated_id(db, template.id) is None):
            raise ValueError("This recurring task already has a linked habit")
        values = {field: getattr(template, field) for field in RULE_FIELDS if field != "weekdays"}
        habit = HabitDefinition(title=template.title, weekdays=_json_list(template.weekdays_json), **values)
        _set_link(db, habit, template)
        db.add(habit)
    elif habit_id is None:
        if habit := linked_habit(db, template.id):
            _unlink(db, _habit(db, habit.id, lock=True))
    else:
        habit = _habit(db, habit_id, lock=True)
        if habit.linked_template_id not in (None, template.id):
            raise ValueError("This habit already has a linked recurring task")
        _set_link(db, habit, template)
    db.flush()


def _definition(row: HabitDefinition, title: str | None) -> HabitDefinitionRead:
    return HabitDefinitionRead.model_validate(row).model_copy(update={"linked_task_title": title})


def definitions(db: Session) -> list[HabitDefinitionRead]:
    return [_definition(row, title) for row, title in db.execute(
        select(HabitDefinition, RecurringTemplate.title)
        .outerjoin(RecurringTemplate, RecurringTemplate.id == HabitDefinition.linked_template_id)
        .where(HabitDefinition.archived_at.is_(None))
        .order_by(HabitDefinition.id)
    )]


def definition(db: Session, habit_id: int) -> HabitDefinitionRead:
    row = _habit(db, habit_id)
    return _definition(row, _template(db, row.linked_template_id).title if row.linked_template_id else None)


def create_definition(db: Session, body: HabitDefinitionWrite) -> HabitDefinitionRead:
    key = str(body.creation_id) if body.creation_id is not None else None
    digest = None
    if key:
        if db.get_bind().dialect.name == "postgresql":
            db.execute(text("SELECT pg_advisory_xact_lock(157149, :key)"), {"key": scope_key(key)})
        digest = hashlib.sha256(json.dumps(body.model_dump(mode="json"), sort_keys=True).encode()).hexdigest()
        previous = db.scalar(select(HabitDefinition).where(HabitDefinition.creation_id == key))
        if previous is not None:
            if previous.creation_digest != digest or previous.archived_at:
                raise ValueError("This habit was already created")
            return definition(db, previous.id)
    row = HabitDefinition(
        **body.model_dump(exclude={"linked_template_id", "creation_id"}), creation_id=key, creation_digest=digest,
    )
    if body.linked_template_id is not None:
        _set_link(db, row, _template(db, body.linked_template_id, lock=True))
    db.add(row)
    db.flush()
    result = definition(db, row.id)
    db.commit()
    return result


def edit_definition(db: Session, habit_id: int, body: HabitDefinitionPatch) -> HabitDefinitionRead:
    _habit(db, habit_id)
    link_changed = "linked_template_id" in body.model_fields_set
    # Serialize links in the same order when made from either editor.
    template = _template(db, body.linked_template_id, lock=True) if link_changed and body.linked_template_id else None
    row = _habit(db, habit_id, lock=True)
    saved = _definition(row, None).model_dump(exclude={"id", "linked_task_title"})
    rule = HabitDefinitionWrite.model_validate({**saved, **body.model_dump(exclude_unset=True)})
    if template is not None:
        _set_link(db, row, template)
    elif link_changed:
        _unlink(db, row)
    for field, value in rule.model_dump(exclude={"linked_template_id", "creation_id"}).items():
        setattr(row, field, value)
    db.flush()
    result = definition(db, habit_id)
    db.commit()
    return result


def archive(db: Session, habit_id: int) -> None:
    row = db.get(HabitDefinition, habit_id, populate_existing=True, with_for_update={"key_share": True})
    if row is None:
        raise ValueError(NOT_FOUND)
    if row.archived_at is None:
        row.archived_at = utc_now()
        _unlink(db, row)
    db.commit()


def migrated_id(db: Session, series_id: int) -> int | None:
    return db.scalar(select(HabitDefinition.id).where(HabitDefinition.migrated_template_id == series_id))


def earliest_start(db: Session) -> dt.date | None:
    return db.scalar(select(func.min(HabitDefinition.start_date)))


def _ticks(db: Session, habit_id: int, *, day: dt.date | None = None):
    query = select(HabitTick).where(HabitTick.habit_id == habit_id, HabitTick.removed_at.is_(None))
    return query.where(HabitTick.day == day) if day is not None else query


def _due_tasks(db: Session, template_id: int | None, day: dt.date) -> tuple[Task | None, list[Task]]:
    if template_id is None:
        return None, []
    template = db.get(RecurringTemplate, template_id)
    if template is None or template.status != RecurrenceStatus.active:
        return None, []
    root = db.scalar(
        select(Task)
        .join(RecurrenceOccurrence, RecurrenceOccurrence.task_id == Task.id)
        .where(
            RecurrenceOccurrence.template_id == template_id,
            RecurrenceOccurrence.cycle_start <= day, RecurrenceOccurrence.cycle_end >= day,
            RecurrenceOccurrence.suppressed.is_(False),
            Task.deleted_at.is_(None), Task.archived_at.is_(None),
        ).order_by(RecurrenceOccurrence.cycle_start.desc(), RecurrenceOccurrence.id.desc()).limit(1)
    )
    if root is None:
        return None, []
    if template.mode == RecurrenceMode.scheduled:
        return root, [root]
    sessions = list(db.scalars(select(Task).where(
        Task.parent_id == root.id, Task.recurrence_kind == "quota_session",
        Task.deleted_at.is_(None), Task.archived_at.is_(None),
        Task.session_index <= root.expected_sessions,
    ).order_by((Task.status == TaskStatus.in_progress).desc(), Task.session_index, Task.id)))
    return root, sessions


@dataclass
class HabitView:
    db: Session
    template: HabitDefinition
    today: dt.date
    tz: str
    windows: list[Window]
    counts: Counter[dt.date]

    @property
    def linked_template_id(self) -> int | None:
        return self.template.linked_template_id

    @property
    def guard_identity(self) -> dict:
        rule = _definition(self.template, None).model_dump(mode="json")
        rule["linked_at"] = self.template.linked_at.isoformat() if self.template.linked_at else None
        return rule

    @property
    def scheduled(self) -> bool:
        return self.template.mode == RecurrenceMode.scheduled

    def is_extra(self, task: Task) -> bool:
        return task.recurrence_kind == "quota_session" and task.parent is not None and (
            (task.session_index or 0) > (task.parent.expected_sessions or 0)
        )

    def review_tick_ids(self, day: dt.date, count: int) -> list[int]:
        query = _ticks(self.db, self.template.id, day=day).with_only_columns(HabitTick.id)
        return list(self.db.scalars(query.order_by(HabitTick.id.desc()).limit(count)))

    def window_for(self, day: dt.date) -> Window | None:
        if self.template.archived_at and day >= _date_in_tz(self.template.archived_at, self.tz):
            return None
        if self.template.end_date and day > self.template.end_date:
            return None
        return next((window for window in reversed(self.windows) if window.start <= day <= window.end), None)

    def review_targets(self, day, item_id, tick, count, availability):
        if item_id is not None:
            raise ValueError("Checklist item not found")
        template = self.template
        before_link = template.linked_at is not None and day < _date_in_tz(template.linked_at, self.tz)
        root, tasks = _due_tasks(self.db, None if before_link else self.linked_template_id, day)
        if tick:
            targets = [task for task in tasks if (availability or {}).get(task.id, task.status != TaskStatus.completed)]
        else:
            query = _ticks(self.db, self.template.id, day=day).order_by(HabitTick.id.desc()).limit(count)
            targets = [task for log in self.db.scalars(query) if log.task_id
                       and (task := self.db.get(Task, log.task_id)) is not None]
        if tick and self.scheduled:
            count = min(1, count)
        targets = targets[:count]
        if availability is not None:
            availability.update({task.id: not tick for task in targets})
        return root, targets

    def visible(self, days: list[dt.date]) -> bool:
        if any(self.counts[day] for day in days):
            return True
        if self.template.archived_at and days[0] >= _date_in_tz(self.template.archived_at, self.tz):
            return False
        if self.template.end_date and days[0] > self.template.end_date:
            return False
        if self.template.start_date > days[-1]:
            return False
        if self.template.cycle_limit and len(self.windows) >= self.template.cycle_limit:
            return self.windows[-1].end >= days[0]
        return True

    def read(self, days: list[dt.date]) -> HabitRead:
        from app.services.recurrence.habits import _period_total

        row = self.template
        quota = row.mode == RecurrenceMode.quota
        daily = row.frequency == RecurrenceFrequency.daily
        target = row.quota_count or 1
        cells = []
        for day in days:
            window = self.window_for(day)
            count = self.counts[day]
            tickable = day <= self.today and row.archived_at is None and (window is not None or bool(count))
            cell = HabitDayRead(date=day, state="not_due" if not quota else "excused", tickable=tickable)
            if window is None and not count:
                cells.append(cell)
                continue
            if day > self.today:
                cell.state = "upcoming"
            elif not quota:
                cell.state = "met" if count else "open" if day == self.today else "missed"
            elif daily:
                cell.count, cell.target = count, target
                cell.state = "met" if count >= target else "open" if day == self.today else "partial" if count else "missed"
            else:
                cell.count = count
                cell.state = "count" if count else "open" if day == self.today else "empty"
            cells.append(cell)

        if not quota or daily:
            total = _period_total(cells, days[-1] < self.today)
        else:
            anchor = min(max(self.today, days[0]), days[-1])
            window = self.window_for(anchor)
            if window is None:
                window = next((w for w in reversed(self.windows) if w.start <= anchor and w.end >= days[0]), None)
            monthly = row.frequency == RecurrenceFrequency.monthly
            if window is None:
                total = HabitTotalRead(done=0, target=0, unit="sessions", tone="open")
            else:
                through = min(window.end, days[-1]) if monthly else window.end
                done = sum(count for day, count in self.counts.items() if window.start <= day <= through)
                ended = window.end < self.today and window.end <= days[-1]
                total = HabitTotalRead(
                    done=done, target=target, unit="month" if monthly else "sessions",
                    month=window.start.replace(day=1) if monthly else None,
                    tone="met" if done >= target else "missed" if ended else "open",
                )
        link = self.db.get(RecurringTemplate, row.linked_template_id) if row.linked_template_id else None
        return HabitRead(
            template_id=-row.id, habit_id=row.id, title=row.title, mode=row.mode,
            status=RecurrenceStatus.ended if row.archived_at else RecurrenceStatus.active,
            frequency=row.frequency, interval=row.interval, weekdays=row.weekdays, month_day=row.month_day,
            quota_count=row.quota_count, start_date=row.start_date, end_date=row.end_date,
            cycle_limit=row.cycle_limit, linked_template_id=row.linked_template_id,
            linked_task_title=link.title if link else None, days=cells, total=total,
        )


def view(db: Session, row: HabitDefinition, through: dt.date, today: dt.date, tz: str) -> HabitView:
    return HabitView(db, row, today, tz, iter_windows(row, through), Counter(
        db.scalars(select(HabitTick.day).where(
            HabitTick.habit_id == row.id, HabitTick.removed_at.is_(None), HabitTick.day <= max(through, today),
        ))
    ))


def rows(db: Session, days: list[dt.date], today: dt.date, tz: str):
    end = days[-1] + dt.timedelta(days=6)
    for row in db.scalars(select(HabitDefinition).order_by(HabitDefinition.id)):
        if row.archived_at and days[0] <= today <= days[-1]:
            continue
        habit = view(db, row, end, today, tz)
        if habit.visible(days):
            yield habit.read(days)


def read_for_review(db: Session, habit_id: int, dates: list[dt.date], today: dt.date, tz: str):
    row = db.get(HabitDefinition, habit_id)
    if row is not None:
        habit = view(db, row, dates[-1], today, tz)
        if habit.visible(dates):
            return habit, habit.read(dates)
    return None


def _recordable(
    db: Session, habit_id: int, day: dt.date, today: dt.date, settings: Settings, *, refresh: bool = False,
) -> HabitView:
    activity_journal.lock(db)
    before_link = _habit(db, habit_id).linked_template_id
    if refresh and before_link:
        _template(db, before_link, lock=True)
    row = _habit(db, habit_id, lock=True)
    if refresh and before_link != row.linked_template_id:
        raise ValueError("Linked task changed. Refresh Habits.")
    if refresh and before_link:
        synchronize(db, settings, today=today, template_id=before_link, commit=False)
    if day > today:
        raise ValueError("Future days cannot be recorded")
    return view(db, row, day, today, settings.app_timezone)


def tick(
    db: Session, habit_id: int, day: dt.date, settings: Settings, *, today: dt.date, now: dt.datetime | None,
    commit: bool,
):
    from app.services.recurrence.habits import HabitMutation, _completion_instant

    habit = _recordable(db, habit_id, day, today, settings, refresh=True)
    if habit.window_for(day) is None:
        raise ValueError(NO_PERIOD)
    row = habit.template
    if row.mode == RecurrenceMode.scheduled and habit.counts[day]:
        _save(db, commit)
        return None
    root, targets = habit.review_targets(day, None, True, 1, None)
    target = targets[0] if targets else None
    token = None
    if target:
        if day == today:
            _, token, _ = completion.complete_task(db, target.id, now or utc_now(), settings, commit=False, credit_habit=False)
        else:
            completion.record_dated_completion(db, target.id, _completion_instant(day, settings.app_timezone),
                                               commit=False, credit_habit=False)
        if root is not None and root.status == TaskStatus.completed:
            occurrence = db.scalar(select(RecurrenceOccurrence).where(RecurrenceOccurrence.task_id == root.id))
            if occurrence is not None and occurrence.cycle_start <= day <= occurrence.cycle_end:
                occurrence.skipped = False
    log = HabitTick(
        habit_id=row.id, day=day, task_id=target.id if target else None,
        completion_token=token, undo_token=str(uuid4()), created_at=now or utc_now(),
    )
    db.add(log)
    db.flush()
    result = HabitMutation(task_id=log.task_id, completion_token=token, habit_tick_id=log.id, undo_token=log.undo_token)
    _save(db, commit)
    return result


def _change_tick(db: Session, row: HabitTick, *, exact: bool, store_undo: bool) -> None:
    if row.removed_at:
        raise ValueError(UNDO_CONFLICT)
    task = db.get(Task, row.task_id, with_for_update=True) if row.task_id is not None else None
    snapshot = None
    if task is not None:
        if task.status != TaskStatus.completed or task.archived_at or task.deleted_at:
            raise ValueError(UNDO_CONFLICT)
        snapshot = {
            "completed_at": task.completed_at.isoformat() if task.completed_at else None,
            "precision": task.completion_precision,
            "local_date": task.completion_local_date.isoformat() if task.completion_local_date else None,
            "timezone": task.completion_timezone,
        }
        if exact and row.completion_token:
            task = completion.undo_task_completion(db, task.id, row.completion_token, commit=False)
        elif task.recurrence_kind == "quota_session" and task.parent is not None and (
            (task.session_index or 0) > (task.parent.expected_sessions or 0)
        ):
            task.deleted_at = utc_now()
            _derive_quota_parents(db, task.recurring_template_id)
        else:
            previous_status = task.last_non_completed_status
            task = completion.reopen_task(db, task.id, commit=False)
            if exact and previous_status == TaskStatus.in_progress:
                task.status = previous_status
                _derive_quota_parents(db, task.recurring_template_id)
        db.flush()
        snapshot["version"] = task.version
    row.removed_at = utc_now()
    row.reopened_task = snapshot
    row.undo_token = str(uuid4()) if store_undo else None


def untick(db: Session, habit_id: int, day: dt.date, settings: Settings, *, today: dt.date, commit: bool):
    from app.services.recurrence.habits import HabitMutation

    habit = _recordable(db, habit_id, day, today, settings)
    row = db.scalar(_ticks(db, habit.template.id, day=day).order_by(HabitTick.id.desc()).limit(1))
    if row is None:
        if habit.window_for(day) is None:
            raise ValueError(NO_PERIOD)
        _save(db, commit)
        return None
    _change_tick(db, row, exact=False, store_undo=True)
    result = HabitMutation(task_id=row.task_id, habit_tick_id=row.id, undo_token=row.undo_token)
    _save(db, commit)
    return result


def _restore_tick(db: Session, row: HabitTick) -> None:
    if row.removed_at is None or row.undo_token is None:
        raise ValueError(UNDO_CONFLICT)
    task = db.get(Task, row.task_id, with_for_update=True) if row.task_id is not None else None
    habit = _habit(db, row.habit_id)
    if habit.mode == RecurrenceMode.scheduled and db.scalar(_ticks(db, habit.id, day=row.day).limit(1)):
        raise ValueError(UNDO_CONFLICT)
    snapshot = row.reopened_task
    if snapshot:
        if task is None or task.version != snapshot["version"]:
            raise ValueError(UNDO_CONFLICT)
        task.status = TaskStatus.completed
        task.completed_at = dt.datetime.fromisoformat(snapshot["completed_at"]) if snapshot["completed_at"] else None
        task.completion_precision = snapshot["precision"]
        task.completion_local_date = dt.date.fromisoformat(snapshot["local_date"]) if snapshot["local_date"] else None
        task.completion_timezone = snapshot["timezone"]
        task.deleted_at = None
        task.ready_to_plan = False
        _derive_quota_parents(db, task.recurring_template_id)
    row.removed_at = None
    row.reopened_task = None
    row.undo_token = None


def remove_tick(db: Session, habit_id: int, tick_id: int, settings: Settings, *, commit: bool = False) -> None:
    activity_journal.lock(db)
    _habit(db, habit_id, lock=True)
    row = db.get(HabitTick, tick_id)
    if row is None or row.habit_id != habit_id or row.undo_token is None:
        raise ValueError(UNDO_CONFLICT)
    _change_tick(db, row, exact=True, store_undo=False)
    _save(db, commit)


def restore_tick(db: Session, habit_id: int, tick_id: int, settings: Settings, *, commit: bool = False) -> None:
    activity_journal.lock(db)
    _habit(db, habit_id, lock=True)
    row = db.get(HabitTick, tick_id)
    if row is None or row.habit_id != habit_id:
        raise ValueError(UNDO_CONFLICT)
    _restore_tick(db, row)
    _save(db, commit)


def undo(db: Session, habit_id: int, token: str, settings: Settings) -> dt.date:
    activity_journal.lock(db)
    _habit(db, habit_id, lock=True)
    row = db.scalar(select(HabitTick).where(HabitTick.habit_id == habit_id, HabitTick.undo_token == token))
    if row is None:
        raise ValueError(UNDO_CONFLICT)
    day = row.day
    if row.removed_at:
        _restore_tick(db, row)
    else:
        _change_tick(db, row, exact=True, store_undo=False)
    db.commit()
    return day


def credit_completion(db: Session, task: Task, settings: Settings | None = None, *, token: str | None = None) -> None:
    if task.recurring_template_id is None or task.recurrence_kind not in ("scheduled", "quota_session"):
        return
    habit = linked_habit(db, task.recurring_template_id)
    if habit is None or task.completed_at is None:
        return
    tz = reporting_settings(db, settings or get_settings()).app_timezone
    day = _date_in_tz(as_utc(task.completed_at), tz)
    if (habit.linked_at is None and habit.migrated_template_id == task.recurring_template_id
            and task.recurrence_kind == "scheduled"):
        day = db.scalar(select(RecurrenceOccurrence.cycle_start).where(RecurrenceOccurrence.task_id == task.id)) or day
    if day < habit.start_date or (habit.end_date and day > habit.end_date):
        return
    if habit.cycle_limit is not None:
        windows = iter_windows(habit, day)
        if len(windows) >= habit.cycle_limit and windows[-1].end < day:
            return
    if habit.linked_at is not None and day < _date_in_tz(habit.linked_at, tz):
        return
    active = _ticks(db, habit.id)
    same_credit = HabitTick.day == day if habit.mode == RecurrenceMode.scheduled else HabitTick.task_id == task.id
    if db.scalar(active.where(same_credit).with_only_columns(HabitTick.id).limit(1)):
        return
    db.add(HabitTick(habit_id=habit.id, task_id=task.id, day=day, completion_token=token))


def reverse_completion(db: Session, task_id: int) -> None:
    row = db.scalar(select(HabitTick).where(HabitTick.task_id == task_id, HabitTick.removed_at.is_(None)))
    if row is not None:
        row.removed_at = utc_now()
        row.undo_token = None


def calendar_rows(db: Session, dates: list[dt.date], today: dt.date, tz: str):
    import calendar

    for row in db.scalars(select(HabitDefinition).order_by(HabitDefinition.id)):
        if row.mode == RecurrenceMode.scheduled or row.frequency == RecurrenceFrequency.daily:
            spans = [dates]
        elif row.frequency == RecurrenceFrequency.weekly:
            start = dates[0] - dt.timedelta(days=dates[0].weekday())
            spans = [[start + dt.timedelta(days=i + j) for j in range(7)]
                     for i in range(0, (dates[-1] - start).days + 1, 7)]
        else:
            spans = [[month + dt.timedelta(days=i) for i in range(calendar.monthrange(month.year, month.month)[1])]
                     for month in sorted({day.replace(day=1) for day in dates})]
        habit = view(db, row, spans[-1][-1], today, tz)
        for span in spans:
            if habit.visible(span):
                yield habit.read(span)
