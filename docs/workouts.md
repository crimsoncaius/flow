# Track strength workouts in Flowbox

## Enable Workouts

1. Open **Settings → Plugins → Workouts**. On mobile, open **More → Settings** and choose **Plugins → Workouts** under **Planner**.
2. Choose **Create exercise/gym** or select an existing Task Type. Choose kilograms or pounds and enable Workouts.
3. Open **Workouts** below Habits in the web sidebar or under **More** on mobile. Use **Edit shortcuts** to change its position.
4. In Workout settings, link more Task Types if needed. The first type is the default. Tracking any linked type or one of its children creates a workout, even if you record no sets. Rename the type in **Task Types**. The link follows its ID through renames and merges.

The plugin starts off for each account. Enabling it includes existing matching activities. Disabling it hides the feature and leaves the exercise history, Task Types and recorded time in place. Re-enable it to see the history again.

## Record a session

On Android and iPhone, tap **Start empty workout** to start logging immediately. Flowbox uses the first linked Task Type and labels the session Morning Workout, Afternoon Workout or Evening Workout using the start time in your reporting time zone. Starting from a template uses its name. Existing session names stay intact. If another timer is running, confirm the switch. Select **Use planned workout** to keep a link to a matching planned block.

**Repeat previous workout** copies the exercises you performed and opens them with no recorded sets. **Quick repeat** groups recent workouts by template or by the exercise IDs you used. A shared name like Morning Workout can appear more than once. Look at the exercises and date to choose the right one.

On the web, choose **Start workout** and enter a name. Repeat copies the exercise list. Web shortcuts group recent workouts by name.

Add one or more exercises. Use a custom exercise for a machine or variation you want to track separately. Only confirmed sets change workout totals. On the web, open a saved set to correct it.

### Reuse a template on mobile

1. Finish a workout, reopen it and choose **Workout options → Save as template**. Name the template. It keeps the exercises and sets you confirmed, including warm-ups, with their original measurements and units. Notes, timestamps and skipped rows stay out of the template.
2. Choose **Start from template** and tap the plan. Every planned row starts unchecked. Adjust its values, confirm the sets you perform and leave skipped rows unchecked. You can add exercises, choose **Replace exercise** on an exercise without completed sets or remove one. Each of these changes belongs to this session.
3. **Finish** leaves the original template intact. If you want to keep your changes, reopen the finished workout. In **Workout options**, choose **Update template** to change future starts or **Save as new template** to create another plan. If someone updated the template since you started, save a new copy to preserve both versions.

### Log sets on mobile

1. Each active exercise starts with an editable row. If available, it suggests measurements from the previous workout. Enter weight and reps directly, or use the exercise's own fields for time, assistance or separate sides.
2. Tap **+ Add set** below the rows as many times as you need. You can prepare several sets before logging any of them. Each new working row suggests the matching previous set when available, then falls back to the latest working set in this workout or the first previous working set.
3. Tap a **Previous** value beside an editable row to copy its measurements. Choose **Add warm-up set** in the exercise menu to start a warm-up with empty measurements.
4. Tap the outlined check to complete a set. Tap the filled check again to uncheck that set. Its measurements stay editable in the same row. Change them if needed, then tap the check to confirm again. Unchecking stops automatic rest only if that set started it.
5. Swipe left to delete a row entirely. A full swipe removes it immediately. Deleting a local draft affects only this device. Deleting a planned or recorded set updates the saved workout.
6. Tap the timer next to **Add set** to start that exercise's configured rest. The chart button by the exercise name opens its history. Returning from the chart keeps your draft rows. Confirm any sets you want to keep before leaving the workout.

On the web, tap a **Previous** value to copy its measurements into a new set. Adjust weight or reps with the minus and plus controls, then confirm.

On mobile, **Previous** matches working rows in order with completed working sets from the last comparable session. Warm-ups are skipped. Unchecking a row keeps its comparison in place. Template rows keep their positions. New sets are recorded in the order you confirm them. The mobile summary shows duration and the number of completed sets, including warm-ups. Volume remains available in exercise charts.

Start **Rest** manually or turn on automatic rest in Workout settings. The timer and alert preferences belong to the device. Sound and vibration are separate choices, shared by every tab of one browser. Default and per-exercise rest accept 0 to 86,400 seconds. Background alerts depend on notification permissions and operating system scheduling. A suspended browser tab can delay a web alert.

**Finish** stops tracking. On mobile, it ends the rest timer and returns to the workout list as soon as the change is saved on the device. If you have unconfirmed entries, you can cancel Finish to keep editing or finish without them. Untouched suggestions and planned rows do not trigger this warning. Reopen the workout and edit its details to add notes or mark it partial. On the web you can also edit its name in the summary. If another activity interrupts training, continue within two hours or merge the sessions later. Only linked training intervals count toward duration. Explicitly finishing closes the session.

- If you change an activity to an unrelated type, its saved exercises remain available. Restore the linked type, link another time entry or keep the records detached. Reconnecting to a single time entry without exercises combines notes and keeps any Habit credit.
- Discarding keeps the time by default. Choose deletion of recorded time only if you also want to remove the linked intervals. If a linked Actual Block changes after the Assistant prepares a deletion review, the workout and its time stay in place. Ask the Assistant again to review the current recordings.
- Habit credit is optional. Choose a Habit, a minimum duration (20 minutes by default) and whether time-only sessions qualify. Credit uses the existing Habit rules and can complete associated Tasks. Editing history does not award credit.
- After an initial sync, queued changes retain their original times and identifiers across app restarts. Reconnect the same account to sync them. If another device merged the selected Task Type, the workout follows the surviving type as long as it is linked to Workouts or falls under a linked type. Review conflicting edits before retrying. The review compares every field of a conflicting set and every setting in a settings change. An open settings form keeps your edits while another device saves. If both changed the same setting, the save is held for review. Changes to different settings are combined. For a deletion it lists the work that will be lost, marks what arrived since you confirmed and states whether recorded time is also deleted. Retry applies only to the version on screen. Later changes need another review. Opening the hosted site from a cold browser still requires access to the app and account.

## Read progress

**Overview** shows the current week, recent workouts and records. The set total includes completed warm-ups. Choose a day to see every finished session for that date in the reporting time zone.

**History** previews up to three exercises from each finished or disconnected workout. Each preview shows the working-set count and a **Top set**. This is the heaviest load, or the least assistance for assisted movements. Reps break ties. Bodyweight exercises use the most reps and timed exercises use the longest duration. The preview preserves the original unit even when the workout mixes kilograms and pounds.

Choose **Show all** to clear the day filter. To add a missing session, select a past date and choose **Log past workout**. Review the suggested 09:00–10:00 interval before saving.

**Exercises** supports names and aliases. Choose **Recent** or **Frequent** to narrow the library to exercises with recorded working sets in past sessions. Use **Filters** for equipment and muscle group. Repeating a list of exercises only affects frequency once you log working sets and finish the session.

On Android and iPhone, choose an exercise and open **History**. See when you last performed it and how many distinct days you trained it this month. Choose a marked day to see the workout name, best set and all confirmed sets. A confirmed warm-up counts as a training day. A skipped exercise and unchecked sets never count. Historical entries use the workout date when the set was entered later. Confirmed sets during a workout that spans midnight use their actual date in your reporting time zone.

Open **Progress** on mobile or select an exercise on the web. Choose a period and a measure above its chart. Select a point to inspect the workout and its change from the preceding point in that period. **Frequency** groups workouts by week starting Monday and opens the latest workout that week. On web, use the arrow keys to move between points. Compare the same exercise ID for like-for-like results. The [progress service](../backend/app/services/workout_progress.py) converts loads to the reporting unit.

Completed non-warm-up sets contribute to working totals. Missing measurements do not create strength records. Volume is load times reps for total load, twice that for paired per-hand loads, and load times the sum of both sides for unilateral work. Bodyweight, assistance, added load and time are kept separate from total lifted volume. Estimated one-rep maximum uses the recorded single or the Epley estimate for 2–10 reps on compatible lifts.

Export a CSV from Workout settings. The account export also includes saved workouts, templates, custom definitions, intervals and settings when the plugin is disabled. Account deletion includes the workout data.

## API and tools

[Migration 056](../backend/alembic/versions/056_workouts.py) adds an optional JSON document to each owner's Activity State. The [service](../backend/app/services/workouts.py) stores settings, revision, operation receipts, custom exercises, templates and workouts keyed by UUID. Each workout stores ordered exercises, ordered sets and the sources of its [Actual Blocks](../backend/app/services/workout_activity.py). The existing activity journal controls the clock. Its lock covers both writes. A matching block without exercise details appears as a time-only workout.

The [built-in exercise library](../backend/app/services/exercise_library.py) uses original definitions. It has no third-party dataset or attribution requirement.

The [schema](../backend/app/schemas/workouts.py) defines command fields. `GET /activity/workouts` returns settings, linked type choices, matching plans, the exercise library and workout history. `POST /activity/workouts` accepts one command and returns the updated snapshot. `GET /activity/workouts/export.csv` returns the CSV. The Assistant and MCP connector use the same service. Only the interactive app can configure the plugin, manage workout templates or substitute an exercise in place.

Read with `read_workouts` before submitting `record_workout`. Use the latest `revision` and a new UUID `operation_id` for each intent. For transport retries, resend the original body unchanged. For a new, identical set, use a new ID. If two clients edit the same set, reload and review the new values before retrying. Independent set additions can arrive after the workout stops without restarting it.

| Action | Fields |
| --- | --- |
| configure | App only. Supply a partial `settings` object. First activation accepts `enabled` with `create_type` or `task_type_ids`. |
| start | Optional `name`, `task_type_id`, `planned_block_id`, `repeat` or `resume`. Use an offset-aware `at` for an earlier start. To switch, confirm the current activity and include its ID in `expected_current`. |
| start from template | App only. Use `start` with `template_id`, `template_version` and a fresh `planned_ids` UUID for each planned set in order. For mobile repeats use `repeat` with `performed_only` instead. |
| save_template | App only. Supply `workout` and either a new `name` or its original `template_id` and `template_version`. An update requires that version to still be current. |
| replace | App only. Supply `workout`, `exercise` and the `replacement` ID. The original must have no confirmed sets. |
| historical | Include offset-aware `start` and `end` in a free interval. Include `exercise` and `sets` to record a batch with the workout. |
| finish, discard | Supply `workout`. Discard keeps time unless `delete_time` is true. |
| merge, relink | Merge `workout` with `other`. Relink a detached workout with `restore_type` or an `attach` block ID. |
| create | Supply `custom` with name, equipment, mode and optional muscle and aliases. |
| add, move, remove | Supply `workout` and `exercise`. Add accepts `exercises` for a batch. Move uses a zero-based `position`. |
| log | Supply `workout`, `exercise` and ordered `sets`. Set `add_if_missing` to add a library exercise with its first sets. A set can contain weight, unit, reps, left_reps, right_reps, seconds, kind, notes and done. |
| edit, delete | Supply the exercise and workout IDs, `set_id` and the observed `expected_set`. Edit takes a single full replacement in `sets`. Omit the server's `completed` field from the replacement. |
| update | Supply `workout` and any of `name`, `notes` or `partial`. Include `exercise` for exercise notes. Omit `notes` to preserve them. Empty or whitespace-only text clears them. |

While the plugin is enabled, Assistant tracing omits model payloads and response text to keep workout history out of telemetry. The Assistant presents a confirmation card for changes. With review-later enabled, logging or correcting sets in the active workout can save immediately with Undo. An external connector needs a write grant and must confirm destructive actions with the user.

The Assistant checks each action before offering a review or logging sets immediately. Use `exercise` for a single exercise and `exercises` only to add a batch. A past workout can include one exercise with its sets. Conflicting selectors and fields that the action would ignore require a new request.

For a live start, the Assistant accepts `start` as an alias for `at`. If both are present they must identify the same instant. The review and receipt show that time for both starting and switching. Without an explicit time, tracking starts on confirmation. A review that clears notes names the workout or exercise affected. If an older pending review leaves out an effect, ask for a fresh review.

## Verify a workout

On both mobile apps, start empty, add bench and row, confirm a set of each and finish. Reopen the workout and save it as a template. On a different day start from that template, confirm bench, replace row with squat and skip squat. Finish, refresh and check that bench shows both dates while row shows only its first date and squat shows neither. Check that the original plan still includes row. Save a new copy and confirm only the performed sets appear in it. Explicitly update the copy after logging a new set and check both templates again after refresh.

On Android and iPhone, repeat a workout with bench sets of 70 kg × 10, 72.5 kg × 8 and 75 kg × 6. Tap **Add set** twice. Check the three previous measurements and zero logged sets. Change the third row to zero reps, open the chart and return. Check that the invalid draft stays visible and its check is disabled. Add a 40 kg × 8 warm-up. Confirm the second row. Only 72.5 kg × 8 should be logged. Confirm the warm-up and then 70 kg × 10. Check the header shows duration and three completed sets. Check that the exercise card has no working-set, rep or volume subtotal beneath the rows. Start exercise rest, cancel Finish, then finish without the remaining draft. Read the saved workout and verify all three sets in confirmation order, a closed interval and no extra set.

In a separate test workout, tap the filled check on the second of three logged sets. Verify that the count drops to two, the same row becomes editable with its measurements intact and the other rows stay in place. Change the reps and confirm. Verify that the same set ID is updated and the count returns to three. Then swipe left on the second set and on the first of two drafts. Check that the remaining rows renumber and keep their values, the count falls to two and only the two remaining logged sets sync. Reopen the workout and verify that their IDs and order are unchanged.

In a long workout, scroll to a lower exercise and check and uncheck a set. The exercise should stay in place throughout sync, with no extra Undo button in the footer. Offline and failed saves should still show sync status.

The [Android swipe test](../android/app/src/androidTest/java/com/timebox/android/ui/workouts/WorkoutDetailTest.kt) creates its own rows. For the [iPhone swipe test](../ios/TimeboxUITests/WorkoutUITests.swift), start a [separate Dev fixture](../ios/Testing/README.md) and use New User. Enable Workouts and start **Swipe test**. Add only Barbell bench press and confirm 70 kg × 10, 72.5 kg × 8 and 75 kg × 6 in that order. Leave it active. Run the following with the fixture port and an isolated simulator. The test deletes the middle set.

```sh
TEST_RUNNER_TIMEBOX_WORKOUT_FIXTURE_PORT="$FIXTURE_PORT" python3 scripts/mobile_queue.py sim "$SIMULATOR_ID" xcodebuild -project ios/Timebox.xcodeproj \
  -scheme TimeboxDev -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
  -parallel-testing-enabled NO -only-testing:TimeboxUITests/WorkoutUITests test
```

Use a disposable planner with Activity Tracking enabled. Never point the tests at a personal planner. Follow the [local setup](../README.md#run-locally) and [mobile verification steps](../AGENTS.md#verification).

1. Enable Workouts in a new planner. On the web start Push. On mobile start empty. Log bench at 70 kg for 10, 9 and 8 reps. Log dumbbell shoulder press at 20 kg per hand for 10 and 9 reps.
2. Disconnect during logging, reopen and reconnect. Check that each set appears once. Finish and check the duration in Day.
3. Use **Quick repeat** for that workout on a later day. Confirm bench shows the earlier values. Copy a previous set, adjust the reps and check that the totals only change on confirmation. Log 70 kg for 10, 10 and 9 reps. Compare the two sessions. Bench increases by 2 reps and 140 kg.
4. On a local synthetic single-user API at port 18371, run `uv run --frozen --project plugins/timebox python tests/mcp/workout_review.py` from the root. For the synthetic Alice Dev account at port 18054, set `WORKOUT_REVIEW_DEV=1`. This changes the second bench set of the earlier session to 10 and repeats the same command. Check for three sets, 1,960 kg, and a difference of 1 rep and 70 kg on both clients.
5. From Overview, choose a recorded date. Check the top set, open a workout and return to History. Check the selected date and clear it with **Show all**. In Exercises, check **Frequent** and open the bench volume chart. Check that the latest value shows a 70 kg increase, select the earlier point and return to the filtered list.
6. Switch accounts and check that the second planner has its own plugin setting and history.
7. In a fresh planner, create the Task Types Gym and Strength. Enable Workouts with Gym linked. Open Workouts, go offline, start a workout and log two sets. On another device, merge Gym into Strength. Reconnect and check that one workout appears under Strength with the original start time and both sets in order. For a start already held for review, choose **Review pending change → Retry change**.
8. Open a workout on two clients. Repeat this step with web, Android and iPhone as the first client. Leave **Remove exercise** or **Discard workout** open in the first while the second adds a set note. Wait for a refresh, then confirm. Check that the note is still saved and appears under **Review pending change**. On mobile, swipe a recorded set away offline, change the same set on the web and reconnect. Check that the newer set is held for review. On the web, repeat with an open set edit while the second client clears **Completed**. The review should show both values. Discard a workout offline, then change only its recorded time in Day on the second client. Reconnect and check that the discard is held. The [web](../frontend/src/features/workouts/WorkoutConflicts.test.tsx), [Android](../android/app/src/test/java/com/timebox/android/data/workouts/WorkoutReviewTest.kt) and [iPhone](../ios/TimeboxTests/WorkoutStoreTests.swift) tests cover the stale confirmation and set conflict.
9. Open Workout settings on two clients. Repeat with web, Android and iPhone as the first client. Change **Rest** in the first and leave the form open. Save a different rest time and weight unit on the second, wait for a refresh, then save the first. Check that the newer rest time is still saved, that **Review pending change** shows both values and that the unit survives Retry. On iPhone, change the unit and an exercise rest time, go back and save. Both should persist. Set the Habit minimum to 360 minutes and rest to 3,615 seconds on web, then check that each iPhone stepper moves from those values. In two browser tabs, enable **Sound** in one and **Vibration** in the other. Both should stay on after a reload.

Run the following from the repository root. The browser test needs an empty synthetic planner on the specified web origin. It performs its own correction.

```sh
(cd backend && DATABASE_URL=sqlite:///:memory: uv run --locked --extra dev --extra eval --extra hosted python -m pytest tests/test_workouts.py tests/test_workout_plugin.py tests/test_workout_templates.py tests/test_workout_type_merge.py)
(cd frontend && WORKOUTS_REVIEW_URL=http://localhost:15371 npm run e2e -- --config workouts-local.config.mjs)
uv run --isolated --frozen --project plugins/timebox python -m unittest discover -s tests/mcp
```
