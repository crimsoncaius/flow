# Can Flowbox record meeting attendance from Google Calendar?

Research for [#307](https://github.com/crimsoncaius/flowbox/issues/307), 2027-01-02. Based on public documentation, repository code and sanitized results supplied by the tester for one controlled call.

**Recommend a user-confirmed backfill.** Calendar alone cannot establish attendance. For some Google Meet calls, Flowbox could offer the times that the connected account was present. The user should decide whether the meeting took place, whether they attended and which intervals to record. A person can wait alone, leave a device connected or join only to present. Even accurate connection times can overstate time spent.

Keep [#64](https://github.com/crimsoncaius/flowbox/issues/64) unchanged. Recording an Actual Block must never imply Task Completion. A false positive would also change [Time Goal progress](../adr/0017-time-goal-progress-follows-actual-blocks.md).

## What Google can establish

| Signal | What it tells Flowbox | Limit |
| --- | --- | --- |
| [Calendar event](https://developers.google.com/workspace/calendar/api/v3/reference/events) | Scheduled interval, cancellation, RSVP and sometimes the conference provider and code | An accepted invitation, confirmed event, elapsed end time or working link says nothing about who joined. A selected calendar can belong to someone else. |
| [Meet conference record](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords) | A particular call started in a meeting space. A populated end time means it ended. Google deletes the record 30 days after the call ends. | A space can host many calls. The record alone establishes neither the intended occurrence nor the user's presence. |
| [Meet participant](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords.participants) and [sessions](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords.participants.participantSessions) | A signed-in identity and individual join and leave timestamps, including repeat joins and multiple devices | First join to last leave includes gaps. Anonymous guests, phone callers and shared room devices cannot reliably identify an individual. Companion mode and viewers also count. |
| [Meet attendance report](https://support.google.com/meet/answer/10090454?hl=en) | Organizers on eligible editions such as Business Plus and Education Plus can receive a spreadsheet with attendance totals when tracking is enabled. | Ordinary invitees cannot count on receiving it. Repeat visits are summarized without every timestamp. Avoid collecting reports or requesting inbox or Drive access. |

## Who could use Meet suggestions?

- Google's [REST quickstart](https://developers.google.com/workspace/meet/api/guides/quickstart/python) specifies a Workspace account with Meet enabled and a Cloud project with the API enabled. One personal Google account retrieved its own guest sessions in the controlled call below. Broader consumer and Workspace coverage remains unverified. The report edition list above describes a separate feature and cannot establish REST eligibility.
- The [participant guide](https://developers.google.com/workspace/meet/api/guides/participants) explicitly allows meeting space owners **and participants** to list participants and sessions. Organizer status is unnecessary for those calls and insufficient to establish attendance. Test conference discovery and session reads separately for internal guests and external participants. An invitation, Calendar edit rights or a visible link does not guarantee either read. Missing data means unknown.
- Request separate opt-in [user authorization](https://developers.google.com/workspace/meet/api/guides/authenticate-authorize) for `https://www.googleapis.com/auth/meetings.space.readonly`. Budget for sensitive-scope verification and Workspace administrator restrictions. The app-created space scope misses ordinary Calendar meetings. Avoid domain-wide delegation, recordings and transcripts. Declining or revoking Meet access should leave Calendar import usable.
- Google's [Meet API overview](https://developers.google.com/workspace/meet/api/guides/overview) cautions against performance tracking and user evaluation. Limit this to private, self-directed time review. Exclude employer reporting, attendance scoring and monitoring other people. Review intended use and data handling before requesting consent.

## How a suggestion would work

1. **Start from one imported occurrence.** The [Calendar reader](../../backend/app/services/google_calendar_source.py) requests calendar-list and event read scopes, with optional owned-event write access for moves. It deduplicates by iCalUID and original start when available, otherwise calendar and event IDs. It drops conference details. On explicit request, re-read the source event and use only structured `hangoutsMeet` conference data. Its `conferenceId` is a meeting code. Skip missing, cancelled or changed occurrences. [Started plans are preserved](../adr/0021-google-import-preserves-started-plans.md), so later Google edits can disagree with Flowbox.
2. **Find one ended call.** [List conference records](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords/list) by `space.meeting_code` and check real interval overlap with the occurrence. Require an unambiguous match in both directions. Reused links, adjacent recurring meetings and restarted calls can defeat this test. Fall back if ambiguous. Keep the conference record ID for deduplication. Codes can be reassigned.
3. **Establish whose time it is.** The [Calendar callback](../../backend/app/api/routes/google_calendar.py) checks the primary calendar ID. That does not establish a Meet participant ID. Use the same Google grant for identity and Meet. Validate a mapping from [People API `people/me`](https://developers.google.com/people/api/rest/v1/people/get) to Meet's interoperable `signedinUser.user` (`users/{id}`) with synthetic accounts, checking whether additional profile consent is required. Never guess from the Flowbox login, display name, email or organizer flag. [Participant listing](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords.participants/list) filters by time only. Page through minimal identity fields in memory, discard other identities immediately and fetch sessions only for the verified user. Keep rosters, links and raw payloads out of storage and logs.
4. **Compute connected time.** Require complete pagination and closed, positive sessions. Defer open sessions and offer manual entry on unavailable, expired or incomplete results. Union overlapping or touching intervals in UTC. Preserve gaps and show actual early joins or overruns in local time. For a 10:00–11:00 plan, laptop 10:05–10:30, phone 10:25–10:35 and rejoin 10:45–10:55 yield **40 minutes** in two ranges, 10:05–10:35 and 10:45–10:55. Let the user review each separately.

## Recording and conflict rules

Use the existing Day recording action on a Google-linked Planned Block. Without reliable evidence, ask “Did you attend?” and let the user enter or correct start and end times. Label any scheduled defaults as planned. This also covers in-person meetings, other providers and alternate accounts. Skipping or dismissing writes nothing to the timeline.

- Show the inherited Task Type, optional Task and editable interval. Save one closed, past interval per confirmation through the [retrospective Actual Block path](../../backend/app/services/actual_block_service.py). Leave the plan, Task status and live tracking state alone.
- Check all Actual Blocks, including unlinked time and the running Current Activity. Fully covered time needs no new block. For partial coverage, offer only the uncovered ranges for fresh confirmation. For example, existing tracking from 10:20 onward leaves only 10:05–10:20 in the example above. Never stop, split, overwrite or relabel existing time. Adjacent endpoints are allowed.
- Follow the [recorded-time proposal precedent](../adr/0026-assistant-proposes-recorded-time-changes.md). Wait for pending local tracking changes to sync. Recheck plan identity, account, times and overlaps on save. Reject stale confirmations and refresh. Deduplicate by planner, connected account, conference record and original merged interval across calendar copies, with a stable operation ID for each confirmed portion. Enforce retry protection transactionally with the write. Respect dismissals and subsequent edits or deletions. Never recreate time on refresh. Clear pending suggestions on disconnect or account change and preserve saved Actual Blocks.

## Bounded follow-up

First test a read-only prototype with synthetic Workspace accounts acting as host, same-domain participant, external participant and invited absentee. Include a solo call, two devices, a reconnect, reused code, denied consent and an expired record. Verify identity mapping, discovery permissions, timestamp availability after hangup and data minimization. If identity or occurrence matching fails, keep manual recording for that case.

Only if those checks pass, pilot an on-demand suggestion for a single ended Meet call on a recent Google-linked plan across web, Android and iOS. Test identical saved ranges, concurrent tracking, duplicate retries, dismissal and unchanged Task status. Reuse the existing manual flow wherever possible. No background scanning, automatic writes, new Assistant actions or changes to [MCP recording tools](../../plugins/timebox/README.md) are needed for this investigation.

## Read-only spike and live test

The [standalone probe](../../backend/scripts/meet_attendance_probe.py) takes a controlled meeting code and a past time window. It uses Meet and People directly. It never opens Flowbox's database, reads Calendar, changes a meeting or saves an Actual Block. The only POST exchanges a one-use authorization code with Google. The window selects a call locally and does not trim attendance. Use a fresh code dedicated to this test because Google can return other calls for the same code.

**Local result:** The [offline suite](../../backend/tests/test_meet_attendance_probe.py) passed 24 fixture checks after the host recheck update. The three simulated loopback checks passed previously and were excluded from this run. The three-session example produced two ranges and 2,400 seconds. The tests also cover a solo connection, reused codes, pagination, missing or mismatched identities, partial results, denied consent and incorrect callback state. The OAuth tests send a real local loopback request with a fake code and simulate Google's token response. No Workspace role has been verified live. Fixtures cannot establish Google access policy, identity equivalence, reporting delay or Calendar occurrence matching.

### Proposed Workspace replication

Use two dedicated Workspace test accounts with Meet enabled, a host and a guest, in separate browser profiles or devices. Use only consenting test participants. One account alone can test sign-in and discovery but cannot establish guest access. No Calendar invitation, attendance report, recording, service account or production credentials are needed.

1. In a separate [Google Cloud project](https://console.cloud.google.com/), go to **APIs & Services → Library** and enable **Google Meet REST API** and **People API**. Follow Google's [Meet quickstart](https://developers.google.com/workspace/meet/api/guides/quickstart/python) for project setup only. Skip its package installation and token caching example.
2. Under **Google Auth Platform → Branding**, configure a test app. In **Audience**, use External with publishing status Testing and add both accounts as test users, or use Internal for a same-organization trial. Under **Data Access**, select only `https://www.googleapis.com/auth/meetings.space.readonly` and `https://www.googleapis.com/auth/userinfo.profile`. See [consent configuration](https://developers.google.com/workspace/guides/configure-oauth-consent). If organization policy blocks access, record that result and consult the test domain administrator.
3. Under **Clients → Create client → Desktop app**, [download the client JSON](https://developers.google.com/workspace/guides/create-credentials#desktop-app) directly from Google. Save it outside the repository as `~/.config/flow-meet-spike/client.json`. Create the directory first with `mkdir -p -m 700 ~/.config/flow-meet-spike` and run `chmod 600 ~/.config/flow-meet-spike/client.json` after saving. Never share this file, the callback URL, codes or tokens.
4. At [Google Meet](https://meet.google.com/), have the host start an instant meeting. Note the code and clock times with timezone. Keep the host connected while the guest joins for about 60 seconds, leaves for 30 seconds and rejoins for another 60 seconds. Have both leave and end the call. Record actual join and leave times independently. Choose a window from just before the host joined to just after everyone left. Both endpoints must already be in the past.
5. From this checkout's root, run the following in a local terminal. The existing backend environment suffices. No installation is needed.

```sh
(cd backend && .venv/bin/python -m scripts.meet_attendance_probe \
  --client "$HOME/.config/flow-meet-spike/client.json")
```

6. At the prompts enter the bare meeting code, then the start and end separately as ISO timestamps with offsets, for example `2027-01-02T14:00:00+08:00` and `2027-01-02T14:05:00+08:00`. Substitute the actual test date and times. Select the host in the browser within three minutes. Verify the test app and permissions before consenting. Repeat the command with the same inputs and select the guest. [Desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app) uses PKCE, a random loopback port and state validation. The probe requests online access, holds tokens in memory and suppresses callback logging. Browser sign-in and Google's consent grant can outlive the process.
7. Compare the range count, connected seconds and gaps with the independent clock log. Expect one continuous host range and two guest ranges totaling roughly 120 seconds, excluding the gap. A solo connection can still match. The probe makes no claim about another person attending concurrently. If the call is missing or still open, retry after a few minutes and record the delay. An HTTP 403, no visible call or missing identity is **unknown**. Do not infer absence. Record only role, outcome, delay, range count and duration discrepancy. Keep identifiers and precise timestamps local.
8. After testing, remove the test app from each account's [Google connections](https://myaccount.google.com/connections) and retire the dedicated client when no longer needed.

Before widening the pilot, repeat with an external Workspace guest, an invited non-attendee and an overlapping second device. Expect no positive match for the absentee and no double counting for the second device. If only the host succeeds, leave guest suggestions disabled. If a known absentee matches or identities cross accounts, stop and investigate before any product work.

To repeat the offline checks from the repository root, run `(cd backend && .venv/bin/python -m pytest -q tests/test_meet_attendance_probe.py)`.


### Diagnosing the personal-account host result

The first live host run found one conference, matched one signed-in participant and read at least one session. The old check rejected a session before completing the duration calculation. This demonstrates host access for this call only. The input window selects the conference and does not constrain session times.

Append `--recheck` to the local command for two reads 60 seconds apart under one consent. Inputs are hidden. Top-level diagnostics describe the second read, with the initial summary under `first`. Compare only the sanitized JSON. The probe keeps record identity and full-precision times in memory for the comparison. It saves nothing.

- `start_before_ms` and `end_after_ms` are the largest excursions beyond the conference, rounded up to milliseconds. A stable positive offset indicates a mismatch between the returned boundaries. The [conference](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords) and [session](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords.participants.participantSessions) definitions do not specify a tolerance. Keep the result unknown without clipping or padding.
- `zero_duration` and `reversed` count nonpositive sessions. The probe withholds totals for these. A positive `lost_at_microsecond_precision` indicates that the old parser collapsed distinct instants. The new comparison retains nanoseconds.
- `conference_times_changed` and `session_times_changed` compare the same conference and sorted session intervals. A change that resolves the rejection is consistent with delayed updates. Two identical reads cannot exclude later changes. If needed, repeat once later. A changed record cannot be compared.
- `session_union_seconds` measures the union of positive sessions even when boundaries disagree. It is diagnostic only. Compare it with `conference_seconds` for a continuously connected host. For the guest, expect two ranges, about 180 seconds connected and about 35 seconds of gaps. A mismatch with independent observations warrants investigation even when the status is matched.


### Host recheck and next decision

For one personal-account host, two reads 60 seconds apart showed one continuous session starting more than 415 ms and at most 416 ms before the reported conference start. It ended no later than the conference end. Both durations rounded to 230 seconds. Neither the conference nor session times changed. This supports a connected host during the call. The earlier rejection came from requiring exact containment. There is no evidence of a correction during the retry window or a collapsed session. The cause of the offset remains unknown. A single call cannot establish a safe tolerance.

The probe now reports `connection_overlaps_conference` separately from strict validation. It measures `overlap_seconds` inside the conference and `outside_ms` outside it after merging simultaneous devices. Seconds round to nearest and milliseconds round up. These are diagnostics, not corrected attendance. A boundary mismatch keeps the strict status unknown.

### Live result — host visibility of a reconnect

In one controlled two-person call with personal Google accounts, the account selected as host could read two sessions for the sole other visible participant. The probe returned **other sessions visible**. The account role came from the test setup. The probe did not independently verify it.

| Measure | Independent observation | Host-authorized read |
| --- | ---: | ---: |
| First connection | About 120 s | 121 s |
| Disconnected gap | About 35 s | 34 s |
| Second connection | About 60 s | 61 s |
| Total connected | About 180 s | 181 s |

The two sessions remained separate after merging. The observed sequence and durations agree closely with the approximate manual observations. The one-second differences do not establish a measurement error or a general accuracy bound.

**Use 181 seconds for the connected total.** The probe sums unrounded, non-overlapping durations and rounds once. It rounds each displayed range separately, so adding the displayed values yields 182 seconds. A synthetic regression test reproduces this with 120.6 and 60.6 seconds, which sum to 181.2 seconds. These example fractions illustrate the arithmetic only.

All 181 reported seconds fell within the 230-second conference. The probe measured zero milliseconds outside either boundary and found no zero-length, reversed or precision-collapsed sessions. Neither the conference nor session times changed on the second read 60 seconds later. The earlier 416 ms offset concerned the host's own session only.

**Decision:** The host-side read supports detecting a reconnect and excluding the intervening gap in this call. It does not establish guest self-access, confirmed human attendance, access on other accounts or the completeness of the visible roster. This evidence does not justify automatic Actual Blocks or a change to the boundary rule.

### Live result — guest self-access on the same call

With separate, specific consent, the guest used their own personal Google account to run the self-access probe. **Both reads returned `matched connection`.** This account could discover the call, match its own signed-in participant and retrieve its own sessions. The comparison below concerns the guest’s connection in both columns.

| Measure | Host reading the other participant | Guest reading their own sessions |
| --- | ---: | ---: |
| Sessions / merged ranges | 2 / 2 | 2 / 2 |
| Connected union | 181 s | 181 s |
| Overlap with conference | 181 s | 181 s |
| Gap between ranges | 34 s | 34 s |
| Outside conference | 0 ms | 0 ms |

The guest probe found no early start, late end, zero-duration or reversed session, or duration lost at microsecond precision. Conference and session times stayed unchanged across its two reads. The shared aggregates agree with the host-side result. The guest summary did not report individual range lengths, so the comparison cannot establish identical endpoints across accounts.

**Scope of the finding.** This is one guest on one call. The recheck measures stability within that call. Both accounts read the same underlying Meet records. Agreement supports connection history and reconnect detection here, without confirming human attendance or independently verifying account roles. It establishes no access guarantee for other personal accounts, Workspace accounts or other account types. The probe used a supplied meeting code and window, leaving Calendar occurrence matching untested. Retain user review and manual fallback.

### Reproducing the host visibility check

For this controlled two-person test only, run from the checkout root and select the **host account**. The probe verifies the signed-in identity against the roster. The [Meet participant fields](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords.participants) do not establish the host role. Cancel if the host account is unavailable. This mode uses only the selected account’s grant.

```sh
(cd backend && .venv/bin/python -m scripts.meet_attendance_probe \
  --client "$HOME/.flow-meet-spike/client.json" --host-other --recheck)
```

The probe reads the complete visible roster before requesting the other participant's sessions. It requires a unique signed-in self and one distinct signed-in counterpart. It ignores exact repeated rows. Unknown, anonymous, phone, conflicting or additional rows prevent a result. A failed roster check on the second read suppresses both summaries. This can establish only what the selected account can see. It cannot establish that Google returned every participant.

Compare the sanitized `range_seconds` (approximately 120 and 60), `gaps_seconds` (approximately 35) and boundary diagnostics against the independent observations. Only counts and relative timing diagnostics accompany a successful status. No roster or session identifiers are printed or saved. A positive result tests host visibility only. It establishes neither guest self-access nor actual attendance. Do not use this mode to populate another account's history.

Run the offline checks from the checkout root with `(cd backend && .venv/bin/python -m pytest -q tests/test_meet_attendance_probe.py -k 'not loopback')`. The host visibility update passed 36 checks including the independent rounding regression. Three simulated sign-in tests were excluded.

## Calendar occurrence matching — offline validation

**Result:** A structured Meet code and a unique time overlap can narrow the candidates, but they cannot prove which appointment took place. The [synthetic cases](../../backend/tests/test_calendar_meet_matching.py) exercise Flowbox's actual Calendar normalizer and the probe's pagination and timestamp helpers with mocked Meet responses. The tests exercise the same matcher as the standalone scheduled-event probe. The earlier live probes received a manually supplied code and window, bypassing this step.

[Calendar events](https://developers.google.com/workspace/calendar/api/v3/reference/events) expose a meeting code in `conferenceData.conferenceId` for `hangoutsMeet`. The [Meet list API](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords/list) supports filtering by that code. A [conference record](https://developers.google.com/workspace/meet/api/reference/rest/v2/conferenceRecords) identifies a call within a space. These fields provide no direct occurrence identifier shared by both resources.

### What the experiment caught

A call runs from 09:10 to 10:01. The next plan starts at 10:00 using the same link. With the earlier appointment absent, a unique-overlap rule incorrectly suggests the earlier call for the next plan. The revised test rejects it even without the earlier event.

For a conservative pilot, require the conference to start inside the scheduled interval, including its start and excluding its end. Send legitimate early starts to manual review too. This is a proposed product tradeoff. It does not change the separate check for a participant connecting slightly before the conference starts. A different call starting inside the slot can still look plausible, so require user review.

### Candidate rules tested

1. Re-read the exact source copy for the connected account. [Flowbox freezes started plans](../../backend/app/services/google_calendar.py), and the saved copy lacks a Meet code. Require matching source identity, scheduled times and revision. A changed revision can reflect an unrelated edit, so this intentionally sacrifices some matches. Skip missing, cancelled, declined, all-day and unsupported events. Never infer a code from the title.
2. Compare expanded occurrences in UTC. Collapse agreeing copies by Flowbox identity. Keep recurring instances distinct by original start, and reject conflicting copies.
3. Read every page for the structured code. Require one ended call overlapping the plan and only one distinct visible occurrence overlapping that call. Reject restarts, competing occurrences, unfinished records and incomplete reads. Touching endpoints alone do not overlap.
4. Treat the result as a candidate for review. Missing calendars, hidden occurrences and unscheduled use of a shared link limit what this test can establish.

Run from the checkout root with `(cd backend && .venv/bin/python -m pytest -q tests/test_calendar_meet_matching.py)`.

**Remaining live check:** Use a controlled scheduled event with a fresh Meet link. Compare the candidate derived from the event against the known test call locally. Repeat with two occurrences sharing a link and a restarted call. Require the expected unique match for each isolated occurrence and abstention on ambiguity. Capture only outcome categories and counts. No live Calendar access was used in this experiment.

### Private scheduled-event run

The [scheduled-event probe](../../backend/scripts/scheduled_meet_probe.py) is separate from Flowbox. Use it only for a controlled test. The previous Meet-only probe still requests its original scopes.

1. In the existing test project, enable Google Calendar API and add `https://www.googleapis.com/auth/calendar.events.readonly` under Google Auth Platform → Data Access. Retain Meet read-only and profile access. The Calendar grant allows reading events beyond this test. Review the requested permissions and use a dedicated test account.
2. Schedule a five-minute event on the host's **primary** calendar with a fresh Google Meet conference. Invite the consenting guest and have them accept. Keep this window free of other activity. Start the call after its scheduled start, have the guest leave and rejoin, then end the call. Wait until the scheduled end has passed.
3. In Google Calendar on desktop open the event for editing, copy the address bar link containing `/eventedit/` and exit without making changes. The script accepts common encoded edit links, Calendar links with an `eid` parameter or the raw Calendar API event ID. Google UI link formats may vary. A Meet link, calendar address or iCalUID will not serve as the event ID.
4. From the checkout root, run locally in an interactive terminal.

```sh
(cd backend && .venv/bin/python -m scripts.scheduled_meet_probe \
  --client "$HOME/.flow-meet-spike/client.json")
```

5. Paste the reference into the hidden terminal prompt and press Return. The script extracts the ID locally and contacts fixed Google endpoints. It opens the browser for consent. Select the account whose primary calendar contains that copy. For an independently consented guest trial, run again with the guest's own event reference and account. Keep links, credentials and browser output private.
6. Share only the sanitized JSON. `calendar_match` equal to `single candidate` means one eligible event and call passed the checks. `status` equal to `matched connection` means the signed-in account also had sessions within the call boundaries. A session failure can leave the Calendar result intact. Compare counts, connected seconds and gaps with independent observations. A missing match or an unknown status warrants review. Never infer absence.

The probe requests limited fields from the selected event, derives the Meet code and searches calls for that code. It checks expanded events on the primary calendar overlapping the candidate call, with bounds rounded outward to whole seconds and a 60-minute call limit. It requests no titles, descriptions or email addresses. It reads participant identifiers in memory to locate self and requests only self sessions. It prints no identifiers or absolute times and writes no result or token file. Browser history and grants can persist.

The second Calendar read checks the revision against the first read in this run. It cannot detect changes since an earlier Flowbox import, invisible conflicts on other calendars or unrelated calls using the link inside the slot. This is a candidate for review. The first scheduled host run returned an inconclusive match. See the diagnostic guidance below.

Offline verification from the checkout root uses the existing environment and skips the simulated authorization tests.

```sh
(cd backend && .venv/bin/python -m pytest -q tests/test_calendar_meet_matching.py \
  tests/test_meet_attendance_probe.py -k 'not loopback')
```

### First scheduled host run

The original `no unique stable scheduled match` result establishes that the first Calendar read returned an eligible event with a structured Meet code and that the scheduled end had passed. It does not establish that a conference was visible. The probe stopped before participant lookup. This failure is separate from the earlier host session boundary discrepancy.

The revised probe keeps the same acceptance rules and reports the failed check. Retry the same unchanged event once with the same account, sharing only the sanitized result. A later success alone cannot identify the original cause.

- **No visible records or no overlap.** Check locally that the call used the scheduled event's own link and occurred in the scheduled window. A newly ended call may warrant a later retry. Absence of a visible record does not establish absence from the meeting.
- **Early start or multiple records.** Check for early room entry, a restart or a reused link. Keep the match unresolved. For a clean control, use a fresh link and enter after the scheduled start.
- **Missing source or changed revision.** Confirm the selected occurrence is on the authorizing account's primary calendar. Retry after edits settle. A persistent discrepancy warrants checking the two Calendar read paths before changing matching rules.
- **Conflicting occurrences or invalid timing.** Preserve the refusal and review manually. Do not alter a historical event to force a match.

The diagnostic tests use synthetic responses and assert fixed messages before any session lookup. No raw Calendar or Meet response is needed for triage.

### Scheduled host retry — conference precedes the revised slot

The retry found exactly one distinct visible conference record overlapping the returned event window. Its start preceded the current Calendar start. The probe rejected it before the second Calendar read and before participant lookup. This does not establish when the host joined, that the returned event matched the intended revision, or that the candidate was the intended call. The tester observed the host joining about 16 seconds into the revised slot and reported no joins in the earlier slot. The link was retained across the move.

The comparison uses the event's current start, converted to UTC. Original recurrence start is used for occurrence identity only. Offline tests with explicit offsets and a named Singapore timezone accepted a synthetic conference beginning 16 seconds into the revised slot. They also ignored a distinct earlier record ending before that slot. An earlier record alone cannot explain this result unless it extends into the returned event window. The tests do not establish what Google returned live.

Keep the rejection. The probe now includes only relative diagnostics on this path. Compare `conference_early_ms` (rounded up), `conference_seconds`, `scheduled_seconds` and `scheduled_overlap_seconds` (rounded to nearest second). These compare the conference with the scheduled event, not a participant session. No additional reads are needed for those fields.

For a control, use a new event with a fresh link and no edits. Keep both participants off the link until at least 60 seconds into the slot, then have the host join first. End before the scheduled end. If that succeeds, repeat with another fresh event moved before anyone opens its link, keeping the same delay and retaining its link across the move. Compare sanitized diagnostics. A difference motivates investigation of the event revision and timing. It does not establish causation or justify a tolerance.


### Fresh baseline and implementation boundary

The tester reported a successful scheduled-event match on a new, unchanged event. Its one host session measured 207 seconds, consistent with the independent estimate of about 207 seconds. This supports a normal scheduled host lookup in this one test. It does not isolate prejoin behavior from rescheduling in the earlier failure, establish scheduled guest access, or justify weakening the early-start check.

The [first application version](../google-calendar-setup.md#optional-meet-times) uses the shared matcher and requests only self sessions. It checks the stored import revision and the current primary calendar. The read-only probe's optional two-person comparison remains separate. The application offers one uncovered interval at a time and leaves corrections to the Actual Block editor. There is no unattended import or background Meet scan.
