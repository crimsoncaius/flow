# Working on Flowbox

Flowbox has a React web app, native Android (Kotlin/Compose) and iOS (Swift/SwiftUI) apps and an MCP connector. They share a FastAPI backend and Postgres.

## Mobile parity

- **Every change affecting mobile behavior, UI or wording must ship on Android and iOS together.** This includes changes through shared APIs, Assistant responses and defaults. “Implement this in the Android app”, an iPhone screenshot, a platform bug report or a device assignment does **not** limit scope. Only an explicit restriction such as “Android only” or “leave iOS unchanged” does.
- Before editing, trace the same action in both apps and identify the implementation and tests for each. Keep saved results, wording, visual hierarchy, typography, colors and spacing aligned while preserving native controls, gestures, safe areas and accessibility.
- Add or update relevant tests. Verify the same scenario on an Android emulator and an iPhone simulator with equivalent data. For UI changes compare screenshots side by side. Report implementation and verification separately for each app, including any gaps. A missing simulator limits verification only.
- A one-sided change requires explicit user scope, evidence that the other app already matches, a genuinely platform-specific capability, or a concrete technical blocker with a follow-up. Time pressure, convenience and an unexamined client are insufficient. Never make token edits to satisfy the check. Do not call a blocked implementation complete.
- Before handoff or merge, run `python3 scripts/check_mobile_parity.py "$(git merge-base HEAD origin/master)"`. The [parity workflow](.github/workflows/mobile-parity.yml) checks native source paths on PRs and pushes to master. Review shared changes and actual behavior manually even when the check passes.
- For an exception include a line such as `Mobile-parity: already-aligned - Android DayAnswer.kt already handles both lanes.` in the commit message or PR body. Use `user-only`, `already-aligned`, `platform-specific` or `blocked` with a concrete explanation of at least four words. For uncommitted work pass the same line via `MOBILE_PARITY_NOTE`. Include the reason and evidence in the handoff.

## Before changing behavior

- Find the user action in the [feature map](FEATURES.md). For shared behavior, check which web, Android, iOS, Assistant and MCP callers depend on the same API, persisted data or side effects.
- When adding, changing or retiring a feature, check whether the [MCP connector](plugins/timebox/) still describes and performs the action correctly, even if the API is unchanged. Review tool inputs, returned values, instructions and examples against current terminology and defaults. Update affected tools, docs and tests together.
- Use [CONTEXT.md](CONTEXT.md) for domain terms and read the relevant [architecture decisions](docs/adr/). See [domain conventions](docs/agents/domain.md) and follow [DESIGN.md](DESIGN.md) for UI changes.
- Track issues and specs in GitHub Issues using `gh`. See [issue workflow](docs/agents/issue-tracker.md) and [triage labels](docs/agents/triage-labels.md).
- Never use email or calendar tools. Never delete or share Google Drive files.

## Design exploration and prototyping

Use the `$prototype` skill for exploration. Honor the user's choice of environment. Otherwise choose the least expensive option that can faithfully answer the question.

- **Paper** for layout, hierarchy, wording and visual comparisons. Use [DESIGN.md](DESIGN.md), available screenshots and realistic synthetic data. For open-ended exploration, compare 3–5 structurally different designs unless the user specifies a count.
- **Standalone interactive HTML** for flows and state changes that work independently of the platform, such as whether switching Repeat modes should preserve selected days.
- **The running app** for interactions that depend on real controls, gestures, scrolling, keyboard insets, accessibility, timing or surrounding app state. Go straight to native devices for questions like how dragging a Planned Block feels during auto-scroll.

For mixed questions, explore layouts in Paper first and test only the shortlisted interactions in HTML or the app. Do not reserve or launch emulators or simulators solely for visual exploration that Paper can handle. Keep experiments separate from production. Mobile parity, device rules and verification still apply to native changes.

## Verification

On macOS, follow the [mobile queue](docs/agents/android-emulators.md#mac-mobile-builds-and-ios-simulators). Use the Gradle wrapper and iOS verification scripts directly. Queue standalone Xcode and Swift commands through `scripts/mobile_queue.py`. Before a new iOS `device_open`, run `python3 scripts/mobile_queue.py reserve UUID` and wait for the grant. Reuse this thread’s running simulator when suitable.

Choose checks for the changed behavior and affected clients. Run commands from the named directory. See [test setup](README.md#tests) for prerequisites.

| Area | Where to start |
| --- | --- |
| Web | In `frontend/`, run `npm test`, `npm run lint` and `npm run build`. Use `npm run e2e` for browser journeys with SQLite. For isolated Postgres checks, follow [Verify Flowbox](.agents/skills/verify-timebox/SKILL.md) and check the saved result through the API. |
| Backend | In `backend/`, run `uv run --extra dev --extra eval python -m pytest`. Append a test path for a focused run. Check affected clients when a contract changes. |
| Android | In `android/`, run `./gradlew testDevUnitTest assembleDev` for Dev or `./gradlew testDebugUnitTest assembleDebug` for the ordinary app. Verify the affected flow on the assigned device. |
| iOS | From the repository root, follow [iPhone verification](ios/README.md#verification). Run `SIMULATOR_ID="<simulator UUID>" ios/verify.sh` on an isolated simulator. Use the account runner for shared data and sync changes. |
| MCP | Follow [connector and authorization tests](plugins/timebox/README.md#local-verification). Check both read-only and write access when permissions change. |
| Assistant | Start with relevant [backend tests](backend/tests/) and client tests. To inspect traces, run `uv run --locked python -m scripts.playground` from `backend/` and open http://127.0.0.1:8765. |

Before running a benchmark, check the [catalog](benchmarks/README.md) for paid providers. Register new suites there and update entries when commands, datasets or reports move.
Never use `gpt-6.3-astra` for tests or benchmarks unless the user explicitly requests it. It is expensive.

## USB phones

- The locally enrolled iPhone 17e and Samsung SM-S918B are approved for **Flowbox Dev with synthetic data** on this Mac. Use them for hardware checks or interactive overflow when Windows and Mac Android slots or suitable iOS simulators are busy. Keep regression suites on virtual devices. Report any outstanding virtual parity checks.
- For UI interaction on the reserved physical iPhone, use the [focused XCUITest workflow](docs/agents/usb-phones.md#physical-iphone-xcuitest). Use `python3 ios/Testing/usb_ui.py "$TOKEN" --port "$PORT"` with your synthetic server. Stop for lock, trust, permission or automation prompts. Never request or enter a passcode.
- Follow [phone reservations](docs/agents/usb-phones.md) before use. One thread per phone. Run `python3 scripts/usb-phone.py reserve ios --owner "task-id"` or substitute `android`. Renew every five minutes, mark reviews before handoff and release when finished. Use T3 for Samsung and Xcode for the physical iPhone. Never shut down, wipe, unlock or reset a phone or touch production apps and personal data.

## Android devices and builds

- Use the [project Gradle settings](android/gradle.properties) unchanged so builds across worktrees can reuse the same 2 GiB daemon. If a build runs out of Java heap, retry with a larger heap and `--no-daemon` so the extra process exits after the build.
- **Use Windows first for new Android emulators** to leave Mac capacity for iOS. Honor explicit assignments and reuse this chat's compatible open review device when possible. For live reviews in a Mac thread, select [`timebox-wsl` in T3](docs/agents/t3-devices.md#windows-device-panel). Run compatible instrumentation with the Windows helper.
- Reserve every new guest through the [device host's queue](docs/agents/android-emulators.md#host-queues). Each host allows two emulators across T3, instrumentation and managed sessions. From a Mac thread use `python3 scripts/android-emulator.py --windows reserve-t3 --no-wait --owner "task-id: review" AVD...` for Windows. Only open the granted AVD. Hold the token through review and release it on the same host after confirmed shutdown.
- If [Windows](docs/agents/android-emulators.md#windows-offload) is full (busy exit 3), unavailable, overloaded or unsuitable, use the [Mac queue](docs/agents/t3-devices.md#mac-emulator-admission) unless the user required Windows. When waiting, keep one request alive with all eligible candidates while doing independent work. Never race hosts or bypass the queue via another worktree. Defer standalone Android builds on the Mac below 25 GiB free.
- Follow the [T3 device workflow](docs/agents/t3-devices.md). Use any available compatible emulator without asking to switch API level or model. On macOS, prefer Pixel 9 emulators in descending API order. Honor an explicit device assignment. Other physical devices, other phone uses and the design reference `Pixel_9_API_37_9` require explicit user assignment.
- Follow [T3 device error handling](docs/agents/t3-devices.md#steps). Use the [isolated emulator helper](docs/agents/android-emulators.md) for instrumentation tests and for recovery or release of its own reservations.
- [Track new T3 sessions](docs/agents/t3-devices.md#tracking-a-session) on the same host. Immediately after `device_open`, run `bind-t3 TOKEN SERIAL` through the helper. Run `renew-t3 TOKEN` every five minutes during work and **`review-t3 TOKEN` before handing the device to the user**. Use `resume-t3 TOKEN` when resuming work. Include `--windows` before each action for Windows from a Mac.
- New requests [reclaim abandoned devices](docs/agents/android-emulators.md#idle-cleanup) after 30 minutes without renewal. Validate the current hold before reusing or closing a panel device. Never rely on a cached serial. For manual helper sessions, renew every five minutes between commands and mark pending reviews with `review TOKEN`. Stop this chat's temporary devices as soon as testing ends.
- Default to [Flowbox Dev](android/README.md#local-accounts-without-google-353) with synthetic data. Use Alice for routine checks, Bob for account isolation and New User for an empty planner. Check who owns a running Dev server before restarting it. Restarting discards its database and sessions.
- Use Flowbox Review for Google OAuth and callbacks, and the ordinary app for single-user behavior or features unavailable in Dev. Follow [APK distribution](docs/agents/apk-distribution.md) when building or uploading an APK. Never distribute Dev.
- The [instrumentation baseline](docs/agents/android-instrumentation-baseline.md) records past failures and flakes. Check its revision and follow-ups. Reproduce uncertain failures on the base revision before calling them pre-existing.

## Review and merge

1. After a fix, launch or relaunch each affected application from the updated working tree. Confirm the running instance reflects the change and leave it ready for review. Use [local launch instructions](README.md#run-locally) for web and API and T3 device tools for [Android](docs/agents/t3-devices.md) and [iPhone](ios/README.md#verification).
2. Leave changes on their branch. Report the review URL or device details, checks run and any gaps. Whenever reporting a running review emulator or simulator, lead with its exact T3 Devices menu name (including all suffixes), then give the host, OS version and Android serial or iOS simulator UUID. Follow the [device handoff guidance](docs/agents/t3-devices.md#lifecycle). Create a PR, including a draft, only on explicit request. Wait for explicit instructions to merge into `master`. An implementation or merge request alone never authorizes creating a PR.
3. When the user finishes reviewing or the requested merge succeeds, [stop review emulators and simulators and confirm shutdown](docs/agents/t3-devices.md#lifecycle) before removing the worktree. Only stop devices this chat opened. For a helper reservation, follow the helper's release instructions.

## Production configuration reminders

When handling a merge or push, check the full set of incoming changes for new API keys or external services. If any are introduced, remind the user in the handoff to configure them in production. Name the affected service, the environment variable names and any provider setup needed. Never include secret values. If production setup is already verified, report what was confirmed and any remaining steps.

## Keeping the map current

When adding, removing or materially changing a capability, update [FEATURES.md](FEATURES.md) in the same change. Keep platform limits, implementation links and verification steps accurate. Update linked recipes when a workflow changes.
