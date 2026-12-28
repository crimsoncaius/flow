import calendar
import datetime as dt
from collections import defaultdict
from typing import Literal

from sqlalchemy import or_, select
from sqlalchemy.orm import Session, joinedload

from app.core.time import as_utc, get_zone
from app.models.battle_plan import Task, TaskStatus
from app.models.time_block import TimeBlock
from app.models.time_goal import TimeGoal
from app.schemas.calendar import CalendarBlock, CalendarDay, CalendarRead, CalendarTracker, TrackerDay
from app.services import planned_intervals, time_goals
from app.services.recurrence import habits
from app.services.task_type_service import UNSPECIFIED_TASK_TYPE
from app.services.trends import actual_segments


def _name(block: TimeBlock) -> str:
    if block.name:
        return block.name
    if block.task is not None:
        return block.task.title
    return block.task_type.name if block.task_type.name != UNSPECIFIED_TASK_TYPE else "Unnamed activity"


def _block(row: TimeBlock, start: float, end: float, minutes: float, goal_ids: list[str]) -> CalendarBlock:
    if end <= start and minutes > 0:
        end = min(1440, start + minutes)
    return CalendarBlock(
        id=row.id,
        name=_name(row),
        start_minute=start,
        end_minute=end,
        minutes=minutes,
        goal_ids=goal_ids,
    )


def _clock_minute(value: dt.datetime) -> float:
    return value.hour * 60 + value.minute + (value.second + value.microsecond / 1e6) / 60


def _duration(minutes: float) -> str:
    hours, rest = divmod(int(minutes), 60)
    if hours and rest:
        return f"{hours}h {rest}m"
    return f"{hours}h" if hours else f"{rest}m"


def _range_label(start: dt.date, end: dt.date) -> str:
    first = f"{start:%b} {start.day}"
    return first if start == end else f"{first} – {end:%b} {end.day}"


def _habits(
    db: Session, start: dt.date, end: dt.date, timezone: str, today: dt.date
) -> list[CalendarTracker]:
    trackers: dict[str, CalendarTracker] = {}
    for row in habits.calendar_rows(db, start, end, timezone, today):
        unit = {"daily": "day", "weekly": "week", "monthly": "month"}[row.frequency.value]
        cadence = row.frequency.value.capitalize() if row.interval == 1 else f"Every {row.interval} {unit}s"
        if row.quota_count:
            cadence = f"{row.quota_count} per {unit}"
        rows = [(f"habit:{row.template_id}", row.title, row)] if row.tracked else []
        rows.extend(
            (f"item:{row.template_id}:{item.item_id}", f"{row.title} / {item.title}", item)
            for item in row.items
        )
        for key, name, entry in rows:
            if key not in trackers:
                trackers[key] = CalendarTracker(id=key, kind="habit", name=name, cadence=cadence)
            total = entry.total
            unit_label = "days" if total.unit == "days" else "sessions"
            period = (
                total.month.strftime("%b")
                if total.month
                else _range_label(entry.days[0].date, entry.days[-1].date)
            )
            for cell in entry.days:
                if not start <= cell.date <= end:
                    continue
                state = {"not_due": "none", "empty": "none", "partial": "missed", "count": "met"}.get(
                    cell.state, cell.state
                )
                trackers[key].days[cell.date] = TrackerDay(
                    state=state,
                    count=cell.count,
                    summary=f"{total.done} / {total.target} {unit_label} · {period}",
                    progress=min(1, total.done / total.target) if total.target else None,
                )
    return list(trackers.values())


def _goals_and_actuals(
    db: Session, days: dict[dt.date, CalendarDay], timezone: str, now: dt.datetime
) -> list[CalendarTracker]:
    zone = get_zone(timezone)
    today = now.astimezone(zone).date()
    start, end = min(days), max(days)
    goals = db.scalars(
        select(TimeGoal)
        .options(joinedload(TimeGoal.task_type))
        .where(
            TimeGoal.start_date <= end,
            or_(TimeGoal.end_date.is_(None), TimeGoal.end_date >= start),
        )
        .order_by(TimeGoal.id)
    ).all()
    first, last = start, end
    for goal in goals:
        first = min(first, time_goals.period_bounds(goal, start)[0])
        last = max(last, time_goals.period_bounds(goal, min(end, goal.end_date or end))[1])

    totals = defaultdict(float)
    daily = defaultdict(float)
    for row, date, left, right in actual_segments(db, first, last, timezone, now, with_titles=True):
        minutes = (right - left).total_seconds() / 60
        goal_ids = []
        for goal in goals:
            if time_goals.credits(goal, row.task_type.name, date):
                period_start, _ = time_goals.period_bounds(goal, date)
                totals[goal.id, period_start] += minutes
                daily[goal.id, date] += minutes
                goal_ids.append(f"goal:{goal.id}")
        if date in days:
            a, b = left.astimezone(zone), right.astimezone(zone)
            end_minute = 1440 if b.date() != date else _clock_minute(b)
            days[date].actual.append(_block(row, _clock_minute(a), end_minute, minutes, goal_ids))

    trackers = []
    for goal in goals:
        cadence = f"per {goal.unit}" if goal.interval == 1 else f"every {goal.interval} {goal.unit}s"
        target = time_goals.target_at(goal, max(goal.start_date, min(end, goal.end_date or end)))
        tracker = CalendarTracker(
            id=f"goal:{goal.id}",
            kind="goal",
            name=goal.task_type.name,
            cadence=f"{_duration(target)} {cadence}",
        )
        for date in days:
            if date < goal.start_date or (goal.end_date and date > goal.end_date):
                continue
            left, right = time_goals.period_bounds(goal, date)
            right = min(right, goal.end_date or right)
            total = totals[goal.id, left]
            target = time_goals.target_at(goal, left)
            minutes = daily[goal.id, date]
            tracker.days[date] = TrackerDay(
                state="upcoming" if date > today else "recorded" if minutes else "none",
                minutes=minutes,
                progress=min(1, total / target),
                summary=f"{_duration(total)} / {_duration(target)} · {_range_label(left, right)}",
            )
        trackers.append(tracker)
    return trackers


def read(
    db: Session, anchor: dt.date | None, view: Literal["month", "week"], timezone: str, now: dt.datetime
) -> CalendarRead:
    zone = get_zone(timezone)
    today = now.astimezone(zone).date()
    anchor = anchor or today
    if view == "week":
        start = time_goals.monday(anchor)
        end = start + dt.timedelta(days=6)
    else:
        start = anchor.replace(day=1)
        end = anchor.replace(day=calendar.monthrange(anchor.year, anchor.month)[1])
    days = {}
    for offset in range((end - start).days + 1):
        date = start + dt.timedelta(days=offset)
        days[date] = CalendarDay(date=date)
    for plan, date, minutes in planned_intervals.daily_plans(db, start, end, timezone, with_titles=True):
        left, right, _ = planned_intervals.positions(plan, date, timezone)
        days[date].planned.append(_block(plan, left, right, minutes, []))
    lower, _ = planned_intervals.bounds(start, timezone)
    _, upper = planned_intervals.bounds(end, timezone)
    for title, completed in db.execute(
        select(Task.title, Task.completed_at)
        .where(
            Task.status == TaskStatus.completed,
            Task.deleted_at.is_(None),
            Task.completed_at >= lower,
            Task.completed_at < upper,
        )
        .order_by(Task.completed_at, Task.id)
    ):
        days[as_utc(completed).astimezone(zone).date()].completed.append(title)
    trackers = _habits(db, start, end, timezone, today)
    trackers.extend(_goals_and_actuals(db, days, timezone, now))
    for item in days.values():
        item.planned.sort(key=lambda b: (b.start_minute, b.id))
        item.actual.sort(key=lambda b: (b.start_minute, b.id))
    return CalendarRead(today=today, start=start, end=end, days=list(days.values()), trackers=trackers)
