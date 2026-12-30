from __future__ import annotations

import datetime as dt

from sqlalchemy import JSON, Date, DateTime, Enum, ForeignKey, Index, Integer, String, Text, func, text
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base
from app.models.battle_plan import RecurrenceFrequency, RecurrenceMode


class HabitDefinition(Base):
    __tablename__ = "habit_definitions"
    __table_args__ = (
        Index("uq_habit_definitions_creation_id", "creation_id", unique=True),
        Index("uq_habit_definitions_linked_template_id", "linked_template_id", unique=True),
        Index("uq_habit_definitions_migrated_template_id", "migrated_template_id", unique=True),
        {"sqlite_autoincrement": True},
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    title: Mapped[str] = mapped_column(Text)
    mode: Mapped[RecurrenceMode] = mapped_column(Enum(RecurrenceMode, native_enum=False, length=16))
    frequency: Mapped[RecurrenceFrequency] = mapped_column(Enum(RecurrenceFrequency, native_enum=False, length=16))
    interval: Mapped[int] = mapped_column(Integer)
    weekdays: Mapped[list[int]] = mapped_column(JSON)
    month_day: Mapped[int | None] = mapped_column(Integer)
    quota_count: Mapped[int | None] = mapped_column(Integer)
    start_date: Mapped[dt.date] = mapped_column(Date)
    end_date: Mapped[dt.date | None] = mapped_column(Date)
    cycle_limit: Mapped[int | None] = mapped_column(Integer)
    linked_template_id: Mapped[int | None] = mapped_column(ForeignKey("recurring_templates.id", ondelete="SET NULL"))
    linked_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    migrated_template_id: Mapped[int | None] = mapped_column(ForeignKey("recurring_templates.id", ondelete="SET NULL"))
    archived_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    creation_id: Mapped[str | None] = mapped_column(String(36))
    creation_digest: Mapped[str | None] = mapped_column(String(64))


class HabitTick(Base):
    __tablename__ = "habit_ticks"
    __table_args__ = (
        Index("uq_habit_ticks_undo_token", "undo_token", unique=True),
        Index("ix_habit_ticks_habit_day", "habit_id", "day"),
        Index(
            "ix_habit_ticks_active_task", "task_id", unique=True,
            sqlite_where=text("removed_at IS NULL"), postgresql_where=text("removed_at IS NULL"),
        ),
        {"sqlite_autoincrement": True},
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    habit_id: Mapped[int] = mapped_column(ForeignKey("habit_definitions.id", ondelete="CASCADE"))
    day: Mapped[dt.date] = mapped_column(Date)
    task_id: Mapped[int | None] = mapped_column(ForeignKey("tasks.id", ondelete="SET NULL"))
    completion_token: Mapped[str | None] = mapped_column(Text)
    removed_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    undo_token: Mapped[str | None] = mapped_column(String(36))
    reopened_task: Mapped[dict | None] = mapped_column(JSON)
