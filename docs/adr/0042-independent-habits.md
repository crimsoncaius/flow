# Habits own their schedules and history

This revises [ADR 0015](0015-habit-ticks-are-backdated-task-completions.md) for whole-series Habits. [Checklist Items](0016-checklist-items-can-be-habits.md) still use the checked state of their Subtasks.

A Habit can outlive a task or exist without one. Store its rule in `habit_definitions` and each dated check in `habit_ticks`. A unique optional link pairs a Habit with one Recurring Task Series. Neither side inherits later rule or title edits from the other.

## Completion and Undo

A check records one dated fact. When linked work is due, the same transaction completes one occurrence or session, preferring an active session. A completed task can also supply a check. Scheduled Habits count once per day and quota checks count individually. The link starts sharing completions when created. It leaves existing history untouched.

The check records which task it changed. Undo uses a single-use token to reverse that check and any paired completion. Conflicting edits reject Undo. Unlinking, ending a series or archiving a Habit detaches the paired records so later changes on either side leave the other history intact.

## Compatibility and rollout

Run migration 062 before serving the updated clients. It copies opted-in schedules and their recorded completions, remaps workout credit and reminders, and retains the occurrence ledger. Checklist Item groups keep their original keys. In multi-account installations both tables use owner-scoped constraints and row-level security.

Definition endpoints use positive Habit IDs. Existing week, calendar, reminder and recording interfaces use a negative `template_id` for an independent Habit. Positive IDs still address legacy series and checklist groups. Clients pass the week key through without changing its sign. The separate `linked_template_id` identifies a linked series.

Take a database backup before migration. Downgrading drops independent definitions and checks. Restore a backup to recover them.
