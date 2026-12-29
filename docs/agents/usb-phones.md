# USB phone reservations

Use the enrolled iPhone 17e or Samsung SM-S918B for interactive Flow Dev
hardware tests and overflow on the Mac. Prefer an available iPhone simulator
for ordinary checks. For Android, try Windows and then the Mac with
[nonblocking admission](android-emulators.md#host-queues). Try the phone
before joining a waiting queue. Honor explicit assignments. If hardware is
required, report missing hardware coverage rather than substituting a simulator.

Only use synthetic accounts. Keep production apps, personal data, notifications
and settings untouched. Do not unlock, wipe, uninstall, reset, reboot or power
off a phone. If locked, in use, untrusted or disconnected, skip it. Never grant
permissions or approve trust on the user's behalf. Regression suites, including
connected Android tests, must target isolated virtual devices by ID.

## Reserve

Run from the current Mac T3 worktree. Each phone has one independent slot
across worktrees in `~/TimeboxRuntime/phones/registry.sqlite`. Device IDs stay
local. Enrollment is a one-time owner action. Only after explicit approval
of a new phone, with exactly one matching wired model, run
`python3 scripts/usb-phone.py enroll ios` or substitute `android`.
Never enroll a substitute to work around a busy or missing phone.

```sh
python3 scripts/usb-phone.py status ios
python3 scripts/usb-phone.py reserve ios --owner "task-id: wired verification"
```

Substitute `android` for Samsung. Exit 3 indicates unavailable capacity.
Save the returned token and use the returned device ID as `PHONE` locally.
A reservation confirms exclusive agent access, not that the screen is unlocked
or the user is idle. Check again before interacting. Do not log identifiers
in commits, reports or screenshots. Use one reservation per phone needed.

## Synthetic server

Use a free port for this task and keep one server alive for both clients when
comparing the same data. Leave other sessions' fixtures alone. On this Mac
a local Postgres 17 install can run a temporary database on a private Unix
socket. Stop the process with Ctrl-C after review. This discards its database.

```sh
export PORT=18468
(cd backend && PG_BIN=/opt/homebrew/opt/postgresql@17/bin LOCAL_CHATGPT=false \
  uv run --locked --extra dev --extra eval python -m scripts.dev_accounts --local-postgres --port "$PORT")
```

Alternatively use the [Docker fixture](../../ios/Testing/README.md) and its
port. Keep the API on loopback. Never point these builds at production.
Verify Alice's Day loads the synthetic plan. Opening sample data alone
does not verify USB connectivity.

## Samsung

Use `device_list` on `local` and match the exact returned serial to a physical
Android device. Use `device_open` for that ID. Never pass a phone to
`reserve-t3`, `bind-t3` or any emulator shutdown command. Set `PORT` in the
build shell to the fixture port. From the repository root run

```sh
(cd android && ./gradlew testDevUnitTest assembleDev -PdevUsb=true -PdevApiPort="$PORT")
adb -s "$PHONE" reverse --no-rebind "tcp:$PORT" "tcp:$PORT"
```

If the port is taken, pick a free port and rebuild. Do not replace an existing
route. Use the bound [T3 install and open commands](t3-devices.md#steps)
with `com.timebox.android.issue353.dev` only. Select Alice. Check the app is
in front before input or capture. Never capture personal screens.

## iPhone 17e

The current T3 hub lists iOS simulators. Use Xcode's CoreDevice tools for
the physical phone. Developer Mode, pairing and local Apple Development
profiles for the Dev app, controls and ActivityReport extension are required.
For a focused phone check use [XCUITest](#physical-iphone-xcuitest).
For a live handoff follow the manual launch below. Use the signing team
from the local Dev profile as `TEAM`. Keep it out of Git.
Set `PHONE` to the reserved wired UDID and `PORT` to the fixture port.

```sh
python3 scripts/prepare_phone_router.py --ios
BUILD="$PWD/artifacts/usb-iphone"
xcodebuild -project ios/Timebox.xcodeproj -scheme TimeboxDev -destination "id=$PHONE" \
  -derivedDataPath "$BUILD" DEVELOPMENT_TEAM="$TEAM" build &&
xcrun devicectl device install app --device "$PHONE" "$BUILD/Build/Products/Dev-iphoneos/Timebox.app" &&
backend/.venv/bin/python ios/Testing/usb_fixture.py "$PHONE" --port "$PORT" --launch --alice
```

The relay accepts only the paired peer on the wired CoreDevice tunnel.
`--launch` restarts only the Dev app so it picks up the current USB address.
Keep it running through review. After reconnecting USB or quitting Dev,
stop the old relay and rerun the launch command. The App Activity shared
exclusion group is unavailable on physical Dev. Use an authorized signed
Review build for Screen Time checks. Report any gap in visual verification.

## Physical iPhone XCUITest

Use a short journey when verifying hardware or using the iPhone for overflow.
Keep the full account and UI suites on isolated simulators. This workflow
does not add the physical iPhone to the T3 Device panel.

1. [Reserve the iPhone](#reserve) and save the current token as `TOKEN`.
   Start your [synthetic server](#synthetic-server) and set `PORT` in the
   test shell. Use a fresh fixture for the default journey. The helper starts
   its own relay, so leave the manual launch command above out of this run.
2. Run from the worktree root. The helper reads the local Dev provisioning
   profile or accepts `TEAM` from the shell. Xcode needs a development profile
   for the UI test runner as well as the Dev app and extensions.

```sh
python3 scripts/prepare_phone_router.py --ios
python3 ios/Testing/usb_ui.py "$TOKEN" --port "$PORT"
```

The helper renews the reservation and checks the lock state before building
and again before installing. It builds TimeboxDev and runs only
[testJourney](../../ios/TimeboxUITests/USBPhoneUITests.swift). The default
opens Alice's Day, taps Tasks, waits for Draft weekly plan and returns to Day.
Every run relaunches with a fresh Dev account namespace. Server edits persist
across runs on the same fixture.

Supply up to 20 `--step` options to replace the default steps. Start with
`--step snapshot` to find accessibility identifiers and labels. Replay the
path from Day on the next invocation.

```sh
python3 ios/Testing/usb_ui.py "$TOKEN" --port "$PORT" \
  --step tap:shortcut.battlePlan --step 'wait:Draft weekly plan' \
  --step 'tap:Draft weekly plan' --step wait:task.title \
  --step snapshot --step screenshot --step tap:task.close
```

Use `tap:ID` for a unique hittable identifier or label, `wait:ID` for
existence, `swipe:up` (or down, left, right) and `type:TEXT` after tapping
a field. Use synthetic text only. Commands and test output may include it.
Inspect the printed local result directory under `artifacts/usb-iphone/`.
It contains logs, the Xcode result and requested screenshots in `captures/`.
Keep raw logs and manifests local because Xcode includes device identifiers.

Stop if the phone locks or asks for trust, automation, or permission.
Only the owner should respond on the device. For ordinary overflow use an
available simulator instead. The helper stops its relay after the journey.
For a handoff relaunch Dev with the manual relay above before marking review.
Otherwise stop your disposable server and release the token.

## Release and handoff

Run `python3 scripts/usb-phone.py renew ios TOKEN` every five minutes while
working and before returning to a phone. Substitute `android` for Samsung.
After 30 minutes without renewal a new reservation may replace an active
lease. Expiry never interacts with the phone. If renewal fails, stop using
the serial and cached commands. Before leaving a phone for review run
`review ios TOKEN` through the same helper. Review holds persist until
`resume ios TOKEN` or release in the original thread and worktree.

For a temporary check or after review, revalidate ownership first. Stop
only your own iPhone relay. On Samsung remove only the reverse mapping you
created after confirming its exact endpoints with `adb -s "$PHONE" reverse --list`.
Use `adb -s "$PHONE" reverse --remove "tcp:$PORT"` and close this thread's
panel with `device_close` and `shutdown: false`. Release each lease using
`python3 scripts/usb-phone.py release ios TOKEN` or substitute `android`.
Release also works after disconnection. Keep both Dev installations intact.
