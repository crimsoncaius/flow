import datetime as dt
from typing import Literal

from pydantic import BaseModel, Field


class CalendarBlock(BaseModel):
    id: int
    name: str
    start_minute: float
    end_minute: float
    minutes: float
    goal_ids: list[str] = Field(default_factory=list)


class CalendarDay(BaseModel):
    date: dt.date
    planned: list[CalendarBlock] = Field(default_factory=list)
    actual: list[CalendarBlock] = Field(default_factory=list)
    completed: list[str] = Field(default_factory=list)


class TrackerDay(BaseModel):
    state: Literal["met", "missed", "open", "excused", "upcoming", "none", "recorded"]
    count: int = 0
    minutes: float = 0
    summary: str
    progress: float | None = None


class CalendarTracker(BaseModel):
    id: str
    kind: Literal["habit", "goal"]
    name: str
    cadence: str
    days: dict[dt.date, TrackerDay] = Field(default_factory=dict)


class CalendarRead(BaseModel):
    today: dt.date
    start: dt.date
    end: dt.date
    days: list[CalendarDay]
    trackers: list[CalendarTracker]
