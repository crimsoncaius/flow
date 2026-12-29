import argparse
import json
import plistlib
from types import SimpleNamespace
from unittest.mock import MagicMock

import pytest
import usb_ui


@pytest.mark.parametrize(
    "action", ["open:Settings", "tap:", "wait: ", "swipe:near", "screenshot:home", "type:a\nb"]
)
def test_bad_step(action):
    with pytest.raises(argparse.ArgumentTypeError):
        usb_ui.step(action)


def test_steps():
    for action in [*usb_ui.DEFAULT, "snapshot", "screenshot", "swipe:left", "type:Demo: Plan"]:
        assert usb_ui.step(action) == action


@pytest.mark.parametrize(
    "status,body,accepted",
    [
        (400, b'{"error_code":"unknown_profile"}', True),
        (400, b'{"error_code":"unrecognized"}', False),
        (200, b'{"error_code":"unknown_profile"}', False),
        (302, b"", False),
    ],
)
def test_only_loopback_dev_server(monkeypatch, status, body, accepted):
    connection = MagicMock()
    monkeypatch.setattr(usb_ui.http.client, "HTTPConnection", connection)
    api = connection.return_value
    response = api.getresponse.return_value
    response.status = status
    response.read.return_value = body
    if accepted:
        usb_ui.verify_fixture(18468)
    else:
        with pytest.raises(SystemExit, match="synthetic Dev"):
            usb_ui.verify_fixture(18468)
    connection.assert_called_once_with("127.0.0.1", 18468, timeout=3)
    api.close.assert_called_once()


def test_ownership_required_before_lock_check(monkeypatch):
    renew = MagicMock(return_value=SimpleNamespace(returncode=3))
    monkeypatch.setattr(usb_ui.subprocess, "run", renew)
    check = MagicMock()
    monkeypatch.setattr(usb_ui.subprocess, "check_output", check)
    with pytest.raises(SystemExit, match="reservation"):
        usb_ui.run("expired", 18056, usb_ui.DEFAULT)
    assert renew.call_args.args[0][-3:] == ["renew", "ios", "expired"]
    check.assert_not_called()


@pytest.mark.parametrize(
    "state",
    [
        {},
        {"passcodeRequired": True, "unlockedSinceBoot": True},
        {"passcodeRequired": False, "unlockedSinceBoot": False},
    ],
)
def test_locked_or_unknown_phone_stops_before_build(monkeypatch, state):
    lease = SimpleNamespace(returncode=0, stdout=b'{"device":"phone"}')
    monkeypatch.setattr(usb_ui.subprocess, "run", MagicMock(return_value=lease))
    check = MagicMock(return_value=json.dumps({"result": state}))
    monkeypatch.setattr(usb_ui.subprocess, "check_output", check)
    with pytest.raises(SystemExit, match="locked"):
        usb_ui.run("lease", 18056, usb_ui.DEFAULT)
    assert "phone" in check.call_args.args[0]


@pytest.fixture
def runner(tmp_path, monkeypatch):
    monkeypatch.setattr(usb_ui, "ARTIFACTS", tmp_path)
    info = tmp_path / "build/Build/Products/Dev-iphoneos/Timebox.app/Info.plist"
    info.parent.mkdir(parents=True)
    info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.timebox.ios.dev"}))
    ready = MagicMock(side_effect=["phone", "phone"])
    monkeypatch.setattr(usb_ui, "ready", ready)
    monkeypatch.setattr(usb_ui, "signing_team", lambda _: "team")
    monkeypatch.setattr(usb_ui, "verify_fixture", MagicMock())
    monkeypatch.setattr(usb_ui.usb_fixture, "discover", lambda _: ("fd12:1:2::1", "fd12:1:2::2"))
    relay = MagicMock()
    monkeypatch.setattr(usb_ui.usb_fixture, "Relay", relay)
    build = MagicMock(return_value="FLOW_USB journey complete\n")
    monkeypatch.setattr(usb_ui, "xcode", build)
    return SimpleNamespace(info=info, ready=ready, build=build, relay=relay)


def test_dev_only_single_test_and_clean_relay(runner):
    usb_ui.run("lease", 18468, usb_ui.DEFAULT)
    assert runner.ready.call_count == 2
    cmd, _, env = runner.build.call_args.args
    assert cmd[cmd.index("-scheme") + 1] == "TimeboxDev"
    assert cmd[cmd.index("-destination") + 1] == "id=phone"
    assert "-only-testing:TimeboxUITests/USBPhoneUITests/testJourney" in cmd
    assert env["TEST_RUNNER_TIMEBOX_USB_HOST"] == "fd12:1:2::2"
    assert env["TEST_RUNNER_TIMEBOX_USB_PORT"] == "18468"
    assert json.loads(env["TEST_RUNNER_TIMEBOX_USB_STEPS"]) == usb_ui.DEFAULT
    runner.relay.return_value.__enter__.return_value.shutdown.assert_called_once()


def test_no_install_after_device_change(runner):
    runner.ready.side_effect = ["phone", "other"]
    with pytest.raises(SystemExit, match="changed"):
        usb_ui.run("lease", 18056, usb_ui.DEFAULT)
    runner.relay.assert_not_called()


def test_wrong_bundle(runner):
    runner.info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.timebox.ios.review"}))
    with pytest.raises(SystemExit, match="non-Dev"):
        usb_ui.run("lease", 18056, usb_ui.DEFAULT)
    runner.relay.assert_not_called()


def test_incomplete_journey_fails_and_stops_relay(runner):
    runner.build.return_value = "TEST SUCCEEDED"
    with pytest.raises(SystemExit, match="incomplete"):
        usb_ui.run("lease", 18056, usb_ui.DEFAULT)
    runner.relay.return_value.__enter__.return_value.shutdown.assert_called_once()
