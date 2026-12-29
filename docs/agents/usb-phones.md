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
permissions or approve trust on the user's behalf. Automated suites, including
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
Use the signing team from the local Dev profile as `TEAM`. Keep it out of Git.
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
