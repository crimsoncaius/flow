# T3 Code device workflow

Use T3's Device panel for interactive Android work. For instrumentation tests,
use the [isolated emulator helper](android-emulators.md). Its disposable devices
are separate from the emulators used for review.

## iOS simulators

Use `device_list` to choose an available UUID. Before booting a new simulator, follow
[Mac simulator admission](android-emulators.md#mac-mobile-builds-and-ios-simulators).
Keep a single request alive, then use `device_open` for the granted UUID. Confirm
shutdown with `device_list` when finished. Only stop devices opened by this chat.

## Emulators

Honor an explicit host or device assignment. Otherwise check `device_list`
and reuse this chat's suitable device under `open` before starting a new one.
Use one interactive emulator per chat.
Leave other chats' booted or reserved devices alone. Use the separate
[USB phone workflow](usb-phones.md) for hardware checks and overflow.
Only the two locally enrolled phones are preapproved for synthetic Dev checks.

- Try [Windows](#windows-device-panel) first, even for a live Mac panel.
  Check [capacity](android-emulators.md#windows-offload) before each new boot.
- If Windows cannot take the work, use the Mac queue unless the user required
  Windows. Prefer available Pixel 9 emulators in descending API order, then
  other compatible emulators. Switch API level or model without asking.
  Exclude `Pixel_9_API_37_9`, the user's design reference emulator, unless
  they explicitly assign it. Never wipe or delete it. If all eligible
  devices are busy, try the enrolled Samsung for compatible Dev checks before
  waiting in the Mac queue. Use `reserve-t3 --no-wait` for the Mac attempt.
  Keep only one live request.

Reinstalling can preserve app data. Check the signed-in account before testing.

## Steps

1. For an explicitly assigned daily phone update, use the
   [production release and in-place update checks](apk-distribution.md)
   instead of the development build and install commands below.
   Choose the [Android build](../../android/README.md#local-accounts-without-google-353).
   Default to Flowbox Dev with synthetic data. Check server ownership before a
   restart, which discards all Dev sessions and data. Use Flowbox Review for
   OAuth and callbacks, or ordinary debug for single-user behavior.
2. Build from `android/` with `./gradlew testDevUnitTest assembleDev` for Dev
   or `./gradlew testDebugUnitTest assembleDebug` for ordinary debug. Follow
   the Android README for Review flags and Windows commands.
3. Reserve a new guest in the [Windows queue](#windows-device-panel) or
   [Mac queue](#mac-emulator-admission). Follow the [grant checks](#using-a-grant).
   Call `device_open` with the selected host and device IDs. Use the returned
   command in place of `<agent-device>` below. Use the returned host and device
   IDs for later T3 calls. Immediately [register the booted serial](#tracking-a-session).
4. Install and launch the matching build. For Dev, from `android/` run

   ```text
   <agent-device> install com.timebox.android.issue353.dev app/build/outputs/apk/dev/app-dev.apk
   <agent-device> open com.timebox.android.issue353.dev --relaunch
   <agent-device> snapshot -i
   ```

   For Review use `com.timebox.android.issue353`, and for ordinary debug use
   `com.timebox.android`. Both use `app/build/outputs/apk/debug/app-debug.apk`.
5. Confirm the snapshot shows Flowbox. An `Opened:` line can appear even when
   Android rejects a launch. If the launcher remains visible, repeat the launch
   with `--debug` to inspect Android's response. Exercise the affected flow and
   use `device_screenshot` for visual checks.

Follow T3's device error instructions. Quote the error, follow its advice once,
then report a repeat failure and stop device work. Switch interactive routes
only at the user's explicit request.

## Windows Device panel

From a Mac thread, use `device_list` to find the configured **Windows • WSL2**
host (`timebox-wsl`). Its live preview opens in the same thread. From a
Windows thread, use that desktop's local T3 host. Both routes share the same
AVDs and [Windows queue](android-emulators.md#windows-offload).

If the task needs a backend, check its reachability from Windows before booting.
`10.0.2.2` points to Windows for these guests. [Flowbox Dev](../../android/README.md#local-accounts-without-google-353)
uses port 18054 and [Flowbox Review](../../android/README.md#google-sign-in-review-353)
uses 18053. Use a matching Windows backend or a verified private route to
the intended server. If only the Mac can reach it, select the Mac unless
Windows was explicitly required. Never expose the Dev server or restart another
chat's server to make a device eligible.

From a Mac, check the exact Flowbox Dev APK before reserving. Run from the repo
root. The probe reads the emulator URL from the APK, checks Windows loopback
health and expects the synthetic auth route to reject an empty profile. It
creates no sessions. The default is 18054. For an isolated port, match
`-PdevApiPort=PORT` to `scripts.dev_accounts --port PORT`.

```sh
python3 scripts/t3_windows_check.py --apk android/app/build/outputs/apk/dev/app-dev.apk
```

After building, send **one** request with all compatible T3 AVD names in
preference order. Use only the assigned name for an explicit device. From
the Mac, use the Windows SSH option for all queue operations in this worktree.

```sh
python3 scripts/android-emulator.py --windows reserve-t3 --no-wait --owner "task-id: review" Pixel_9a Pixel_9a_2 Pixel_9a_3 Pixel_9a_4 Pixel_9a_5
python3 scripts/android-emulator.py --windows status --summary
```

On Windows itself use `python` and omit `--windows`. For Windows-only
requests omit `--no-wait` and keep the waiting command alive. Otherwise
on busy exit 3 use [Mac admission](#mac-emulator-admission). After an SSH
interruption check status before switching hosts. Cancel only your own
waiting ticket with `python3 scripts/android-emulator.py --windows cancel TICKET`
from the Mac. If already granted, follow the release procedure instead.

Follow the same [install and verification steps](#steps) with the APK built
from the working tree under review. Use the bound command and the returned
host and device IDs through [shutdown](#lifecycle). Report host, AVD and
serial together because serials can repeat across machines.

### Windows WSL2 readiness

From the Mac, `--windows bind-t3` automatically checks the WSL video path
after registering the hold. On failure the read-only probe retries once
after 5.2 seconds. A successful bind still means the hold is active even if
the probe warns. Do not bind again. Check the
[relay log](t3-wsl-video.md#managed-wsl-relay) and resolve the failure before
offering review. This check cannot reconnect the Device panel.

Before handoff run the following with this thread's active serial and the
exact installed Dev APK. Omit the APK flag for other builds. The standalone
command exits nonzero on a persistent failure.

```sh
python3 scripts/t3_windows_check.py --serial "$SERIAL" --apk android/app/build/outputs/apk/dev/app-dev.apk
```

Check the result before inviting review. The probe tests the WSL ADB display and power
queries and the relay's HTTP/2 handshake independently. Confirm a fresh
`device_screenshot` and moving video in the panel while exercising the flow.
For Dev, use the bound command to relaunch, inspect the snapshot and confirm
the intended account and fixture after sync. Host checks cannot validate a
saved session or guest networking. If signed out after a server restart,
sign back into the intended synthetic profile and verify the data again.
For “Could not verify this account”, check the route, retry through Flowbox
once after connectivity returns and report persistent failure. Never extract
credentials, clear app data or reset a shared server to diagnose this.

If blocked, follow [the incident and recovery notes](t3-wsl-video.md).
Keep renewing an active hold while investigating. Protect any retained
review with `review-t3` even if blocked and report the gap.

## Mac emulator admission

Reuse this chat's matching open emulator directly. Existing running guests count
automatically. Physical phones do not need emulator slots. For a new emulator,
after the build run this on the device host from the repo root. Substitute the
eligible AVD names from `device_list` in preference order. Include busy
candidates so one request can choose the first available emulator or wait.
For an explicit assignment pass only that AVD. For interactive Dev checks
with USB overflow, add `--no-wait` to the command below. On busy exit 3,
try the [Samsung](usb-phones.md) before submitting a waiting request.

```sh
python3 scripts/android-emulator.py reserve-t3 --owner "task-id: review" Pixel_9_API_37 Pixel_9_API_36 Pixel_9_API_35
```

## Using a grant

Keep a [waiting command](android-emulators.md#host-queues) running while
doing independent work. Save the granted token and host. Immediately refresh
`device_list` and open only the returned name using its T3 IDs. If busy,
missing, or the grant is over 30 minutes old, do not open it. Recheck
`status --summary`, release an unused hold once confirmed down, and requeue
if needed. If another session took it, never shut it down. On open failure
follow the error rules and release only after confirming it is down.
The helper never opens a T3 device.

## Tracking a session

Run these actions individually in the original thread and worktree. Use
`python3 scripts/android-emulator.py --windows` for Windows from a Mac,
`python3 scripts/android-emulator.py` for a Mac guest or
`python scripts/android-emulator.py` on Windows. Use the token from
`reserve-t3` and the booted serial from `device_open` (such as `emulator-5554`).

| When | Action |
| --- | --- |
| Immediately after opening a newly granted AVD | `bind-t3 TOKEN SERIAL` |
| Every five minutes during work, including gaps, and before returning to an active device | `renew-t3 TOKEN` |
| Before inviting the user to review or leaving the device at handoff | `review-t3 TOKEN` |
| When work on a protected review resumes | `resume-t3 TOKEN` |

Registration ties the new launch to this thread and starts a 30-minute lease.
Use the actual T3 environment. Never override `T3CODE_THREAD_ID`. A review
label in the owner text, screen interaction or a live preview does not renew
the lease or protect a review. Avoid unattended renewal loops. Another
request can [reclaim an abandoned session](android-emulators.md#idle-cleanup).
Only the queue performs the verified cross-thread shutdown.

Physical devices, the design reference and older untracked sessions stay
outside idle shutdown. If registration fails, inspect the hold and report
the gap. Never adopt a running device. If renewal or resume fails, stop
using the cached command and check `device_list` and the host's
`status --summary`. The serial may already belong to another emulator.

## Launching a specific screen

Use the bound command's `help open` for supported launch options. For a deep
link on macOS, quote the entire URL in the shell, including any literal `&`.
For `--activity` with a suffixed package, use the fully qualified class name.
Keep the `DEFAULT` category on the [launcher filter](../../android/app/src/main/AndroidManifest.xml)
so agent-device can launch the app on API 33+.

## Lifecycle

These shutdown instructions apply only to virtual devices. For phones
follow [release and handoff](usb-phones.md#release-and-handoff).

Leave the updated app in front for review. Keep any required backend available.
Refresh `device_list` before reporting device status. List each review device
on its own line using the exact Devices menu name, host, OS version and
booted Android serial or iOS simulator UUID. For example, use
`Pixel_9_API_36` (This machine · Android 16.0 · `emulator-5556`).
Keep all suffixes so the user can find the right row among similar devices.

Report “running” from `booted` and “attached to this thread” only when the
host and device ID appear in `open`. Neither confirms a visible tab.

Stop temporary devices when testing ends.
Confirm `review-t3` succeeded before handoff. When returning to this thread,
check `open` and the current hold. A stale panel entry can survive automatic
shutdown. Remove a stale entry with `device_close` and `shutdown: false`.
Never shut down a device based on an old panel entry.

When review finishes or the requested merge into `master` succeeds, stop the
review emulator before removing its worktree. Only stop devices this chat opened.
For tracked guests first validate the original token with `renew-t3` for
active work or `resume-t3` for a completed review. If validation fails,
do not shut it down. Check `open` and the AVD name, call `device_close`
with the host, booted device ID and
`shutdown: true`, then confirm `booted: false` with `device_list`. Report any
device still running. Closing the panel or archiving a chat can leave it running.

After confirming shutdown, release this chat's hold from its original worktree.
For Windows from a Mac use `python3 scripts/android-emulator.py --windows release-t3 TOKEN`.
For a Mac guest use `python3 scripts/android-emulator.py release-t3 TOKEN`.
On Windows itself use `python scripts/android-emulator.py release-t3 TOKEN`.
Keep the hold through review. If a hold has already expired, verify its absence
in that host's `status --summary`. Never release a different token.
