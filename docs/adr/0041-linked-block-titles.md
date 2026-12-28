# 0041. Use the Task title for linked blocks

Accepted 2026-12-28

## Context

A plan named “Outline priorities” linked to “Draft weekly plan” displayed both names when starting a timer. It was unclear which activity the user would record.

## Decision

A linked Planned Block or Actual Block takes its display name from the current Task title. Resolve the title when presenting the block. Use Task ID and Task Type to match linked work when adjusting a plan. Standalone work still uses its own optional name and the existing fallback to Task Type or unnamed activity.

Show the linked Task in place of the editable name. Keep shared context in the Task Description and session details in the block Note. Starting a recording copies the plan Note into an editable draft. The saved recording owns its copy.

## Consequences

Task renames apply to past and future linked work after refresh. Retain existing raw names for unlinking, import reconciliation, journal replay and undo. A legacy name may duplicate or contradict a Note, so never migrate it into the Note automatically. Preserve historic command payloads and revision checks. This clarifies the distinction between stored and displayed names in [ADR 0030](0030-quick-tracking-uses-the-journal-for-history-and-undo.md).
