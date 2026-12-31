# Android emulator ownership

Interactive emulator work goes through T3 Code's Device panel by default:
follow `docs/agents/t3-devices.md`. Use this helper for instrumentation tests
and to recover or release a device it reserved. Switch interactive work to this
helper only when the user explicitly requests it.

## Acquire and use

Run from the repository root with Python 3.9+ and JDK 17+. On Windows use
`python` in place of `python3`. Unit tests and APK builds need no reservation.

Install Android SDK Platform-Tools, Emulator and the Google Play image specified
in [the pool configuration](../../scripts/android-emulator.json). Native Apple
Silicon Python uses `system-images;android-36.1;google_apis_playstore;arm64-v8a`.
Intel Macs and Windows use `system-images;android-36;google_apis_playstore;x86_64`.
Set `ANDROID_SDK_ROOT`, `ANDROID_HOME` or `sdk.dir` in `android/local.properties`.
On macOS the helper also checks `~/Library/Android/sdk`. Set `JAVA_HOME` to
the JDK on macOS. The helper runs the Android Gradle wrapper directly there.

For a focused check, then the full suite, use

```sh
python3 scripts/android-emulator.py test --owner "task-id: smoke" connectedDebugAndroidTest -Pandroid.testInstrumentationRunnerArguments.class=com.timebox.android.ActivityInstantPlatformTest
python3 scripts/android-emulator.py test --owner "task-id: UI tests"
```

`test` cold boots a disposable headless emulator, sets `ANDROID_SERIAL` for
Gradle and releases the device after success or failure. Arguments after the
owner replace the default `connectedDebugAndroidTest` command, so include the
task when filtering. On macOS, headless runs disable UWB, Bluetooth and the
Wi-Fi packet streamer to avoid startup hangs when the shared network simulator
is unavailable. Use a separately assigned device for tests requiring those radios.

## Windows offload

Choose Windows first for new [interactive reviews](t3-devices.md#windows-device-panel)
and compatible instrumentation. Honor explicit assignments and reuse this
chat's compatible open review device first. From the Mac, check the desktop
without starting a second agent or booting a device.

```sh
python3 scripts/android-emulator.py --windows status --summary
ssh -o BatchMode=yes -o ConnectTimeout=5 timebox-desktop 'powershell -NoProfile -NonInteractive -Command -' <<'PS'
Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory | Format-List AvailableMBytes,PercentCommittedBytesInUse
Get-CimInstance Win32_Processor | Format-List LoadPercentage
PS
```

The T3 link and SSH use separate connections. If port 22 times out, check
`tailscale status | grep -i desktop-b30l0u7` on the Mac. The Windows SSH
server listens on the desktop's Tailscale address. Keep **Run unattended**
enabled in Windows Tailscale so a desktop session disconnect doesn't take SSH
offline. Once the peer is online, repeat both probes before reserving.

If native SSH works but the WSL bridge reports `Invalid argument`,
run `ssh timebox-wsl '~/.local/share/timebox-t3-bridge/adb version'`.
This does not target a device. The bridge wrappers must preserve the
`WSL_INTEROP` socket supplied by the SSH session. Forcing
`/run/WSL/1_interop` can break Windows executable launches even when the
socket exists. Check this before attributing an install failure to the APK.

For [Windows T3 reservations](t3-devices.md#windows-device-panel) from the Mac,
`--windows` sends this worktree's helper and configuration over SSH to
`timebox-desktop` and runs native Windows Python. It keeps the Mac host,
worktree and T3 thread as the owner. No Windows checkout is needed for these queue commands.
On Windows itself run `python scripts/android-emulator.py` without `--windows`.
Both routes use the same Windows registry. Never run the queue in WSL or
copy the database across machines.

In the 2026-12-29 desktop test, three Android 16 guests reached 93% median CPU during
Settings navigation. With a fourth guest, median CPU reached 100%, available
RAM fell below 1 GiB and device operations timed out. Check for sustained
CPU or memory pressure, active builds, free disk and the required SDK image
even below the limit. Skip unhealthy or incompatible hosts. For ordinary
Windows-first routing use `--no-wait`. A busy result (exit 3 with
`Emulator pool busy`) leaves no ticket. Use [Mac admission](#mac-admission)
and try [USB overflow](usb-phones.md) before waiting there for an interactive
Dev session. For Windows-only work omit `--no-wait` and
wait on Windows. Never race hosts. After a disconnect check the original
queue for a wait or grant before retrying or switching hosts.

### Windows Dev backend

For Dev, use a Windows loopback backend. The SSH client and server disable
forwarding. With PostgreSQL 17 installed, run this in PowerShell from the
isolated checkout's `backend` directory when Docker is unavailable.

```powershell
uv run --locked --extra dev python -m scripts.windows_dev_accounts --port 18054
```

Set `PG_BIN` for a nonstandard PostgreSQL bin directory. Use a free port
matching the APK's `10.0.2.2` origin. Check `curl.exe -fsS http://127.0.0.1:18054/health`
on Windows and verify Alice in the guest. This creates a separate synthetic
dataset, so don't use it when the test requires the same database as a Mac
client. Keep the terminal open and stop with Ctrl+C to discard the cluster.
Never restart someone else's fixture or expose it on the LAN.

### Windows instrumentation

Use an isolated Windows checkout matching the exact revision and local
changes under test. Verify the commit and relevant file contents, including
new files. SSH does not sync source. Never reset the desktop's shared checkout
or copy secrets. From that verified checkout, run the [test command](#acquire-and-use)
with `python` and a unique owner. Place `--no-wait` before the Gradle arguments
when Mac fallback is allowed. A test failure after a grant is not a busy result.
Set `ANDROID_SDK_ROOT` for that process if
needed. Keep the SSH session alive and collect the exit code and test reports.
Afterward check pool status, including after a disconnect. Release or recover
only your own reservation. Report the host, revision and results.

In PowerShell quote the entire Gradle filter, for example
`'-Pandroid.testInstrumentationRunnerArguments.class=com.timebox.android.ActivityInstantPlatformTest'`.

## Host queues

On macOS and Windows, `test`, `acquire` (including `--extra`) and
`reserve-t3` share a **two-emulator limit per host and OS user** across
worktrees. Each host uses its own local SQLite registry. A reservation
counts before boot. A running guest with a matching reservation counts
once. Duplicate guests and unknown process names also consume capacity.
Older helpers, Android Studio and uncoordinated T3 starts can bypass admission.
Use updated helpers for every request.

Run one request per need in a persistent command session. Continue independent
work and collect that session's result. SQLite serializes grants in enqueue
order among eligible requests. A busy assigned device can be skipped. Waiters
retry every two seconds, including when disk space recovers. Inspect
`status --summary` for ticket, owner, worktree, candidates and granted T3 device.
For a local wait use Ctrl-C or `python3 scripts/android-emulator.py cancel TICKET`.
For a remote wait use `python3 scripts/android-emulator.py --windows cancel TICKET`
from the original Mac worktree, including after an SSH disconnect.
If grant won the race, inspect status and use the matching release procedure.

After a crash or restart, another request prunes waits without a heartbeat for
60 seconds. Requeue interrupted work. An absent T3 guest's hold expires
30 minutes after the grant or last observation of the running AVD.
Running reviews continue to count. Never manually recover another chat's device
to make room.

### Idle cleanup

Each new `test`, `acquire` or `reserve-t3` request checks the target host
for expired managed and tracked T3 sessions before admission. Waiting requests recheck every
30 seconds. This includes Windows requests sent from the Mac. No service runs
in the background. Reading status never starts cleanup.

New managed sessions on macOS and Windows become eligible after 30 minutes
without a helper command or renewal. Check `auto_cleanup` in `status` for
participation. Commands renew automatically while running. During gaps in a
manual session run `python3 scripts/android-emulator.py renew TOKEN` every
five minutes. Use [review](#leave-a-review) before handing a device to the
user. Review holds are protected until resumed or explicitly released.

Cleanup takes the slot lock and checks the token, state and expiry again.
For a running emulator the recorded launch identity and device name must
match before shutdown. Cleanup verifies process exit and free ports before
deleting disposable files and returning the slot. A busy lock, interrupted
command, uncertain launch or failed cleanup can require the owning chat to
[inspect and recover](#inspect-and-recover). Older reservations and personal
emulators are excluded.

For [tracked T3 sessions](t3-devices.md#tracking-a-session), inspect
`admission` in `status --summary`. Only a successful owner registration
starts the active lease. The queue reports `abandoned` after 30 minutes
without renewal. Device activity and queue scans do not renew it.
`review`, `reserved`, `legacy` and `blocked` sessions are excluded from
automatic shutdown. A review stays protected while running, even if all
slots are busy.

The queue can shut down an abandoned guest across threads. Under the hold
lock it rechecks expiry and matches the AVD name, serial, console listener,
process ID and start time. It verifies the AVD through local ADB before
requesting shutdown and checks for process exit before returning the slot.
The queue records `stopping` before sending the command so an interrupted
client cannot trigger a second shutdown. Check the owning panel if it persists.
It never deletes T3 AVD files. An identity mismatch or failed shutdown
blocks further automatic attempts. Inspect `shutdown_error` and report
the affected host and AVD. Never force a release or stop another thread's
device manually.

### Windows admission

The Windows scan counts a launcher and its QEMU child as one guest, including
offline emulators. Active managed reservations count even before launch.
Managed reviews and pending cleanup retain their storage, ports and
slot IDs. They consume guest capacity only while running. Resume only a
live review. For a stopped review, request a fresh guest for new work. This preserves
reservations from the earlier Windows pool without blocking all new boots.
The configured 20 GiB disk floor applies to both T3 and managed grants.

## Mac mobile builds and iOS simulators

The [mobile queue](../../scripts/mobile_queue.py) uses the same per-user SQLite
registry as Android admission. Across worktrees the Mac admits **one build or
verification command** at a time, in order among eligible tickets. It allows
two iOS simulators in addition to the Android limit. An idle review device
occupies a device slot without holding the build slot. A build waiting for
simulator capacity does not block eligible Android work.

Run `android/gradlew`, the emulator helper, `ios/verify.sh`, the account,
staging, USB and archive runners directly. They queue automatically. The
full iOS suite holds one grant through staging. For standalone commands
from the repository root use these forms.

```sh
python3 scripts/mobile_queue.py status
python3 scripts/mobile_queue.py run swift test --package-path ios/TimeboxCore
python3 scripts/mobile_queue.py sim "$SIMULATOR_ID" xcodebuild -project ios/Timebox.xcodeproj \
  -scheme TimeboxDev -destination "platform=iOS Simulator,id=$SIMULATOR_ID" build
```

Use `run` for builds without a simulator. Use `sim` with the same isolated
UUID as the destination for simulator jobs. Do not wrap an already queued
entry point. Standalone Gradle needs 25 GiB free, other jobs need 20 GiB.
Cancel a wait with Ctrl-C. The next poll or status check removes exited
processes using PID and start time. Android's read-only summary shows the
last recorded tickets before cleanup.

Before opening a new iOS simulator in T3, select a shut-down UUID from
`device_list` and run `python3 scripts/mobile_queue.py reserve "$SIMULATOR_ID"`.
Open that UUID within five minutes of the grant. An unused hold expires
automatically. Booting and booted devices count even after the hold expires.
Shut down your own isolated simulator after testing and confirm shutdown
through T3. Never stop another thread's simulator to free a slot.
Direct IDE builds, raw commands, unreserved T3 boots and older worktrees can
bypass the queue. It never interrupts running work.

## Mac admission

Follow the [host queue rules](#host-queues) and [T3 reservation steps](t3-devices.md#mac-emulator-admission).
Managed slots count until safely released, including during idle cleanup.
Each grant requires 20 GiB plus 5 GiB per projected
guest on the pool volume (25 GiB for one, 30 for two). Recheck free space
before standalone builds and defer below 25 GiB. The helper checks the
20 GiB floor again before boot and Gradle. Leave space for other work.
There is no reservation of physical bytes or interruption of running builds.

### Sizing evidence

On 2026-12-20 this 14-core, 48 GiB Mac already had three Pixel reviews or
interactive guests and two managed guests. At 11:03 free disk was 22.3 GiB,
CPU idle 6.1%, one-minute load 41.7, compressor 20 GiB, normal memory pressure
and zero swap. Five Gradle wrappers were visible together. Two Dev test/build
wrappers were still present after 4m16s and 3m43s elapsed (including waiting).
At 11:05:30 free disk was 23.1 GiB and CPU idle 0.3%. By 11:05:53 four guests
were visible, disk was 19.0 GiB, idle 0%, load 34, compressor 12 GiB, pressure
normal and swap still zero. These are mixed host samples. They cannot identify
individual build costs or successful build durations.

No extra load was safe. Two is a provisional ceiling using the existing
baseline, below the observed saturated four to five guests. The 5 GiB allowance
rounds up the observed 4.1 GiB host swing. Neither is a verified worst case.
For a future local trial start with a timed Dev build alone, then one focused
test below, then two in separate worktrees if eligible. Sample `df -k .`,
`top -l 1 -n 0`, `sysctl kern.memorystatus_vm_pressure_level vm.swapusage`
and elapsed build times. Stop escalation below 26 GiB free or the admission
threshold, at one-minute load >=14, elevated pressure, swap growth or doubled
build time. Release only owned disposable resources. No paid providers.

## Explicitly requested interactive helper sessions

`acquire --extra --owner "task-id: additional emulator"` reserves a separate
managed slot number beyond the baseline within the host limit, without changing shared
configuration or existing reservations. The extra device uses the same token,
command, release, and review lifecycle.

For interactive work, capture the token printed by `acquire`:

```sh
python3 scripts/android-emulator.py acquire --owner "task-id: prototype"
python3 scripts/android-emulator.py adb TOKEN install -r android/app/build/outputs/apk/debug/app-debug.apk
python3 scripts/android-emulator.py adb TOKEN shell am start -n com.timebox.android/.MainActivity
python3 scripts/android-emulator.py gradle TOKEN connectedDebugAndroidTest
python3 scripts/android-emulator.py renew TOKEN
python3 scripts/android-emulator.py release TOKEN
```

Use the exact returned token. The helper selects the serial for ADB and sets
`ANDROID_SERIAL` for Gradle. Device operations are serialized and revalidate
ownership under a kernel lock. Global ADB commands, including server restarts,
are excluded. Use separate worktrees for concurrent builds. Commands outside
the helper remain a behavioral boundary: raw ADB, IDE test launches, and other
device tools can bypass these safeguards, so use the helper for every operation on its reservations.

Follow the [idle cleanup](#idle-cleanup) renewal rules during gaps in interactive
work. Release temporary work after success or failure without asking the user.
Release removes the device's writable storage, AVD registration, and emulator log;
capture any diagnostic evidence needed before releasing it. Shared SDK images remain installed.

## Leave a review

Install and launch the updated app, verify the intended screen, then run:

```sh
python3 scripts/android-emulator.py review TOKEN
```

Name the device serial, token, storage root, and pending review in the final response.
Review holds do not expire. When the user finishes reviewing, or after successfully
performing their requested merge, release the matching review with
`release TOKEN --review-done`. Match the recorded owner and worktree to the task;
preserve unrelated comparisons and any device the user explicitly asked to keep.
Complete this before removing the merged worktree or a backend needed by the review.
When revising the same review, use `resume TOKEN`, update that device, and mark it
for review again. These actions need no additional routine confirmation.
A task merely finishing leaves its pending review available.

## Inspect and recover

```sh
python3 scripts/android-emulator.py status
python3 scripts/android-emulator.py status --summary
python3 scripts/android-emulator.py recover TOKEN
```

Default status is the reservation JSON list. Summary reports the actual resolved
root, free bytes, logical file lengths, allocated disk bytes, reservation counts,
and cleanup errors. Logical lengths can exceed physical allocation for sparse
images. Both forms are read-only; an absent pool remains absent.

Recovery accepts expired active reservations and retries `cleanup_pending`
immediately. It obtains the device operation lock, checks leftover command markers,
records cleanup intent, stops the matching emulator, verifies process exit, deletes
only that device's files, then frees the slot. Failed or interrupted cleanup keeps
the slot unavailable and records an error. Retry `release TOKEN` or `recover TOKEN`;
device operations and review/resume are blocked until cleanup finishes.
Old tokens cannot operate after release. Uncertain command startup or a live
host process blocks recovery. Interrupted Gradle commands also require checking
their descendants, even if the launcher has exited. For an interrupted startup, inspect the recorded
task and host processes; remove its `operation-N.json` marker only after verifying
the entire command and its descendants have ended. Never remove registry or lock
files to bypass ownership. Emulator launch identities include process creation
times and observed descendants. A `starting` launch record means startup was
interrupted before identity was confirmed: inspect the processes and descendants
before repairing that record. A live emulator with offline ADB remains pending;
verify that the recorded process has exited before retrying cleanup. PID alone is insufficient.

## Pool and isolation

The per-user pool is `~/TimeboxRuntime/emulators`. All participating
worktrees and terminals must resolve this to the same physical directory and registry.
SQLite transactions allocate atomically;
per-device kernel locks prevent release while a command is running. Treat this
directory as local operational state, not version-controlled project content.

`scripts/android-emulator.json` defines the baseline slot count, port range,
lease duration, installed system-image path, and display configuration. Ordinary
`acquire` reuses free baseline slots first. Slot numbers can grow beyond the baseline without increasing
the simultaneous guest limit on macOS or Windows.
Change the JSON only when all slots are free and all participating worktrees
can use the same configuration.
Allocation checks `min_free_space_gib` on the pool's drive inside the transaction.
This is a minimum-free-space guard, not a reservation of future disk growth. On
rejection, inspect status and release completed work; preserve pending reviews.
Both profiles use stock Android with Google Play, a 1080×2424 display at
density 420, 4 GB RAM and font scale 1.0.

Managed AVDs have separate storage and names `timebox-agent-01`, etc. Each new
reservation wipes only its managed AVD and cold boots it; release stops it and
deletes its individual files. Small registry and kernel-lock files remain reusable.
Existing personal emulators are not adopted, reset, or stopped. A port occupied
by an unrelated emulator fails safely. Personal emulators remain unmanaged.

The pool isolates devices, not backend data. Debug apps default to port 8001;
before a flow that writes data, configure an isolated test backend/database or
explicitly coordinate its data ownership. A retained review may also depend on
keeping its backend and worktree available.

## Validate helper changes

Run `python3 -m unittest discover -s scripts/tests -p 'test_android_emulator*.py'`,
then run the focused instrumentation check above. Compare `status --summary`
before and after. Confirm the test emulator exited, its files were removed and
unrelated reservations were preserved. If a release failed, inspect the recorded
cleanup error before recovery. For changes to review holds, also test the
review, resume and release transitions.
