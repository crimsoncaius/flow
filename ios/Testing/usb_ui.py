"""Run a short XCUITest journey on the current thread's reserved USB iPhone."""

import argparse
import http.client
import json
import os
import plistlib
import subprocess
import sys
import tempfile
import threading
from contextlib import closing
from pathlib import Path

import usb_fixture

ROOT = Path(__file__).resolve().parents[2]
TEST = "TimeboxUITests/USBPhoneUITests/testJourney"
DEFAULT = ["tap:shortcut.battlePlan", "wait:Draft weekly plan", "tap:shortcut.day", "wait:day.timeline"]
ARTIFACTS = ROOT / "artifacts/usb-iphone"


def step(value):
    action, _, target = value.partition(":")
    if value in ("snapshot", "screenshot", "swipe:up", "swipe:down", "swipe:left", "swipe:right"):
        return value
    if action in ("tap", "wait", "type") and target.strip() and len(target) <= 256 and target.isprintable():
        return value
    raise argparse.ArgumentTypeError(
        "Expected tap:ID, wait:ID, type:TEXT, swipe:DIRECTION, snapshot or screenshot"
    )


def ready(token):
    lease = subprocess.run(
        [sys.executable, ROOT / "scripts/usb-phone.py", "renew", "ios", token],
        stdout=subprocess.PIPE,
        timeout=35,
    )
    if lease.returncode:
        raise SystemExit("An active iPhone reservation in this thread and worktree is required.")
    device = json.loads(lease.stdout)["device"]
    state = json.loads(
        subprocess.check_output(
            [
                "xcrun",
                "devicectl",
                "device",
                "info",
                "lockState",
                "--device",
                device,
                "--quiet",
                "--json-output",
                "-",
            ],
            stderr=subprocess.DEVNULL,
            timeout=15,
        )
    )["result"]
    if state.get("passcodeRequired") is not False or state.get("unlockedSinceBoot") is not True:
        raise SystemExit("iPhone locked or lock state unknown. Unlock on the phone, then retry.")
    return device


def signing_team(device):
    if team := os.environ.get("TEAM"):
        return team
    profiles = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    for path in profiles.glob("*.mobileprovision"):
        result = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True)
        if result.returncode:
            continue
        profile = plistlib.loads(result.stdout)
        ent = profile["Entitlements"]
        if (
            device in profile.get("ProvisionedDevices", [])
            and ent.get("get-task-allow")
            and ent["application-identifier"].endswith(".com.timebox.ios.dev")
        ):
            return profile["TeamIdentifier"][0]
    raise SystemExit("Missing a signed Dev profile for this iPhone. Check Xcode signing or set TEAM.")


def verify_fixture(port):
    # Confirm the synthetic-only auth contract without issuing a token or following redirects.
    with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=3)) as api:
        api.request("POST", "/auth/v1/token?grant_type=dev", b"{}", {"Content-Type": "application/json"})
        response = api.getresponse()
        if response.status != 400 or json.loads(response.read(1024)) != {"error_code": "unknown_profile"}:
            raise SystemExit("Expected a synthetic Dev server on the selected port.")


def xcode(command, log, env=None):
    with log.open("w") as output:
        result = subprocess.run(
            command, cwd=ROOT, env=env, stdout=output, stderr=subprocess.STDOUT, timeout=240
        )
    contents = log.read_text(errors="replace")
    for line in contents.splitlines():
        if line.startswith("FLOW_USB "):
            print(line)
    if result.returncode:
        raise SystemExit(f"Xcode {command[-1]} failed. See {log}")
    return contents


def run(token, port, steps):
    device = ready(token)
    verify_fixture(port)
    ARTIFACTS.mkdir(parents=True, exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix="journey-", dir=ARTIFACTS))
    print(f"Local results in {out}", flush=True)
    build = ARTIFACTS / "build"
    cmd = [
        "xcodebuild",
        "-project",
        "ios/Timebox.xcodeproj",
        "-scheme",
        "TimeboxDev",
        "-derivedDataPath",
        str(build),
        "-destination",
        f"id={device}",
        f"DEVELOPMENT_TEAM={signing_team(device)}",
        f"-only-testing:{TEST}",
        "-parallel-testing-enabled",
        "NO",
    ]
    xcode([*cmd, "build-for-testing"], out / "build.log")
    info = build / "Build/Products/Dev-iphoneos/Timebox.app/Info.plist"
    if plistlib.loads(info.read_bytes())["CFBundleIdentifier"] != "com.timebox.ios.dev":
        raise SystemExit("Refusing to install a non-Dev build.")
    if ready(token) != device:
        raise SystemExit("iPhone reservation changed during build.")
    verify_fixture(port)
    phone, mac = usb_fixture.discover(device)
    result = out / "Flowbox.xcresult"
    with usb_fixture.Relay((mac, port), usb_fixture.Forward) as relay:
        relay.phone = phone
        relay.fixture_port = port
        thread = threading.Thread(target=relay.serve_forever, daemon=True)
        thread.start()
        try:
            contents = xcode(
                [
                    *cmd,
                    "-collect-test-diagnostics",
                    "never",
                    "-resultBundlePath",
                    str(result),
                    "test-without-building",
                ],
                out / "journey.log",
                dict(
                    os.environ,
                    TEST_RUNNER_TIMEBOX_USB_STEPS=json.dumps(steps),
                    TEST_RUNNER_TIMEBOX_USB_PORT=str(port),
                    TEST_RUNNER_TIMEBOX_USB_HOST=mac,
                ),
            )
        finally:
            relay.shutdown()
            thread.join()
    if "FLOW_USB journey complete" not in contents.splitlines():
        raise SystemExit("Journey skipped or incomplete. Inspect the local test result.")
    if "screenshot" in steps:
        subprocess.run(
            [
                "xcrun",
                "xcresulttool",
                "export",
                "attachments",
                "--path",
                result,
                "--output-path",
                out / "captures",
            ],
            check=True,
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("token", help="active iOS lease token")
    parser.add_argument("--port", type=int, required=True, help="loopback synthetic Dev fixture port")
    parser.add_argument(
        "--step", type=step, action="append", help="repeat in order, defaults to Day → Tasks → Day"
    )
    args = parser.parse_args()
    if not 1024 <= args.port <= 65535 or len(args.step or []) > 20:
        parser.error("Choose a port from 1024 to 65535 and at most 20 steps.")
    if os.environ.get("TIMEBOX_BUILD_PID") != str(os.getpid()):
        os.execv(sys.executable, [sys.executable, str(ROOT / "scripts/mobile_queue.py"), "run",
                                  sys.executable, *sys.argv])
    run(args.token, args.port, args.step or DEFAULT)


if __name__ == "__main__":
    try:
        main()
    except subprocess.TimeoutExpired:
        sys.exit("Timed out. Check for an unlock or permission prompt on the phone.")
    except (OSError, http.client.HTTPException, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        sys.exit(f"USB check failed ({type(exc).__name__}). Check the fixture, wired connection and Xcode.")
