# The Task owns the Task Type of linked Planned Blocks

Revised 2026-12-29. This replaces the previous rule that a Planned Block could override its Task after creation.

## Decision

A standalone Planned Block owns its Task Type. A linked Planned Block inherits the Task’s current type on creation or when linked to a different Task. An unclassified Task stays unclassified and supplies the reserved `unspecified` type to the block. Unlinking keeps the block’s saved type and makes it editable.

When a Task’s type changes, update its future, unstarted Planned Blocks in the same transaction. Compare the scheduled start to the current instant in the reporting time zone, including exact and overnight intervals. Skip any plan with a linked recording, even if recording started early. At the scheduled start the saved type becomes historical. Keep active and past plans, all Actual Blocks and their correspondence intact. Editing a recurring series follows the existing occurrence eligibility rules first.

Do not sweep old overrides on deployment. Existing snapshots stay intact until a new link or an eligible Task type change. A note or time edit alone cannot change classification. New plans and links ignore stale type selections from older clients. Reject a direct attempt to change the type of an already linked plan. Block edits never write back to the Task.

## Interaction

Show the saved type as text on a linked Planned Block. Offer **Edit on task** for an editable Task. Standalone plans retain their picker. Starting from either plan uses the saved type without a picker. Unplanned tracking stays editable. Use the block Note for specific work within the same Task.

## Related decisions

[ADR 0035](0035-agent-task-type-inference.md) covers automatic classification. A linked plan never asks for separate inference. [ADR 0041](0041-linked-block-titles.md) covers names. The Task title remains live even where the historical type is fixed.
