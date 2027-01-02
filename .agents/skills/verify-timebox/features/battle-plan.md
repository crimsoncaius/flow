# Tasks

Create a project and add a task to its To Do column so it stays in the right place when the board reloads.

On mobile, open Tasks with fresh preferences and include an unassigned task and one in a project named Alpha. Verify General comes first, followed by Alpha. In **Display**, choose **Group by → None** and manual order. Reopen Tasks and check that headings stay hidden and manual reordering works.

## Sub-features

- `battle-plan.project-task` checks project and task creation through the board and persisted project membership.
- `battle-plan.readiness` uses Active status to add an existing task to Day's Ready to Plan queue. See [Day planning](day-planning.md).

## How to get to it (user POV)

- Select **Tasks** in the main navigation or load `/battle-plan` directly. Create a project using the plus button beside **Projects**. Select the project and use the add control in **To Do**.
- Open a task and change its status to **Active**. A shared task link goes directly to `/battle-plan?task=<task ID>`.

## Driving it with Playwright

Preconditions: the stock empty database, a fresh browser context and a desktop viewport.

- **Project task:** run `.agents/skills/verify-timebox/scripts/with-timebox .agents/skills/verify-timebox/scripts/battle-plan.mjs` from the root. The helper uses the `Tasks` link, `New project` button, `Name` field and `Save project` button. It selects `Verification project`, opens `Add To Do task` in the `To Do tasks` region, fills `Task title` in the `New task` form and clicks `Add task`.
- **Proof:** after reload, `Review the weekly plan` still appears in the project's `To Do tasks` region. Read the card's `data-task-id` and compare `GET /api/tasks/<id>` with the saved project's ID from `GET /api/projects`.
- **General:** select **General** and click **New task** in the header. Fill **Task title** and choose **Add task**. Reload and confirm the task remains in General under To Do. Read its ID from the card and check `GET /api/tasks/<id>` for `project_id: null` and `status: "open"`.
- **Existing task:** click the matching `article[data-task-id]` (or open its shared URL) and confirm the `Task details` dialog shows the task's title before selecting `Active` in `Status` and saving.

## Gotchas

- A narrow browser hides the project sidebar behind `Lists & projects`. Use that entry point when verifying the narrow layout.
- Scope selectors to `To Do tasks` or `New task` so similarly named buttons in other columns do not match. Each packaged run starts with a fresh database so the sample names are unique.
