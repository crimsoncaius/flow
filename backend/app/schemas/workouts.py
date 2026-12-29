from decimal import Decimal
from typing import Annotated, Literal
from uuid import UUID

from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, model_validator

Name = Annotated[str, Field(min_length=1, max_length=100)]
Unit = Literal["kg", "lb"]
Rest = Annotated[int, Field(ge=0, le=86400)]
Mode = Literal["total", "per hand", "unilateral", "bodyweight", "added", "assisted", "seconds"]
Reps = Annotated[int, Field(gt=0, le=100000)]


class Fields(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True, allow_inf_nan=False)


class Exercise(Fields):
    name: Name
    aliases: list[Name] = Field(default_factory=list, max_length=20)
    equipment: Name
    muscle: str = Field("", max_length=100)
    mode: Mode


class Preferences(Fields):
    enabled: bool = False
    task_type_ids: list[int] = Field(default_factory=list, max_length=100)
    unit: Unit = "kg"
    names: list[Name] = Field(default_factory=lambda: ["Push", "Pull", "Legs"], max_length=50)
    rest_seconds: Rest = 90
    auto_rest: bool = False
    rest_overrides: dict[Name, Rest] = Field(default_factory=dict, max_length=2000)
    increment: float = Field(2.5, gt=0, le=10000)
    habit_id: int | None = None
    habit_minutes: int = Field(20, ge=0, le=1440)
    habit_time_only: bool = True


class Configuration(Preferences):
    create_type: str | None = Field(None, min_length=1, max_length=500)


class Set(Fields):
    id: UUID | None = None
    weight: Decimal | None = Field(None, ge=0, max_digits=9, decimal_places=3)
    unit: Unit = "kg"
    reps: Reps | None = None
    left_reps: Reps | None = None
    right_reps: Reps | None = None
    seconds: int | None = Field(None, gt=0, le=86400)
    kind: Literal["working", "warm-up", "drop", "failure"] = "working"
    notes: str = Field("", max_length=2000)
    done: bool = True

    def validate_mode(self, mode: Mode):
        split = self.left_reps is not None or self.right_reps is not None
        if split and (mode != "unilateral" or self.reps is not None):
            raise ValueError("Use a shared repetition count or separate sides for a unilateral exercise.")
        if mode == "seconds" and (self.weight is not None or self.reps is not None):
            raise ValueError("Enter a duration for a timed exercise.")
        if mode == "bodyweight" and self.weight is not None:
            raise ValueError("Choose a weighted variation to enter a load.")
        if mode != "seconds" and self.seconds is not None:
            raise ValueError("Only timed exercises accept seconds.")


class RecordedSet(Set):
    completed: AwareDatetime | None = None


Action = Literal[
    "configure",
    "start",
    "historical",
    "finish",
    "discard",
    "merge",
    "relink",
    "create",
    "add",
    "remove",
    "move",
    "log",
    "edit",
    "delete",
    "update",
]


class Command(Fields):
    operation_id: UUID
    revision: int = Field(ge=0)
    action: Action
    settings: Configuration | None = None
    workout: Name | None = None
    exercise: Name | None = None
    add_if_missing: bool = False
    exercises: list[Name] = Field(default_factory=list, max_length=100)
    custom: Exercise | None = None
    set_id: str | None = None
    sets: list[Set] = Field(default_factory=list, max_length=100)
    expected_set: RecordedSet | None = None
    name: Name | None = None
    notes: str | None = Field(None, max_length=2000)
    partial: bool | None = None
    repeat: str | None = None
    resume: str | None = None
    other: str | None = None
    position: int | None = Field(None, ge=0)
    start: AwareDatetime | None = None
    end: AwareDatetime | None = None
    at: AwareDatetime | None = None
    attach: int | None = None
    task_type_id: int | None = None
    planned_block_id: int | None = None
    expected_current: int | None = None
    delete_time: bool = False
    restore_type: bool = False

    @model_validator(mode="after")
    def validate_command(self):
        if (self.action == "configure") != (self.settings is not None):
            raise ValueError("Only configure accepts and requires settings.")
        if self.add_if_missing and (self.action != "log" or not self.exercise):
            raise ValueError("Choose an exercise to add when logging sets.")
        if self.sets and self.action == "historical":
            if not self.exercise or self.repeat:
                raise ValueError("Choose one exercise for the historical sets.")
        elif self.sets and self.action not in ("edit", "log"):
            raise ValueError("Log sets separately after adding the exercise.")
        if self.action in ("edit", "delete") and not self.set_id:
            raise ValueError("Select a set first.")
        if self.action == "edit" and len(self.sets) != 1:
            raise ValueError("Edit one set at a time.")
        if self.action == "log" and not self.sets:
            raise ValueError("Provide at least one set.")
        if self.resume and (self.repeat or self.action != "start"):
            raise ValueError("Resume an interrupted session or repeat its exercises.")
        if self.action == "historical" and not (self.start and self.end and self.start < self.end):
            raise ValueError("Provide a completed time range.")
        return self


class AppCommand(Command):
    """Template changes are app actions. Keep the Assistant's reviewed command schema separate."""

    action: Action | Literal["save_template", "replace"]
    template_id: Name | None = None
    template_version: int | None = Field(None, gt=0)
    planned_ids: list[UUID] | None = Field(None, max_length=10000)
    replacement: Name | None = None
    performed_only: bool = False

    @model_validator(mode="after")
    def validate_template(self):
        if (self.template_id is None) != (self.template_version is None):
            raise ValueError("Choose a template and its version together.")
        if self.template_id and self.action not in ("start", "save_template"):
            raise ValueError("Choose a template when starting or saving a workout.")
        if self.action == "save_template" and (not self.workout or bool(self.name) == bool(self.template_id)):
            raise ValueError("Name a new template or choose the template to update.")
        starting = self.action == "start" and self.template_id is not None
        if starting != (self.planned_ids is not None) or (starting and (self.repeat or self.resume)):
            raise ValueError("Start from one template with a fresh ID for each planned set.")
        if self.performed_only and (self.action != "start" or not self.repeat):
            raise ValueError("Choose a workout to repeat.")
        if (self.action == "replace") != (self.replacement is not None):
            raise ValueError("Choose a replacement exercise.")
        return self
