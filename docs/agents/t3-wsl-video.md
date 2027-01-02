# T3 Windows WSL2 video incident · 29 December 2026

## Evidence for an upstream report

On a Mac connected to timebox-wsl, Pixel_9a_2 (emulator-5554) was discoverable
but the panel stayed at “Connecting video…”. Expected live frames and usable
touch mapping. Native Windows ADB reportedly returned the size. Reopening
the panel and restarting ADB reportedly did not restore video.

- Mac T3 server traces show three serve-emu screenshot HTTP 503 responses at
  16:28:17, 16:46:44 and 16:47:13 Singapore time, taking 10.2–11.1 seconds.
- WSL hub.log records five initial size and twelve touch geometry failures
  at the 5000 ms command deadline. These lines lack timestamps and serials.
  Expo Device Hub 0.26.1 vendor/serve-emu/dist/grpc-session.js uses
  `adb -s SERIAL shell wm size` in the background lane for display size.
  A native shell success does not measure the hub queue or WSL interop.
- The incident-era emulator wrapper spawned grpc.py only for an explicit `-port N`.
  It discarded relay errors. The relay publishes a Linux PID symlink to
  Windows discovery and listens on WSL loopback while the Windows file exists.
  serve-emu's emulator-grpc.js filters dead PIDs and connects over HTTP/2.
  A direct Windows boot skips that setup. The missing relay was reported
  **after** a direct cold boot. The recovered host had a discovery symlink
  and a second hub startup. Video returned after both interventions.

The initial trigger remains unknown. A stalled hub command queue, WSL
interop delay or a broken relay are candidates. The reported gRPC
cancellations do not identify which happened first. Missing discovery can
break gRPC but does not explain a slow ADB command by itself. No evidence
isolates the effect of the hub restart.

## Reproduction and recovery

1. On an isolated host follow the [queue and bind steps](t3-devices.md).
   Start a Windows AVD through T3. Record the probe result, time to first
   frame, a fresh screenshot result and whether touch changes the panel.
2. For an upstream test harness simulate a missing Linux discovery entry
   with working native ADB, then separately delay the ADB size command past
   five seconds with a healthy relay. Test recovery when each dependency
   returns. Do not remove discovery or inject delays on a shared host.
   These are fault cases, not a deterministic reproduction of the first stall.
3. Request separate hub diagnostics for queue wait, ADB execution, discovery,
   HTTP/2 connection and first frame. Re-resolve the endpoint and discard
   failed per-device capture state on reconnect. Show a bounded error with
   retry instead of an indefinite spinner. Log timestamps and serials only,
   never hub URLs, query strings, discovery contents or credentials.
4. In normal work quote a T3 failure, try its advice once and stop device
   work on repetition. Report the failed probe stage. Never restart shared
   ADB or the hub, boot directly, wipe data or kill relay processes.
   If identity changed, leave the emulator untouched and escalate to its
   owner. For a disposable guest owned by this thread, after review ends
   follow [lifecycle](t3-devices.md#lifecycle), confirm shutdown and release,
   then reserve afresh through T3. For persistent failures arrange isolated
   host maintenance with the owner. Check wrapper invocation and relay
   discovery before considering a hub restart, testing one change at a time.

## Separate Flowbox Dev symptom

The local Dev APK used 10.0.2.2:18056 and Windows served 127.0.0.1:18056.
The staged Windows APK could not be read, so the installed origin is unverified.
A passing health check cannot establish that the guest reached the server
at startup. The synthetic server keeps sessions in memory and disables
access logs. Android AccountAuthHttp maps a recognized invalid refresh to
INVALID_SESSION and other request failures to UNAVAILABLE. AccountAuthTest
covers clearing the invalid credential. “Could not verify this account”
indicates UNAVAILABLE. Neither a stale token nor an outage at startup is
confirmed. Follow the [account check](t3-devices.md#windows-wsl2-readiness)
before handoff.

## Isolated retest · 29 December 2026

A fresh T3 reservation for Pixel_9a_3 reused emulator-5554 with a different
process. The wrapper published discovery on boot and removed it on shutdown.
The WSL size and HTTP/2 probes passed throughout. Six T3 screenshots across
sign-in, planner, failure and recovery succeeded in 0.9–3.2 seconds. The hub
deadline count stayed at 17, even with Bluetooth crash and Pixel Launcher
unresponsive dialogs. This checks still capture and interaction. Continuous
panel playback was not independently observed. The original stall did not recur.

With a dedicated Windows Dev server on port 18495, sign in as Alice, stop
only that disposable server and relaunch. The probe failed health and Flowbox
showed “Could not verify this account”. Start a fresh synthetic server on the
same port. Health and auth probes now pass. Retry showed “Your session has
expired. Sign in again.” Signing in again restored the planner through another
relaunch. A late health check can therefore miss an earlier outage. This
does not establish that an outage caused the original incident.

Both Windows server shutdowns logged NotImplementedError for the battle plan
listener's loop.add_reader. The API processes exited and PostgreSQL stopped.
No causal link to startup authentication or video was established.

## Capture startup fault injection

Run from the Mac repository root. This loads the installed Expo Device Hub
0.26.1 serve-emu modules in a separate WSL Node process. It uses a private
ADB stub, a loopback HTTP/2 emulator fixture, RGB888, gRPC input and real
software H.264 encoding. It needs no AVD and never connects to the shared
hub. The test exercises the router's pre-upgrade video readiness check and
a concurrent screenshot POST. It does not render T3's panel or test scrcpy.

```sh
ssh -T timebox-wsl '
  set -e
  cd ~/.t3/device/tools/expo-device-hub@0.26.1/node_modules/expo-device-hub/vendor/serve-emu/dist
  bridge=$HOME/.local/share/timebox-t3-bridge
  root=$bridge/ffmpeg/root/usr
  export LD_LIBRARY_PATH=$(find "$root/lib" -type d | paste -sd:)
  export SERVE_EMU_FFMPEG=$root/bin/ffmpeg
  timeout 120 "$bridge/node-v22.24.0-linux-x64/bin/node" --input-type=module -
' < scripts/reproduce-t3-video.mjs
```

| Injected condition | Startup result | Screenshot |
| --- | --- | --- |
| Healthy | Ready in under a second | 200 |
| Only wm size times out | Ready after about 5 seconds | 200 |
| Both wm size and dumpsys power time out | Power query fails before any image RPC, about 10 seconds | 503 |
| Four busy executor slots after discovery | Both queries expire in the queue before ADB starts, about 10 seconds | 503 |
| HTTP/2 works but getScreenshot never replies | Probe fails after 5 seconds | 503 |
| Slow wm size plus silent getScreenshot | Probe fails after 10 seconds | 503 |
| Probe works but no first stream frame | First frame times out after 10 seconds | 503 |
| No discovery and simulated activation never becomes reachable | Endpoint startup fails after about 10 seconds | 503 |

Video readiness and screenshots share pending capture startup. Failure at
that stage yields 503 before the screenshot handler runs. The router caches
a failure for five seconds. In the fixture, restoring the dependency and
retrying immediately still failed. Retrying after 5.2 seconds succeeded
without restarting the hub. When T3 advises a retry, allow this cooldown
after restoring connectivity before the single retry.

The original Mac traces record status and elapsed time but omit the failure
body. Several independent causes fit those timings. Request that T3 surface
the sanitized startup stage from the 503 response, including the power query,
endpoint activation, unary image probe or first frame. A successful HTTP/2
preflight alone cannot establish that the emulator is returning frames.

## What to measure on the next incident

In Hub 0.26.1, serve-emu's exec.js starts the deadline **before** queue
admission. Its default executor allows four active commands. A background
size query can wait behind three default commands, leaving one slot for an
interactive power query. With four slots occupied, both can expire without
starting. The queued test verifies discovery ran and neither shell command
ran. This reproduces the 5-second warning and 10-second 503 without a slow
emulator or broken relay. We have no historical queue measurements.

In a separate check, 12 WSL wrapper invocations of `adb version` ran
sequentially and 12 ran four at a time. Maximum elapsed times were 136 and
201 ms respectively. This covers current process launch overhead only.
It says nothing about device response time during the incident.

1. **T3 and Expo Device Hub** — Record queue wait and child runtime
   separately, plus active and queued counts by lane at timeout. The
   executor already provides getExecSnapshot(). Emit an explicit stage
   code when a job expires before spawn. Include a timestamp and a
   per-launch identifier because serials can be reused.
2. **Panel recovery** — In Expo's dist/server/index.mjs, attachEmuSocket
   catches an ensure failure and closes the socket without a reason.
   Expose a safe stage code and retry delay. After the five-second cooldown,
   make one automatic retry for the affected session, then show a visible
   error and manual retry. Test that concurrent consumers share one retry.
3. **WSL bridge** — Log relay bind, discovery, upstream connect and exit
   outcomes without tokens. Check that discovery matches the current Windows
   process before publishing it. Alert on a missing or mismatched relay.
   Avoid automatic restarts until ownership is verified.
4. **Flowbox workflow** — Keep the external preflight and a fresh panel
   capture as separate checks. A green preflight bypasses the hub queue.
   If it passes while the panel fails, record both results with timestamps.
   Treat repeated touch refresh warnings separately from startup failures.
   The periodic poll runs after capture startup and its errors are caught.

Do not increase timeouts or parallelism based solely on this reproduction.
Longer deadlines also prolong waits behind stuck jobs. Prioritize scheduling
changes only if incident telemetry confirms contention.

## Managed WSL relay

The existing timebox-wsl emulator wrapper invokes
`~/.local/share/timebox-t3-bridge/grpc.py` for each explicit console port.
The installed [relay source](../../scripts/t3_wsl_relay.py) assumes the
current Windows SDK user, WSL interop socket and bridge Python symlink.
It checks Windows listener ownership before publishing discovery and again
on each new connection. Both the console and gRPC listeners must belong to
the PID in the discovery filename. Startup retries binding within a five-minute
window. It never starts a guest, restarts ADB or takes over a listener.

For emulator-5554, inspect `~/.local/share/timebox-t3-bridge/relay-5554.log`
on timebox-wsl. Substitute the bound console port for other devices. Match
the UTC time and relay PID to the current launch. The log records discovery,
publication, setup or transfer failures and exit. Do not copy discovery files
or publish hub URLs. A direct Windows boot still skips this wrapper.

For maintenance only, with the Windows queue idle, check the installed version
against the repository and preserve any host-only changes. From the repo root
use this for a reviewed update. Existing relay processes are unaffected.

```sh
ssh -T timebox-wsl '
  set -eu
  cd ~/.local/share/timebox-t3-bridge
  umask 077
  stage=$(mktemp ./grpc.py.XXXXXXXX)
  cat > "$stage"
  python3 -m py_compile "$stage"
  cp -p grpc.py "grpc.py.backup.$(date -u +%Y%m%dT%H%M%SZ)"
  mv "$stage" grpc.py
' < scripts/t3_wsl_relay.py
```

The first deployment saved `grpc.py.pre-b34` in that directory. To roll
back that deployment on an idle host, first confirm the current file still
matches the deployed revision, then copy the backup to a temporary file
and rename it over `grpc.py`. Leave the backup intact. Verify on a fresh
T3 reservation. Check the automatic bind probe, touch and screenshot, then
confirm shutdown and removal of the relay's own discovery link.
