# Foreground sync review · #585

Baseline `ffe5a95c`, account builds, disposable PostgreSQL 17. See [ADR 0032](../adr/0032-local-first-planner-sync.md) and [rollout controls](battle-plan-sync.md).

## Coverage and independent follow-ups

[Database triggers](../../backend/scripts/install_battle_plan_sync.py) cover the [SYNC_SOURCES list](../../backend/app/db/ownership.py). They advance the account revision regardless of whether an app, Assistant confirmation, undo or MCP caused the write. A proposal, conversation, grant or history entry alone does not signal a planner change. The [wait endpoint](../../backend/app/api/routes/battle_plan_sync.py) registers before probing the revision. A missed PostgreSQL notification costs at most the remainder of a healthy wait plus the next probe for a revisioned write. The snapshot also runs maintenance, checks deadlines and reporting dates, returns receipts and conveys write admission.

| Surface | Current signal and verification boundary | Separate follow-up |
| --- | --- | --- |
| Battle Plan, Projects, Task Types | Task, project and type rows wake the three account stores. Active list titles project directly. | Check auxiliary counts, deleted items, Archive and Trash independently. Collection reads can remain stale. |
| Day and Calendar | Days, blocks, imported occurrences and activity state wake the rolling eight-day window. Tracking has its own cursor and journal. | Verify uncached dates, provider settings and imported calendar lists separately. |
| Recurring tasks | Templates, checklist items, occurrences, preplanning slots and realizations wake the planner. iOS recurring lists reload on revision. | Test web and Android template lists and open editors separately from projected occurrences. Preserve unsaved forms. |
| Habits | Task-backed ticks can signal through tasks. Android and iOS refresh every minute. iOS also keys on revision. Web loads the selected week. | Check a definition-only change and refresh the web week without replacing a draft. |
| Time Goals | Goal and target tables are outside the trigger list. Web and Android have minute timers. iOS uses insightRevision (planner, tracking cursor, zone and day). | Add a goal change signal and test target-only edits with unchanged planner and tracking cursors. |
| History, Trends, Change History | Block writes can wake the planner. iOS insights use insightRevision. Web and Android Trends have minute timers. Change History rows do not wake the planner. | Check new Assistant and MCP receipts without an accompanying task write. Refresh paginated queries without losing scroll position. |
| Workouts | Stored in activity state. The planner trigger watches only reporting_timezone on updates to that row. Foreground inbox reads now include a separate workout revision. The fallback readers poll on web (4s, about 32s when disabled with fresh hints), Android (5s active or pending, otherwise 30s) and iOS (6s enabled, otherwise 30s). | Measure those reads separately, including logging a set with pending changes. |
| Assistant inbox, conversations, account settings | Independent reads and delivery paths. Only resulting writes to covered tables invalidate planner data. | Check notice delivery, consent revocation and preference-only changes separately. |

Keep manual refresh on all screens until both mobile apps pass the same foreground, missed hint, reconnect, resume, pending edit and conflict scenarios. No gesture or layout changed here.

## Quiet foreground policy

After an explicit false hint, immediately wait again on the same checkpoint while there are no outstanding edits and the reporting date is unchanged. Fetch a snapshot after four quiet waits (about 48 seconds plus request overhead), on a positive hint, or earlier for recovery. Native clients still renew an expired 60-second window. A write pause or a deadline without a revision can therefore take about 48 seconds to appear. Authentication still runs on each wait. Errors, explicit refreshes, foreground entry and upload reconciliation retain their existing paths.

Keep the 12-second server limit. Web and Android allow 20 seconds, iOS account requests 140 seconds. A longer wait reduces headroom on the shortest clients and increases missed-notification latency. Hosted proxy limits and production latency remain unverified. No change to HTTP commands, receipts, journals or server configuration.

## Measurements

For a controlled idle replay, bootstrap Bob with an incremental window and no operations. Repeat four real 12-second GET waits, posting the current revision, base token and empty operations to snapshot after each wait on baseline and only after the fourth on the new policy. Count response body bytes and SQLAlchemy before_cursor_execute events on an otherwise idle Dev API, excluding bootstrap. This isolates the shared protocol cost, excluding headers, unrelated feature traffic and native window renewal.

| Four quiet waits | Requests | Body bytes | SQL executions |
| --- | ---: | ---: | ---: |
| Baseline | 8 | 1,132 | 88 |
| Tuned | 5 | 298 | 34 |

Chromium used the real React Battle Plan route with a synthetic Dev login. In separate idle runs after 20 remote renames the browser received 8 responses / 1,136 bytes before and 5 / 299 after. Snapshot size varies with the checkpoint. A sequential timing run during native builds was noisy (writer response to visible title p95 rose from 43.8 to 128.7 ms). To compare under identical load, open the two builds side by side against fresh Alice data, change the first title via a separate authenticated PATCH 30 times, leave 300 ms between observations, and compare SQLAlchemy after_commit against the first DOM mutation showing that title in innerText. Use the same host clock and nearest-rank p95. This measures rendered text availability, excluding display scanout. Both builds measured 40.2 ms median and 52.8 ms p95. The experiment provides no evidence of faster active delivery.

Native device measurements counted responses at a local forwarding proxy using the same synthetic Alice account. Leave Tasks open, exclude the initial snapshot, and count only changes and snapshot bodies. Run the original and updated Dev builds separately. A complete five-wait cycle includes the 60-second window renewal. Baseline iOS also sleeps a second after each negative reply. The first four waits alone understate native traffic.

| Native planner traffic | Baseline requests / bytes | Tuned requests / bytes |
| --- | ---: | ---: |
| Samsung Dev, four waits | 8 / 1,140 | 5 / 300 |
| iPhone simulator Dev, four waits | 8 / 1,140 | 5 / 300 |
| Samsung Dev, five waits | 10 / 28,628 | 7 / 27,788 |
| iPhone simulator Dev, five waits | 10 / 28,628 | 7 / 27,788 |

The 27,483-byte renewal dominates this fixture. Five waits saved 30% of requests and 2.9% of response bytes. Before changing transports, measure whether a smaller renewal could provide the same date, deadline and permission checks.

Native commit-to-visible median and p95, Android emulator parity and hosted proxy limits remain open. The SQL replay measures a shared request pattern and does not include the heavier native window renewal.

## Recovery checks

1. In a separate Alice session rename the first active Task. Confirm the open Tasks list changes without user input. Repeat with the reader backgrounded, then return to it.
2. On an isolated fixture only, interrupt the PostgreSQL listener and immediately commit a rename while it reconnects. Confirm the old title initially remains and the reader catches up on the next revision probe. In a web route test, replace a true hint with false and confirm the same result.
3. With the reader offline, rename from a separate session. Reconnect without pulling. For a server outage, return 503 from planner reads, restore service and verify automatic retry.
4. In a separate run, delay a command reply while continuing to edit. Confirm no duplicate create and no lost rename. Race a conflicting edit and check review, explicit retry and discard. See the [journal scenarios](battle-plan-sync.md). Recheck admission with writes paused, including a pending receipt and a reporting midnight with no other device online.

Web passed remote rename, suppressed hint, offline/online and simulated visibility events. The iPhone simulator and USB Samsung both passed open rename, background/resume and a missed notification on the disposable account server. Both native apps also recovered from a proxy returning HTTP 503 on the change wait during a rename. Android fetched the missing change about 2 seconds later and iOS about 4 seconds later. This exercises service recovery, without toggling the device network. No UI or manual refresh changes. Live Assistant/MCP, conflict and retry journeys across every screen remain unverified.

## Phase 2

[Issue 586](https://github.com/crimsoncaius/flowbox/issues/586) made a shared SSE pilot conditional on a measured problem it could solve. **Keep long polling.** The evaluation target chosen before measuring was at least 20% fewer total idle SQL executions, no missed updates and no slower recovery. Eliminating every planner wait would save at most 3% on each client, even charging nothing for stream authentication, reconnects or safety probes.

### 75 seconds idle on Tasks

| Client | Responses | Body bytes | SQL executions | SQL for waits | SQL for Assistant inbox |
| --- | ---: | ---: | ---: | ---: | ---: |
| Chromium | 68 | 22,675 | 1,036 | 24 (2.3%) | 640 (61.8%) |
| iPhone simulator | 48 | 20,531 | 824 | 24 (2.9%) | 622 (75.5%) |
| Samsung Dev | 47 | 18,898 | 811 | 24 (3.0%) | 641 (79.0%) |

The Samsung left the foreground after about 82 seconds, so all rows use the first 75 seconds of the intended 120-second observation. Every client completed six waits. Over the full 120 seconds, waits used 40 of 1,678 SQL executions on web and 40 of 1,373 on iOS.

Use the [Dev API](../../backend/scripts/dev_accounts.py) with PostgreSQL 17. From backend run `PG_BIN=/opt/homebrew/opt/postgresql@17/bin uv run --locked python -m scripts.dev_accounts --local-postgres --measure-traffic --port 18586`. Point Dev clients at that port, use Alice, keep Workouts disabled and open Tasks. After startup, group completed responses over 75 seconds by client and route. Count rows and sum size and sql. The [optional logger](../../backend/scripts/foreground_traffic.py) reports response bodies before network overhead and SQLAlchemy cursor executions, excluding trigger internals, provider authentication costs and listener traffic. Client names are inferred from the user agent, so run one instance per platform. Counts measure frequency, not database CPU time. These are synthetic local observations, not production forecasts.

### Independent signals

All three clients query the Assistant inbox every 2.3 seconds. The [inbox read](../../backend/app/services/assistant_notifications.py) computes expiration, updates delivery state and evaluates time-dependent notices. Its revision is computed during reads. Sending planner hints cannot safely replace these checks. Prioritize separating the cheap freshness check from the full projection, including time-based wakeups and installation-specific delivery.

For Workouts, use Bob, enable and disable the plugin once to initialize state, then record the planner checkpoint. Repeat both configuration changes using fresh operation IDs. On two fresh databases, workout revision advanced 2 → 3 → 4 while the planner stayed at 3. GET changes at checkpoint 3 returned false after 12 seconds. The [trigger](../../backend/scripts/install_battle_plan_sync.py) deliberately filters activity state updates. A new workout signal could help either transport. Recheck the shared stream decision after the inbox and workout signals are reliable and their remaining polling costs are measured.

No SSE endpoint, proxy test, production configuration or rollout. The baseline recovery and visible latency checks above still apply. Reopen the pilot if reliable signals cover enough traffic to meet the target, or if measured recovery falls short.

## Inbox and workout signals

The [inbox GET](../../backend/app/services/assistant_notifications.py) still runs on the 2.3-second foreground timer. One scoped query checks for a seeded cursor, undismissed notices, due Tasks, schedule settings, activity state and the workout revision. A newly bound command can precede a cursor change. Only skip projection when the inbox has already been initialized, no notices or due reminders exist and no planning, daily review, block or habit schedule can fire. Keep device ownership checks, presence updates and a fresh command anchor. With active notices, reuse the same settings and reporting zone during projection.

The optional `workout_revision` comes from the account's workout journal. It can advance while both the inbox and planner revisions stay unchanged. Each client checks the hint against its own workout snapshot and runs the usual refresh and journal reconciliation for a newer revision. Hints never acknowledge an edit. Keep periodic reads for lost hints, older servers, disabled notifications and changes to related data such as corrected Actual Blocks. Web reduces disabled-plugin reads only while hints are recent and no pending work or read failure needs attention.

To verify, keep the Tasks screen open with the plugin disabled. Toggle Workouts from a second session after initialization, then repeat with an unchanged planner checkpoint. Check the next inbox reply, the subsequent workout GET and the saved plugin state. Verify another account stays unchanged. Queue a command after an empty read, then check a reminder that becomes due between reads. Cover installation presence, time zones, open drafts and failed writes before changing the polling interval.

### Results with foreground hints

Repeated the 75-second Tasks run on the same local PostgreSQL setup with Alice and Workouts disabled. The baseline above used the same planner long poll.

| Client | Total SQL before → after | Inbox SQL before → after | Responses after | Body bytes after |
| --- | ---: | ---: | ---: | ---: |
| Chromium | 1,036 → 561 (−46%) | 640 → 352 | 51 | 17,584 |
| iPhone simulator | 824 → 544 (−34%) | 622 → 341 | 48 | 21,182 |
| Samsung Dev | 811 → 526 (−35%) | 641 → 352 | 48 | 19,575 |

Quiet inbox reads used 11 SQL executions each, down from about 20. Inbox request counts stayed at 32, 31 and 32 respectively. The extra revision cost 21 bytes per reply in this sample. Samsung completed one extra planner wait. Web made two workout reads, down from 19. Enabled workouts, pending writes and active reminders can cost more.

With Chromium on plugin settings and both native clients on Tasks, a second session enabled and disabled Workouts three times across two runs. Workout revisions 1–6 arrived with planner revision 3 throughout. From the writer's response to the visible web button change took 1.30–2.32 seconds. The updated workout response completed in 0.28–1.78 seconds on Samsung and 1.00–2.38 seconds on iPhone. These are six local samples per platform. Native timings end at the API response and exclude rendering. The saved plugin state was disabled at the end.

The inbox still accounts for about two thirds of idle SQL executions. A stream carrying only planner changes would leave that cost in place. Before changing transport, measure inboxes with live notices and isolate the delivery heartbeat and timed reminders from content refresh.
