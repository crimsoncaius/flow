import concurrent.futures
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("phones", Path(__file__).parents[1] / "usb-phone.py")
phones = importlib.util.module_from_spec(spec)
spec.loader.exec_module(phones)


class DiscoveryTests(unittest.TestCase):
    def test_only_ready_usb_samsung(self):
        listing = """List of devices attached
actual device usb:42 model:SM_S918B
locked unauthorized usb:43 model:SM_S918B
wifi:1234 device model:SM_S918B
emulator-5554 device usb:99 model:SM_S918B
other device usb:88 model:Pixel
"""
        with patch.object(phones.subprocess, "check_output", return_value=listing):
            self.assertEqual(["actual"], list(phones.discover("android")))

    def test_only_trusted_wired_developer_iphone(self):
        def device(name, *, mode="enabled", reality="physical", **options):
            return dict(
                hardwareProperties=dict(reality=reality, productType="iPhone18,5", udid=name),
                connectionProperties=dict(
                    transportType="wired", pairingState="paired", tunnelState="connected"
                )
                | options,
                deviceProperties=dict(developerModeStatus=mode),
            )

        data = {
            "result": {
                "devices": [
                    device("phone"),
                    device("sim", reality="simulated"),
                    device("wifi", transportType="wireless"),
                    device("no", mode="disabled"),
                    device("gone", tunnelState="disconnected"),
                    device("no", pairingState="unpaired"),
                ]
            }
        }
        with patch.object(phones.subprocess, "check_output", return_value=json.dumps(data)):
            self.assertEqual(["phone"], list(phones.discover("ios")))


class PhoneTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.connected = {"ios": ["a"], "android": ["b"]}
        mock = patch.object(phones, "discover", side_effect=self.connected.get)
        mock.start()
        self.addCleanup(mock.stop)
        for platform in self.connected:
            self.run_action("enroll", platform)

    def run_action(self, action, platform="ios", thread="first", worktree="/repo", token=None):
        pool = phones.Phones(self.home)
        try:
            return pool.run(action, platform, token=token, thread=thread, worktree=worktree, owner="check")
        finally:
            pool.db.close()

    def test_one_winner_across_worktrees_and_independent_platforms(self):
        def attempt(i):
            try:
                return self.run_action("reserve", thread=str(i), worktree=f"/repo/{i}")
            except phones.Busy:
                return None

        with concurrent.futures.ThreadPoolExecutor(8) as executor:
            winners = [r for r in executor.map(attempt, range(8)) if r]
        self.assertEqual(["a"], [r["device"] for r in winners])
        self.assertEqual("b", self.run_action("reserve", "android")["device"])
        self.assertNotIn("token", self.run_action("status"))

    def test_expiry_and_protected_review(self):
        with patch.object(phones.time, "time", return_value=100):
            old = self.run_action("reserve")["token"]
        with patch.object(phones.time, "time", return_value=100 + phones.LEASE):
            with self.assertRaises(phones.Busy):
                self.run_action("renew", token=old)
            new = self.run_action("reserve")["token"]
            self.run_action("review", token=new)
        with self.assertRaises(phones.Busy):
            self.run_action("reserve", thread="other")
        with self.assertRaises(RuntimeError):
            self.run_action("release", token=old)
        self.run_action("resume", token=new)
        self.run_action("renew", token=new)
        self.connected["ios"] = []
        self.run_action("release", token=new)
        self.assertEqual("free", self.run_action("status")["state"])

    def test_cannot_transfer_token_or_adopt_another_phone(self):
        token = self.run_action("reserve")["token"]
        for other in (dict(thread="foreign"), dict(worktree="/other"), dict(platform="android")):
            with self.assertRaises(RuntimeError):
                self.run_action("release", token=token, **other)
        self.connected["ios"] = ["replacement"]
        with self.assertRaises(RuntimeError):
            self.run_action("enroll")
        with self.assertRaises(phones.Busy):
            self.run_action("review", token=token)
        self.run_action("release", token=token)
        with self.assertRaises(phones.Busy):
            self.run_action("reserve")
