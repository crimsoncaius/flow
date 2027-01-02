# Day, Recurring Tasks and Habits verification

Run these commands from the repository root on a Mac with Xcode 16 or later.

## Fast checks

The Day tests in TimeboxCore run without a simulator, backend or model provider.

~~~sh
python3 scripts/mobile_queue.py run swift test --package-path ios/TimeboxCore --filter '(DayPlanning|DayViewport)'
~~~

They cover the reporting clock and Monday boundary, skipped and repeated hours, the instant under a pinch, day swipes, short and overnight cards, per-session list and scroll restoration, staged placements, stale edits, exact intervals, Task Type defaults, Assistant answers and the next available slot.

## Disposable API journeys

The [account verification runner](verify_account.py) runs these journeys through the Swift package with `TIMEBOX_DAY_FIXTURE=1`. To run them without a simulator, follow the prerequisites in [the iPhone fixture guide](README.md) and start a fresh disposable fixture. The tests share New User and run serially. The proxy needs port 18268 and the API needs 18269.

~~~sh
backend/.venv/bin/python ios/Testing/fixture.py serve --port 18268
~~~

After the server reports it is ready, run the following command in a second terminal.

~~~sh
TIMEBOX_DAY_FIXTURE=1 python3 scripts/mobile_queue.py run swift test --package-path ios/TimeboxCore --filter DayFixtureTests
~~~

The [Day test](../TimeboxCore/Tests/TimeboxCoreTests/DayFixtureTests.swift) commits a one-minute placement and a second date together. A fresh reader verifies both dates, saves a Supporting Note and attempts a stale deletion. The test moves the saved interval across midnight and signs in again to verify its projections. A conflicting second placement must leave the first date untouched. The final checks cover deletion on both dates and an explicit Task Type override.

The [routine tests](../TimeboxCore/Tests/TimeboxCoreTests/DayRoutineFixtureTests.swift) use the app’s [request builders](../TimeboxCore/Sources/TimeboxCore/RecurringDraft.swift). They read the reporting date from the server and cover these journeys alongside [per-item exceptions](../TimeboxCore/Tests/TimeboxCoreTests/RecurringHabitTests.swift).

1. Preview a daily series that starts yesterday, require backfill confirmation and verify today’s preplanned block. Check a single item yesterday, rename it and read the original tick from a fresh session. Tick the whole Habit today, verify the calendar, undo the tick, stop tracking the Habit and check pause, resume, end and deletion.
2. Occupy a slot before creating a recurring series. Add the unscheduled occurrence to Ready to Plan and verify its eligibility through a fresh planner snapshot.
3. Record three sessions for a daily quota of two and remove the extra session. Complete and undo a weekly Session Task, then change the series to monthly.
4. Save a series-wide Habit switch and different per-item choices in a single change. Check both the weekly Habit view and the recurring template from a second session.

Press **Ctrl+C** in the fixture terminal to discard the temporary database. For parallel checks, choose another free port pair, pass the lower port to the fixture and set TIMEBOX_DAY_FIXTURE_PORT to that same port for the test. The test connects only to loopback.

## iPhone interaction checks

[DayPlanningStoreTests](../TimeboxTests/DayPlanningStoreTests.swift) cover the account-backed view model. The [layout test](../TimeboxUITests/DayLayoutUITests.swift) checks 44-point header controls, separate timeline and task columns, placing a Task and discarding the draft, the disabled action on an unchanged block, and a five-minute adjustment. **Keep editing** retains the new range. **Discard changes** restores the original. For hands-on checks, [populate a synthetic Day](../README.md#review-a-populated-day).

1. Scroll to a late block, pinch to zoom, hide tracking and switch to Tasks. Returning to Day should retain the date, scroll position and zoom. The tracking status button restores the controls. Visibility survives an app relaunch. The account's visited dates and scroll positions expire with its session.
2. Verify that gaps between Actual Blocks and after the last block have no Log prompts in the timeline or list. Tap the sliders on Day and check that **Week strip**, **Activity Tracking**, **Reset zoom** and **Done** are visible. Tap **More options (…)** and enable **Show blocks as a list**. Select a short standalone Planned Block. Check that **Start** and **End** lead directly into the recording options or block details, with no adjustment row or Task link button. Tap either time and change the minute using the wheel. Check the same path with VoiceOver. A repeated time should announce the second occurrence.
3. Turn on a larger accessibility text size and Reduce Motion. Check date navigation, the Plan Task picker, a Supporting Note, time controls and the Close accessibility action. The list appears automatically.
4. Choose **Plan**, select an Active Task and tap **Set time**. The editor’s **Done** returns to the plan with a dashed preview. **Cancel → Discard placements** restores the original timeline. Repeat with a drag onto an empty slot and save with the header’s **Done**. Compare the saved interval with Android using the same account.
5. On **Habits**, tap **Add habit** and check the full date. A December start should show a localized month name. **Repeat** expands the sheet. Cancel without changing anything. **Create habit** should stay disabled while the name is empty.
6. On a Day with a current plan, **Start** begins tracking it. Open **Focus → Notes**, check whether the field is the Task Description or a Supporting Note, then cancel. **Exit Focus** should leave tracking active. In **Switch**, choose **Custom** and compare the preview with later plans. Cancel and choose **Stop**. Tap an earlier point in the timeline, verify the proposed interval and choose **Now** to reset it. Stop from just one device and check the other catches up.
7. In a scripted Assistant session, use a time-range question. Find the next slot. Turn the Start wheel and check the draft moves with the same duration, then turn End and check the duration pill follows. Dismiss. No planner command should be queued. Repeat with Schedule, inspect the saved block, then use the server-provided Undo action. See [Q19](../../docs/ios/verification.md) for recovery checks.

## Edit time on the Day timeline

Use the same synthetic account on Android and iPhone. Choose a past hour with room in both lanes. Leave list view and Plan mode.

1. Note the first visible time and tap a ten-minute gap in Planned. Verify that the date and tracking controls fade away together as the timeline moves up. On dismissal, verify the controls return and the original time stays at the top. Repeat with reduced motion enabled to check the immediate transition. Check that the draft fills the gap and both lanes remain visible. Swipe the small sheet down to cancel and repeat in a wider gap.
2. Drag the top-left handle. Only the start should change. Check that the sheet eases down and back up on release, including when reversing mid-transition. With Reduce Motion enabled the sheet should switch immediately. Check the reduced sheet shows the live range at the same size as before on the left and duration on the right. Drag the bottom-right handle to make a 1 hour 55 minute block and check that only the end changes. On iPhone, verify the time and duration keep their normal side margins and the shortcut bar stays covered. Drag the middle and check that the duration stays the same.
3. Enter a name and confirm the preview stays blank while its accessibility label includes the name. Check that the heading starts with its dot aligned to the left edge of the name field with Create at the right and no ×. Verify that the name uses Manrope Medium at 24sp on Android and 24pt on iPhone. Check that the gray grabber stays centered during a time adjustment and swiping up leaves the sheet compact. Task Type and notes stay hidden even with the keyboard open.
4. Tap each time to open its picker directly. Cancel and verify no changes, then set an exact minute. Tap the preview to verify it stays open. Tap the other lane to discard without opening another draft or prompting. Create another named draft and reopen the saved block. Verify the name and times. Check that Save starts disabled. Add a note, collapse and expand, then save. Confirm the note persists. Check that the saved card retains its title and duration until collapse. Tap another visible block in each direction while compact. Edit a name and repeat. Keep editing must preserve the draft, and Discard changes must open the target. Repeat with swipe dismissal.
   Tap **Record Actual as planned** below a past plan’s times. Verify one confirmation with Undo. Undo and check that the row offers recording again. Record again and reopen the plan. Verify that **Recorded as planned** appears without a second time range and opens the matching Actual. Shorten the Actual and verify that the green row shows its range and duration. Tap **Replace with plan times…** and cancel the overlap review. Delete the linked Actual and reopen the plan. Check again after adding an independent overlapping Actual. In both cases the plan should offer recording without a link.
5. Repeat in Actual. Check the recording on the other device after sync. Tap empty future time today and tomorrow in Actual. Check for “You can’t record future time in Actual.” and no draft. Tap the same future time in Planned and check that a draft opens. Cancel it.
6. Open a linked Planned Block and adjust its time. Check that the Task title and link survive. Confirm the editor still offers precise time controls with VoiceOver or TalkBack.
