import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from scripts import t3_windows_check as probe


class WindowsCheckTest(unittest.TestCase):
    def test_dev_apk_custom_port_and_ambiguous_build(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / "dev.apk"
            with zipfile.ZipFile(apk, "w") as archive:
                archive.writestr("classes2.dex", b"http://10.0.2.2:18056/")
            with self.assertRaisesRegex(ValueError, "Flowbox Dev APK"):
                probe.dev_port(apk)
            with zipfile.ZipFile(apk, "a") as archive:
                archive.writestr("AndroidManifest.xml", "com.timebox.android.issue353.dev".encode("utf-16le"))
            self.assertEqual(probe.dev_port(apk), 18056)
            with zipfile.ZipFile(apk, "a") as archive:
                archive.writestr("classes.dex", b"http://10.0.2.2:18054/")
            with self.assertRaises(ValueError):
                probe.dev_port(apk)

    @patch.object(probe.http.client, "HTTPConnection")
    def test_health_alone_is_insufficient(self, connection):
        response = connection.return_value.getresponse.return_value
        response.status = 200
        response.read.return_value = b'{"status":"ok"}'
        with self.assertRaisesRegex(RuntimeError, "auth/v1"):
            probe.check_dev(18056)
        connection.return_value.request.assert_called_with(
            "POST", "/auth/v1/token?grant_type=dev", b"{}", {"Content-Type": "application/json"})
        connection.return_value.request.side_effect = ConnectionRefusedError()
        with self.assertRaisesRegex(RuntimeError, "health"):
            probe.check_dev(18056)

    def test_only_live_matching_discovery(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "pid_42.ini").write_text("port.serial=5554\ngrpc.port=8554\ngrpc.token=dummy")
            with patch.object(probe, "relay_matches", return_value=True):
                self.assertEqual(probe.relay_port(root, "5554"), 8554)
                with self.assertRaises(RuntimeError):
                    probe.relay_port(root, "5556")
            with patch.object(probe, "relay_matches", return_value=False):
                with self.assertRaises(RuntimeError):
                    probe.relay_port(root, "5554")

    @patch.object(probe.socket, "create_connection")
    def test_listener_without_upstream(self, connect):
        stream = connect.return_value.__enter__.return_value
        stream.makefile.side_effect = [io.BytesIO(), io.BytesIO(bytes.fromhex("000000040000000000"))]
        with self.assertRaises(RuntimeError):
            probe.check_http2(8554)
        probe.check_http2(8554)

    @patch.object(probe, "relay_port", side_effect=RuntimeError("missing relay"))
    @patch.object(probe.subprocess, "run", side_effect=probe.subprocess.TimeoutExpired("adb", 5))
    def test_independent_failures(self, run, relay):
        with self.assertRaisesRegex(RuntimeError, "adb display size.*adb power state.*missing relay"):
            probe.check_video("5554")

    @patch.object(probe, "check_http2")
    @patch.object(probe, "relay_port", return_value=8554)
    @patch.object(probe.subprocess, "run")
    def test_power_timeout_despite_working_size_and_relay(self, run, relay, handshake):
        run.side_effect = [
            probe.subprocess.CompletedProcess([], 0, b"Physical size: 1080x2424"),
            probe.subprocess.TimeoutExpired("adb", 5),
        ]
        with self.assertRaisesRegex(RuntimeError, "^WSL adb power state"):
            probe.check_video("5554")
        self.assertEqual(run.call_args.args[0][-2:], ["dumpsys", "power"])
        handshake.assert_called_once_with(8554)

    @patch.object(Path, "read_bytes")
    def test_reused_linux_pid_is_not_a_relay(self, read):
        read.return_value = b"python3\0/tmp/unrelated.py\0" + b"5554\0"
        self.assertFalse(probe.relay_matches("42", "5554"))
        script = Path.home() / ".local/share/timebox-t3-bridge/grpc.py"
        read.return_value = b"python3\0" + bytes(script) + b"\0" + b"5554\0"
        self.assertTrue(probe.relay_matches("42", "5554"))
        self.assertFalse(probe.relay_matches("42", "5556"))

    @patch.object(probe.time, "sleep")
    @patch.object(probe, "check_video")
    def test_single_retry_then_stop(self, check, sleep):
        check.side_effect = [RuntimeError("slow"), None]
        probe.video_preflight("5554")
        sleep.assert_called_once_with(5.2)
        check.side_effect = RuntimeError("still slow")
        with self.assertRaisesRegex(RuntimeError, "relay-5554.log"):
            probe.video_preflight("5554")
        self.assertEqual(check.call_count, 4)
