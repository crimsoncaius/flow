# Show the saved Day while the phone verifies a session

Accepted December 31, 2026. This narrows the account admission rule in [ADR 0032](0032-local-first-planner-sync.md) for read-only access on Android and iPhone. It does not change server permissions.

## Decision

A phone can show today's saved schedule for less than 72 hours after the server last confirmed the account. The phone must be unlocked. The protected credential must identify the deployment, account, time of verification and Reporting Time Zone. The encrypted planner for that account must cover today in that zone. Missing metadata requires a successful online check. Reopening the app or rotating a token cannot extend the window.

Compare the wall clock with elapsed time including sleep. Use the greater age. A backward clock, a detected reboot or a discrepancy over five seconds requires a new check. The tolerance allows small clock corrections. Larger corrections can end offline viewing early.

Read the existing planner snapshot and pending operations together. Project Planned changes once. Use the last confirmed Actual blocks. Indicate when recordings need sync. Never advance an old running timer in this view. Keep the schedule read-only until the server confirms the same owner. Preserve the scroll position when the regular Day opens.

Verify in parallel. A temporary connection or provider failure permits another attempt. The server returns HTTP 503 when it cannot check the identity provider. It grants no access. A rejected account, sign-out or pending erasure must close local access before cleanup. Ignore late results from a previous account. Preserve protected changes through a temporary failure and require explicit discard for voluntary sign-out with unsynced work.

## Tradeoff

A disconnected phone cannot learn about remote sign-out or suspension immediately. A person with access to the unlocked phone could read the saved schedule during the remaining window. Check again on foreground, after time changes and when the window expires. Require verification if the phone cannot establish elapsed time or if it lacks today's data. Never substitute yesterday's schedule.

First sign-in, edits before admission, downloads, tracking controls and Assistant requests stay outside this exception. The browser and single-user clients keep their current startup behavior.

## Rollout

Deploy the provider failure mapping before enabling saved Day in hosted builds. Start with both Dev apps. Compare the same synthetic account under [delayed verification](../agents/battle-plan-sync.md#saved-day-on-mobile). Disable the preview in both builds to return to online admission. Leave the encrypted snapshot and pending commands in place.
