import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "mobile_queue.py"
spec = importlib.util.spec_from_file_location("mobile_queue", SCRIPT)
queue = importlib.util.module_from_spec(spec)
spec.loader.exec_module(queue)


def job(ticket, kind="run", device=None, granted=None, worktree="one"):
    return dict(id=ticket, kind=kind, device=device, granted=granted, worktree=worktree)


class AdmissionTests(unittest.TestCase):
    def test_fifo_and_disk(self):
        rows = [job(1, "gradle"), job(2, "sim", "A"), job(3)]
        states = {"A": "Shutdown"}
        self.assertEqual(queue.eligible(rows, states, 25), 1)
        self.assertEqual(queue.eligible(rows, states, 24), 2)
        self.assertIsNone(queue.eligible(rows, states, 19))
        rows[1]["granted"] = 1
        self.assertIsNone(queue.eligible(rows, states, 30))

    def test_simulators_include_pending_boot_and_unknown_owners(self):
        rows = [job(1, "reserve", "A", 1), job(2, "sim", "C"), job(3, "gradle")]
        states = {"A": "Shutdown", "B": "Booted", "C": "Shutdown"}
        self.assertEqual(queue.eligible(rows, states, 30), 3)
        states["A"] = "Booted"
        self.assertEqual(queue.eligible(rows, states, 30), 3)
        states["B"] = "Shutdown"
        self.assertEqual(queue.eligible(rows, states, 30), 2)
        rows[1]["device"] = "A"
        rows[1]["worktree"] = "other"
        self.assertEqual(queue.eligible(rows, states, 30), 3)

    def test_existing_destination_needs_no_new_slot(self):
        rows = [job(1, "sim", "A")]
        self.assertEqual(queue.eligible(rows, {"A": "Booted", "B": "Booting"}, 30), 1)

    def test_ios_first_registry_supports_android_status(self):
        spec = importlib.util.spec_from_file_location("pool", SCRIPT.with_name("android-emulator.py"))
        pool = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(pool)
        with tempfile.TemporaryDirectory() as tmp, patch.object(pool, "running_avds", return_value=[]):
            queue.connect(Path(tmp)).close()
            reader = pool.Pool(tmp, readonly=True)
            self.assertEqual(reader.summary()["reservation_counts"]["active"], 0)
            reader.db.close()
            writer = pool.Pool(tmp)
            self.assertTrue(writer.has_table("mobile_jobs"))
            writer.db.close()

    @unittest.skipUnless(sys.platform == "darwin", "Mac process identity")
    def test_expiry_and_reused_pid(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(queue, "HOME", Path(tmp)):
            db = queue.connect(queue.HOME)
            with db:
                db.execute("INSERT INTO mobile_jobs(pid,started) VALUES (?, 'old')", (os.getpid(),))
                db.execute("INSERT INTO mobile_jobs(granted) VALUES (1)")
                db.execute("INSERT INTO mobile_jobs(granted) VALUES (?)", (time.time(),))
            queue.poll(db)
            self.assertEqual([row["id"] for row in queue.jobs(db)], [3])
            db.close()

    @unittest.skipUnless(sys.platform == "darwin", "Mac queue")
    def test_cross_worktree_exec_cancellation_and_recovery(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            db = queue.connect(root / "TimeboxRuntime/emulators")
            self.addCleanup(db.close)

            def start(name, kind, program):
                script = root / name / "scripts/mobile_queue.py"
                script.parent.mkdir(parents=True)
                script.write_bytes(SCRIPT.read_bytes())
                child = subprocess.Popen([sys.executable, script, kind, sys.executable, "-c", program],
                                         env=dict(os.environ, HOME=tmp))
                self.addCleanup(child.wait)
                self.addCleanup(child.kill)
                return child

            def wait_for(predicate):
                deadline = time.monotonic() + 10
                while not predicate():
                    self.assertLess(time.monotonic(), deadline)
                    time.sleep(0.05)

            if queue.shutil.disk_usage(tmp).free < 25 * 1024**3:
                self.skipTest("Host is below the standalone build floor")
            first = start("ios", "run", "import time; time.sleep(60)")
            wait_for(lambda: any(r["granted"] for r in queue.jobs(db)))
            cancelled = start("cancel", "gradle", "raise SystemExit(1)")
            wait_for(lambda: len(queue.jobs(db)) == 2)
            last = start("android", "gradle", "raise SystemExit(17)")
            wait_for(lambda: len(queue.jobs(db)) == 3)
            self.assertEqual([bool(r["granted"]) for r in queue.jobs(db)], [True, False, False])
            cancelled.terminate()
            cancelled.wait(timeout=5)
            first.kill()
            first.wait(timeout=5)
            self.assertEqual(last.wait(timeout=10), 17)

    @unittest.skipUnless(sys.platform == "darwin", "Mac shell entry points")
    def test_verify_hands_one_grant_to_staging(self):
        # Keep the real shell entry points. Replace build tools and device
        # inventory so this test never opens a simulator or compiles the app.
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            if queue.shutil.disk_usage(root).free < 20 * 1024**3:
                self.skipTest("Below build disk floor")
            scripts = root / "scripts"
            scripts.mkdir()
            (scripts / SCRIPT.name).write_bytes(SCRIPT.read_bytes())
            (scripts / "prepare_phone_router.py").touch()
            ios = root / "ios"
            (ios / "Testing").mkdir(parents=True)
            for name in ("verify.sh", "Testing/verify_staging.sh"):
                queue.shutil.copy(SCRIPT.parents[1] / "ios" / name, ios / name)
            (ios / "Testing/test_staging.py").write_text(
                "import unittest\nclass Smoke(unittest.TestCase):\n    def test_stub(self): pass\n")
            (ios / "Testing/staging.py").write_text("raise SystemExit(23)\n")
            device = "00000000-0000-0000-0000-000000000001"
            commands = {
                "xcrun": """echo '{"devices":{"runtime.iOS-27":[{"udid":"%s","state":"Shutdown"}]}}'""" % device,
                "swift": 'test "$PPID" = "$TIMEBOX_BUILD_PID"',
                "xcodebuild": 'echo "$4" > variant',
                "plutil": """
                variant=$(cat variant)
                id=com.timebox.ios.$(echo "$variant" | sed 's/Timebox//' | tr A-Z a-z)
                if [ "$variant" = TimeboxBeta ]; then id=com.caiuschew.flow; fi
                case "$2" in
                    TimeboxEnvironment) echo "${variant#Timebox}" ;;
                    TimeboxActivityGroup) echo "group.$id.activity" ;;
                    EXAppExtension*) echo com.apple.deviceactivityui.report-extension ;;
                    NSExtension*) echo com.apple.widgetkit-extension ;;
                    CFBundleIdentifier)
                        case "$5" in
                            *ActivityReport*) echo "$id.activity" ;;
                            *TimeboxControls*) echo "$id.controls" ;;
                            *) echo "$id" ;;
                        esac ;;
                esac""",
            }
            for name, body in commands.items():
                command = root / name
                command.write_text("#!/bin/sh\n" + body + "\n")
                command.chmod(0o755)
            result = subprocess.run([ios / "verify.sh"], timeout=20,
                                    env=dict(os.environ, HOME=tmp, SIMULATOR_ID=device,
                                             PATH=tmp + ":" + os.environ["PATH"]))
            self.assertEqual(result.returncode, 23)
            db = queue.connect(root / "TimeboxRuntime/emulators")
            self.assertEqual([r["kind"] for r in queue.jobs(db)], ["sim"])
            db.close()
