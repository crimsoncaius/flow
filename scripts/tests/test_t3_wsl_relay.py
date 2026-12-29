from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from scripts import t3_wsl_relay as bridge


class RelayTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name).resolve()
        self.target = root / "wsl"
        self.target.mkdir()
        paths = patch.multiple(bridge, SOURCE=root, TARGET=self.target)
        paths.start()
        self.addCleanup(paths.stop)
        self.path = root / "pid_123.ini"
        self.path.write_text("port.serial=5554\ngrpc.port=8554\ngrpc.token=dummy\n")

    @patch.object(bridge.subprocess, "run")
    def test_windows_listener_identity(self, run):
        console = b"TCP 127.0.0.1:5554 0.0.0.0:0 LISTENING 123\r\n"
        grpc = b"TCP [::1]:8554 [::]:0 LISTENING 123\r\n"
        for output in [console, grpc, console + grpc.replace(b"123", b"456"),
                       console + grpc + grpc.replace(b"123", b"456")]:
            run.return_value.stdout = output
            self.assertFalse(bridge.owns_ports("123", 5554, 8554))
        run.return_value.stdout = console + grpc
        self.assertTrue(bridge.owns_ports("123", 5554, 8554))

    def test_ignores_partial_and_other_discovery(self):
        self.assertEqual(list(bridge.candidates(5556)), [])
        self.path.write_text("port.serial=5554\ngrpc.token=partial")
        self.assertEqual(list(bridge.candidates(5554)), [])

    @patch.object(bridge, "owns_ports", return_value=False)
    def test_reuse_closes_connection_and_removes_own_link(self, owns):
        listener, conn = Mock(), Mock()
        def accept():
            self.assertEqual(next(self.target.iterdir()).resolve(), self.path)
            return conn, None
        listener.accept.side_effect = accept
        with self.assertLogs(level="WARNING") as logs:
            bridge.serve(listener, next(bridge.candidates(5554)), 5554)
        self.assertNotIn("dummy", str(logs.output))
        conn.close.assert_called_once()
        self.assertEqual(list(self.target.iterdir()), [])
