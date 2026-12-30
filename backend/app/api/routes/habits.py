from __future__ import annotations

import datetime as dt

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from pydantic import ValidationError
from sqlalchemy.orm import Session

from app.api.routes.days import get_reporting_settings
from app.core.config import Settings
from app.db.session import get_db
from app.schemas.battle_plan import (
    HabitDefinitionPatch,
    HabitDefinitionRead,
    HabitDefinitionWrite,
    HabitsWeekRead,
)
from app.services.recurrence import habits, independent_habits

router = APIRouter(prefix="/habits", tags=["habits"])


def _error(exc: ValueError) -> HTTPException:
    message = str(exc)
    if message in {habits.NOT_TRACKED, independent_habits.UNDO_CONFLICT, "This habit was already created"}:
        return HTTPException(status_code=409, detail=message)
    status = 404 if message in {"Recurring template not found", habits.ITEM_NOT_FOUND, independent_habits.NOT_FOUND} else 422
    return HTTPException(status_code=status, detail=message)


@router.get("", response_model=HabitsWeekRead)
def read_week(
    week: dt.date | None = Query(None, description="Any date in the Calendar Week to read"),
    db: Session = Depends(get_db),
    settings: Settings = Depends(get_reporting_settings),
) -> HabitsWeekRead:
    return habits.read_week(db, week, settings)


@router.post("/{template_id}/days/{day}", response_model=HabitsWeekRead)
def tick_day(
    template_id: int,
    day: dt.date,
    db: Session = Depends(get_db),
    settings: Settings = Depends(get_reporting_settings),
) -> HabitsWeekRead:
    try:
        change = habits.tick(db, template_id, day, settings)
    except ValueError as exc:
        raise _error(exc) from exc
    week = habits.read_week(db, day, settings)
    week.undo_token = change.undo_token if change else None
    return week


@router.delete("/{template_id}/days/{day}", response_model=HabitsWeekRead)
def untick_day(
    template_id: int,
    day: dt.date,
    db: Session = Depends(get_db),
    settings: Settings = Depends(get_reporting_settings),
) -> HabitsWeekRead:
    try:
        change = habits.untick(db, template_id, day, settings)
    except ValueError as exc:
        raise _error(exc) from exc
    week = habits.read_week(db, day, settings)
    week.undo_token = change.undo_token if change else None
    return week


@router.post("/{template_id}/items/{item_id}/days/{day}", response_model=HabitsWeekRead)
def tick_item_day(
    template_id: int,
    item_id: int,
    day: dt.date,
    db: Session = Depends(get_db),
    settings: Settings = Depends(get_reporting_settings),
) -> HabitsWeekRead:
    try:
        habits.set_item_checked(db, template_id, item_id, day, True, settings)
    except ValueError as exc:
        raise _error(exc) from exc
    return habits.read_week(db, day, settings)


@router.delete("/{template_id}/items/{item_id}/days/{day}", response_model=HabitsWeekRead)
def untick_item_day(
    template_id: int,
    item_id: int,
    day: dt.date,
    db: Session = Depends(get_db),
    settings: Settings = Depends(get_reporting_settings),
) -> HabitsWeekRead:
    try:
        habits.set_item_checked(db, template_id, item_id, day, False, settings)
    except ValueError as exc:
        raise _error(exc) from exc
    return habits.read_week(db, day, settings)


@router.get("/definitions", response_model=list[HabitDefinitionRead])
def list_definitions(db: Session = Depends(get_db)) -> list[HabitDefinitionRead]:
    return independent_habits.definitions(db)


@router.get("/definitions/{habit_id}", response_model=HabitDefinitionRead)
def read_definition(habit_id: int, db: Session = Depends(get_db)) -> HabitDefinitionRead:
    try:
        return independent_habits.definition(db, habit_id)
    except ValueError as exc:
        raise _error(exc) from exc


@router.post("/definitions", response_model=HabitDefinitionRead, status_code=201)
def create_definition(body: HabitDefinitionWrite, db: Session = Depends(get_db)) -> HabitDefinitionRead:
    try:
        return independent_habits.create_definition(db, body)
    except ValueError as exc:
        raise _error(exc) from exc


@router.patch("/definitions/{habit_id}", response_model=HabitDefinitionRead)
def edit_definition(
    habit_id: int, body: HabitDefinitionPatch, db: Session = Depends(get_db),
) -> HabitDefinitionRead:
    try:
        return independent_habits.edit_definition(db, habit_id, body)
    except ValidationError as exc:
        raise HTTPException(422, detail=exc.errors(include_context=False, include_input=False, include_url=False)) from exc
    except ValueError as exc:
        raise _error(exc) from exc


@router.delete("/definitions/{habit_id}", status_code=204)
def archive_definition(habit_id: int, db: Session = Depends(get_db)) -> Response:
    try:
        independent_habits.archive(db, habit_id)
    except ValueError as exc:
        raise _error(exc) from exc
    return Response(status_code=204)


@router.post("/{template_id}/undo/{token}", response_model=HabitsWeekRead)
def undo_tick(
    template_id: int,
    token: str,
    db: Session = Depends(get_db),
    settings: Settings = Depends(get_reporting_settings),
) -> HabitsWeekRead:
    try:
        habit_id = -template_id if template_id < 0 else independent_habits.migrated_id(db, template_id)
        if habit_id is None:
            raise ValueError(independent_habits.UNDO_CONFLICT)
        day = independent_habits.undo(db, habit_id, token, settings)
        return habits.read_week(db, day, settings)
    except ValueError as exc:
        raise _error(exc) from exc
