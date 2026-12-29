import concurrent.futures
import importlib.util
import json
from pathlib import Path
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("pool", Path(__file__).parents[1] / "android-emulator.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
real_running_avds = module.running_avds


class AdmissionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.pool = module.Pool(temp.name)
        self.addCleanup(self.pool.db.close)
        self.pool.stop = lambda row: None
        self.running = []
        self.space = 30
        for mock in (patch.object(module, "MAC", True), patch.object(module, "WINDOWS", False),
                     patch.object(module, "running_avds", return_value=self.running),
                     patch.object(module, "free_space", side_effect=lambda path: self.space * 1024**3)):
            mock.start()
            self.addCleanup(mock.stop)

    def test_fifo_release_and_cancel(self):
        pool = self.pool
        hold = pool.claim("review", devices=["Pixel"])
        self.running.append("Pixel")
        first = pool.claim("first")

        def request(name):
            peer = module.Pool(pool.home)
            try:
                return peer.claim(name, extra=True)
            finally:
                peer.db.close()

        def wait_for(count):
            deadline = time.monotonic() + 5
            while len(pool.queue()) != count:
                if time.monotonic() > deadline:
                    self.fail(pool.queue())
                time.sleep(.01)

        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as executor:
            try:
                a = executor.submit(request, "a")
                wait_for(2)
                b = executor.submit(request, "b")
                wait_for(3)
                c = executor.submit(request, "c")
                wait_for(4)
                self.assertFalse(pool.cancel(hold["token"]))
                pool.cancel(pool.queue()[2]["token"])
                pool.release(first["token"])
                with self.assertRaisesRegex(RuntimeError, "cancelled"):
                    b.result(6)
                granted = a.result(6)
                self.assertFalse(c.done())
                pool.release(granted["token"])
                pool.release(c.result(6)["token"])
            finally:
                for row in pool.queue():
                    pool.cancel(row["token"])
        with self.assertRaisesRegex(RuntimeError, "still running"):
            pool.release_t3(hold["token"])
        self.running.clear()
        pool.release_t3(hold["token"])
        self.assertEqual([], pool.queue())

    def test_disk_wait_and_interrupt(self):
        self.space = 22
        with patch.object(module.time, "sleep", side_effect=KeyboardInterrupt):
            with self.assertRaises(KeyboardInterrupt):
                self.pool.claim("low")
        self.assertEqual([], self.pool.queue())
        self.assertEqual([], self.pool.rows())
        self.space = 25
        self.pool.claim("one")

        def restore(seconds):
            self.assertEqual(1, len(self.pool.rows()))
            self.space = 30

        with patch.object(module.time, "sleep", side_effect=restore) as sleep:
            self.pool.claim("two")
            sleep.assert_called_once()

    def test_busy_assignment_skipped_and_dead_waiter_reaped(self):
        self.running.append("Pixel")
        with self.pool.db:
            self.pool.db.executemany(
                "INSERT INTO admission(token,candidates,heartbeat) VALUES (?,?,?)",
                [("dead", "[]", 0), ("busy", '["Pixel"]', time.time())])
        self.pool.claim("eligible")
        self.assertEqual(["busy"], [r["token"] for r in self.pool.queue()])

    def test_stale_absent_hold_only(self):
        self.pool.claim("gone", devices=["Pixel"])
        self.pool.claim("live", devices=["Pixel", "Pixel2"])
        self.running.append("Pixel2")
        with self.pool.db:
            self.pool.db.execute("UPDATE admission SET heartbeat=0")
        self.pool.claim("next")
        self.assertEqual(["Pixel2"], [r["device"] for r in self.pool.queue()])

    def test_waiting_request_reclaims_after_expiry_without_another_request(self):
        pool = self.pool
        old = pool.claim("orphan")
        self.running.append("Personal")
        clock = time.time()

        def advance(_):
            nonlocal clock
            clock += pool.config["lease_seconds"] + 1

        with patch.object(module.time, "sleep", side_effect=advance) as sleep, \
             patch.object(module.time, "time", side_effect=lambda: clock), \
             patch.object(module.time, "monotonic", side_effect=lambda: clock):
            new = pool.claim("waiting")
        sleep.assert_called_once()
        self.assertEqual(old["id"], new["id"])
        self.assertNotEqual(old["token"], new["token"])
        self.assertEqual([], pool.queue())

    def test_renew_or_review_after_scan_wins_under_the_slot_lock(self):
        pool = self.pool
        renewed = pool.claim("renew")
        review = pool.claim("review")
        with pool.db:
            pool.db.execute("UPDATE slots SET touched=0")
        release = pool.release

        def after_scan(token, **options):
            pool.touch(token, "review" if token == review["token"] else None)
            release(token, **options)

        with patch.object(pool, "release", side_effect=after_scan), patch.object(pool, "stop") as stop:
            with self.assertRaises(module.QueueBusy):
                pool.claim("blocked", wait=False)
            stop.assert_not_called()
        self.assertEqual("active", pool.get(renewed["token"])["state"])
        self.assertEqual("review", pool.get(review["token"])["state"])
        self.assertEqual([], pool.queue())

    def test_idle_sweep_skips_legacy_review_pending_and_locked_slots(self):
        pool = self.pool
        locked = pool.claim("busy")
        with pool.db:
            pool.db.execute("UPDATE slots SET touched=0")
            pool.db.executemany(
                "INSERT INTO slots(id,token,state,touched,auto_cleanup) VALUES (?,?,?,0,?)",
                [(2, "legacy", "active", 0), (3, "review", "review", 1),
                 (4, "pending", "cleanup_pending", 1)])
        before = pool.rows()
        with pool.lock(locked), patch.object(pool, "stop") as stop:
            with self.assertRaises(module.QueueBusy):
                pool.claim("blocked", wait=False)
            stop.assert_not_called()
        self.assertEqual(before, pool.rows())

    def test_interrupted_or_unverified_work_is_preserved(self):
        pool = self.pool
        first, second = pool.claim("gradle"), pool.claim("startup")
        marker = pool.home / "operation-1.json"
        marker.write_text('{"kind":"gradle","pid":123}')
        pool.update(second["token"], launch='{"phase":"starting","processes":[]}')
        with pool.db:
            pool.db.execute("UPDATE slots SET touched=0")
        with patch.object(pool, "stop") as stop:
            pool.reclaim_idle()
            marker.unlink()
            pool.device_paths(first)[2].write_text("unverified")
            pool.reclaim_idle()
            stop.assert_not_called()
        self.assertEqual(["active", "active"], [r["state"] for r in pool.rows()])

    def test_unmatched_online_device_is_never_sent_shutdown(self):
        pool = self.pool
        row = pool.claim("gone")
        pool.update(row["token"], touched=0, launch=json.dumps({
            "phase": "running", "processes": [{"pid": 42, "started": "old"}]}))
        with patch.object(pool, "stop", module.Pool.stop.__get__(pool)), \
             patch.object(module, "emulator_processes", return_value=[]), \
             patch.object(pool, "identity", return_value=True), patch.object(pool, "adb") as adb:
            pool.claim("other", wait=False)
            adb.assert_not_called()
        current = pool.get(row["token"])
        self.assertEqual("cleanup_pending", current["state"])
        self.assertIn("live launch identity", current["cleanup_error"])

    def test_unregistered_devices_block_and_pending_cleanup_counts(self):
        row = self.pool.claim("pending")
        self.pool.touch(row["token"], "cleanup_pending")
        self.running.append("other")
        with patch.object(module.time, "sleep", side_effect=KeyboardInterrupt):
            with self.assertRaises(KeyboardInterrupt):
                self.pool.claim("extra", extra=True)
        self.assertEqual("cleanup_pending", self.pool.get(row["token"])["state"])

    def test_disk_drop_after_grant_blocks_gradle_but_allows_release(self):
        row = self.pool.claim("granted")
        self.space = 19
        with self.assertRaisesRegex(RuntimeError, "Low disk space"):
            self.pool.operation(row["token"], "gradle", ["connectedDebugAndroidTest"])
        self.pool.release(row["token"])

    def test_mac_process_names(self):
        listing = """qemu-system-aarc /sdk/qemu-system-aarch64-headless -avd Pixel_9_API_37 -port 5554
qemu-system-aarc /sdk/qemu-system-aarch64-headless -avd timebox-agent-01 -port 5580
zsh /bin/zsh -c /sdk/qemu-system-aarch64 -avd Fake
qemu-system-aarc /sdk/qemu-system-aarch64 -port 5556"""
        with patch.object(module.subprocess, "run") as ps:
            ps.return_value.stdout = listing
            self.assertEqual(["Pixel_9_API_37", "timebox-agent-01", None],
                             real_running_avds())


@patch.object(module, "MAC", False)
@patch.object(module, "WINDOWS", True)
class WindowsAdmissionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.running = []
        for mock in (patch.object(module, "running_avds", return_value=self.running),
                     patch.object(module, "free_space", return_value=20 * 1024**3)):
            mock.start()
            self.addCleanup(mock.stop)

    def pool(self, worktree="windows"):
        pool = module.Pool(self.root, worktree=worktree)
        self.addCleanup(pool.db.close)
        return pool

    def test_launcher_child_quoted_names_and_unknown_process(self):
        processes = [
            (100, 1, 'emulator.exe -avd "Pixel_9a"'),
            (101, 100, 'qemu-system-x86_64-headless.exe -avd "Pixel_9a" -port 5554'),
            (200, 1, 'emulator.exe @Starting'),
            (300, 1, 'qemu-system-x86_64.exe -port 5560'),
        ]
        with patch.object(module, "emulator_processes", return_value=[
            dict(pid=pid, parent=parent, command=command) for pid, parent, command in processes
        ]):
            self.assertEqual(["Pixel_9a", "Starting", None], real_running_avds())

    def test_competing_worktrees_share_last_slot(self):
        self.running.append("unmanaged")
        pool = self.pool()
        barrier = threading.Barrier(8, timeout=10)

        def race(i):
            peer = module.Pool(self.root, worktree=str(i))
            try:
                barrier.wait()
                try:
                    return peer.claim(f"agent-{i}", devices=["Pixel"] if i % 2 else (), wait=False)
                except module.QueueBusy:
                    return None
            finally:
                peer.db.close()

        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as executor:
            wins = [r for r in executor.map(race, range(8)) if r]
        self.assertEqual(1, len(wins))
        self.assertEqual(1, len(pool.rows()) + len(pool.queue()))
        self.assertTrue(all(r["device"] for r in pool.queue()))

    def test_competing_sweeps_stop_an_expired_slot_once(self):
        pool = self.pool()
        row = pool.claim("expired")
        pool.update(row["token"], touched=0)
        self.running.append("Personal")
        scanned = threading.Barrier(2, timeout=10)
        stopped = []

        def request(worktree):
            peer = module.Pool(self.root, worktree=worktree)
            release = peer.release

            def after_scan(token, **options):
                scanned.wait()
                release(token, **options)

            peer.release = after_scan
            peer.stop = lambda current: stopped.append(current["token"])
            try:
                return peer.claim(worktree, wait=False)
            except module.QueueBusy:
                return None
            finally:
                peer.db.close()

        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as executor:
            grants = [r for r in executor.map(request, ["a", "b"]) if r]
        self.assertEqual([row["token"]], stopped)
        self.assertEqual(1, len(grants))
        self.assertEqual(grants[0], pool.get(grants[0]["token"]))
        self.assertEqual([], pool.queue())

    def test_remote_request_reclaims_only_verified_idle_managed_guest(self):
        native = self.pool()
        row = native.claim("crashed agent")
        name = native.name(row)
        self.running.extend(["Personal", name])
        native.update(row["token"], touched=0, launch=json.dumps({
            "phase": "running", "processes": [{"pid": 42, "started": "verified"}]}))
        process = dict(pid=42, started="verified", parent=1, command=f"emulator.exe -avd {name} -port 5580")
        avd, _, _ = native.device_paths(row)
        avd.mkdir(parents=True)
        mac = self.pool("mac:/review")

        def command(target, args, **kwargs):
            self.assertFalse(mac.db.in_transaction)
            self.assertEqual(row["token"], target["token"])
            if args == ["emu", "kill"]:
                self.running.remove(name)
            return module.subprocess.CompletedProcess([], 0, name + "\nOK\n")

        with patch.object(module, "emulator_processes", side_effect=[[process], []]), \
             patch.object(mac, "adb", side_effect=command) as adb, \
             patch.object(mac, "ports_free", return_value=True):
            grant = mac.claim("next", devices=["Pixel"], wait=False)
        self.assertEqual([["emu", "avd", "name"], ["emu", "kill"]], [c.args[1] for c in adb.call_args_list])
        self.assertEqual("Pixel", grant["device"])
        self.assertEqual(["Personal"], self.running)
        self.assertFalse(avd.exists())
        self.assertEqual("free", native.rows()[0]["state"])

    def test_busy_fallback_prunes_only_absent_t3_holds_and_dead_waiters(self):
        pool = self.pool()
        pool.claim("gone", devices=["Gone"])
        live = pool.claim("review", devices=["Live"])
        self.running.extend(["Live", "Other"])
        with pool.db:
            pool.db.execute("INSERT INTO admission(token,candidates,heartbeat) VALUES ('dead','[]',0)")
            pool.db.execute("UPDATE admission SET heartbeat=0")
        with patch.object(pool, "stop") as stop:
            with self.assertRaises(module.QueueBusy):
                pool.claim("fallback", devices=["Gone"], wait=False)
            stop.assert_not_called()
        self.assertEqual([live["token"]], [r["token"] for r in pool.queue()])

    def test_remote_hold_uses_owner_and_shares_capacity_with_instrumentation(self):
        mac = self.pool("mac:/worktree")
        native = self.pool()
        hold = mac.claim("review", devices=["Pixel"])
        with self.assertRaisesRegex(RuntimeError, "worktree"):
            native.release_t3(hold["token"])
        with self.assertRaisesRegex(module.QueueBusy, "devices busy"):
            native.claim("same", devices=["pixel"], wait=False)
        self.running.append("PIXEL")
        managed = native.claim("test", wait=False)
        self.running.append(native.name(managed))
        with self.assertRaisesRegex(module.QueueBusy, "2/2"):
            native.claim("extra", extra=True, wait=False)
        with self.assertRaisesRegex(RuntimeError, "still running"):
            mac.release_t3(hold["token"])
        self.running.remove("PIXEL")
        mac.release_t3(hold["token"])
        self.assertEqual("Other", native.claim("next", devices=["Other"], wait=False)["device"])
        self.assertEqual(2, native.summary()["windows_limit"])

    def test_legacy_offline_reviews_remain_reserved_without_blocking_admission(self):
        pool = self.pool()
        old = dict(pool.config)
        old.pop("apple_silicon_image")
        with pool.db:
            pool.db.execute("UPDATE settings SET config=?", (json.dumps(old, sort_keys=True),))
            for i, state in enumerate(["review", "review", "cleanup_pending"], 1):
                pool.db.execute("INSERT INTO slots (id,token,state) VALUES (?,?,?)", (i, str(i), state))
        before = pool.rows()
        new = self.pool()
        self.running.append("timebox-agent-01")
        self.assertEqual(4, new.claim("fresh", wait=False)["id"])
        self.assertEqual(before, new.rows()[:3])
        with self.assertRaises(module.QueueBusy):
            new.claim("full", devices=["Pixel"], wait=False)
        with self.assertRaisesRegex(RuntimeError, "configuration differs"):
            module.Pool(self.root, config=dict(old, first_port=5600))

    def test_only_live_windows_reviews_can_resume(self):
        pool = self.pool()
        row = pool.claim("review")
        token = row["token"]
        pool.touch(token, "review")
        with self.assertRaisesRegex(RuntimeError, "offline"):
            pool.touch(token, "active")
        self.assertEqual("review", pool.get(token)["state"])
        self.running.append(pool.name(row))
        pool.touch(token, "active")
        self.assertEqual("active", pool.get(token)["state"])
        pool.stop = lambda row: self.running.clear()
        pool.release(token)
        self.assertEqual("free", pool.rows()[0]["state"])

    def test_no_wait_respects_fifo_and_removes_its_own_ticket(self):
        pool = self.pool()
        with pool.db:
            pool.db.execute("INSERT INTO admission(token,worktree,candidates,heartbeat) VALUES (?,?,?,?)",
                            ("prior", "windows", '["Pixel"]', time.time()))
        with self.assertRaisesRegex(module.QueueBusy, "earlier eligible"):
            pool.claim("late", wait=False)
        self.assertEqual(["prior"], [r["token"] for r in pool.queue()])
        self.assertFalse(self.pool("other").cancel("prior"))
        self.assertTrue(pool.cancel("prior"))
        self.running.extend(["Pixel", None])
        with patch.object(module, "Pool", return_value=pool):
            self.assertEqual(3, module.cli(["test", "--no-wait", "--owner", "blocked"]))
        self.assertEqual([], pool.queue())

    def test_windows_waiter_gets_released_slot_and_stale_hold_expires(self):
        pool = self.pool()
        hold = pool.claim("stale", devices=["Pixel"])
        self.running.append("Other")
        with patch.object(module.time, "sleep") as sleep:
            def expire(_):
                self.assertEqual(2, len(pool.queue()))
                with pool.db:
                    pool.db.execute("UPDATE admission SET heartbeat=0 WHERE token=?", (hold["token"],))
            sleep.side_effect = expire
            grant = pool.claim("next", devices=["Other", "Pixel"])
        sleep.assert_called_once()
        self.assertEqual("Pixel", grant["device"])
        self.assertEqual([grant["token"]], [row["token"] for row in pool.queue()])


class T3LifecycleTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.running = []
        self.serial = "emulator-5554"
        self.binding = dict(serial=self.serial, pid=123, started="original")
        for mock in (patch.object(module, "MAC", True), patch.object(module, "WINDOWS", False),
                     patch.object(module, "running_avds", return_value=self.running),
                     patch.object(module, "free_space", return_value=40 * 1024**3),
                     patch.object(module, "process_start_seconds", side_effect=lambda _: time.time())):
            mock.start()
            self.addCleanup(mock.stop)
        identity = patch.object(module, "console_process", return_value=self.binding)
        self.identity = identity.start()
        self.addCleanup(identity.stop)
        self.owner = module.Pool(temp.name, thread_id="original")
        self.addCleanup(self.owner.db.close)
        self.peer = module.Pool(temp.name, thread_id="other")
        self.addCleanup(self.peer.db.close)
        self.token = self.owner.claim("setup", devices=["Pixel"])["token"]
        self.running.append("Pixel")

    def bind(self):
        self.owner.change_t3(self.token, "bind-t3", self.serial)

    def age(self):
        with self.owner.db:
            self.owner.db.execute("UPDATE admission SET renewed=0 WHERE token=?", (self.token,))

    def state(self):
        return self.peer.summary()["admission"][0]["t3_state"]

    def test_renewal_review_resume_and_scans(self):
        self.bind()
        self.age()
        self.assertEqual("abandoned", self.state())
        self.owner.change_t3(self.token, "renew-t3")
        self.assertEqual("active", self.state())
        self.owner.change_t3(self.token, "review-t3")
        self.age()
        with patch.object(self.peer, "t3_console") as console:
            with self.assertRaises(module.QueueBusy):
                self.peer.claim("next", devices=["Pixel"], wait=False)
            console.assert_not_called()
        self.assertEqual("review", self.state())
        with self.assertRaises(RuntimeError):
            self.owner.change_t3(self.token, "renew-t3")
        self.owner.change_t3(self.token, "resume-t3")
        self.assertEqual("active", self.state())
        renewed = self.owner.queue()[0]["renewed"]
        self.peer.claim("another", devices=["Other"], wait=False)
        self.assertEqual(renewed, self.owner.queue()[0]["renewed"])

    def test_foreign_thread_cannot_bind_mark_or_release_in_same_worktree(self):
        with self.assertRaisesRegex(RuntimeError, "thread"):
            self.peer.change_t3(self.token, "bind-t3", self.serial)
        self.bind()
        with self.assertRaisesRegex(RuntimeError, "thread"):
            self.peer.change_t3(self.token, "review-t3")
        self.running.clear()
        with self.assertRaisesRegex(RuntimeError, "thread"):
            self.peer.release_t3(self.token)
        self.owner.release_t3(self.token)

    def test_registration_refuses_existing_launch_and_old_grant(self):
        with patch.object(module, "process_start_seconds", return_value=1):
            with self.assertRaisesRegex(RuntimeError, "before"):
                self.bind()
        self.age()
        with self.assertRaisesRegex(RuntimeError, "Expired"):
            self.bind()
        with patch.object(self.peer, "t3_console") as console:
            self.peer.reclaim_idle()
            self.assertEqual("reserved", self.state())
            with self.owner.db:
                self.owner.db.execute("UPDATE admission SET t3_state=NULL, thread_id=NULL")
            self.peer.reclaim_idle()
            self.assertEqual("legacy", self.state())
            console.assert_not_called()

    def test_recheck_under_lock_after_review_wins_race(self):
        self.bind()
        self.age()
        with patch.object(self.peer, "t3_console") as console:
            with self.owner.t3_hold(self.token):
                self.peer.reclaim_idle()
            self.owner.change_t3(self.token, "review-t3")
            self.peer.reclaim_t3(self.token)
            console.assert_not_called()
        self.assertEqual("review", self.state())

    def test_verified_shutdown_precedes_handoff_and_never_deletes_avd(self):
        self.bind()
        self.age()
        def command(serial, *args):
            self.assertFalse(self.peer.db.in_transaction)
            self.assertEqual(self.serial, serial)
            if args == ("kill",):
                self.running.clear()
            return ["Pixel", "OK"]
        with patch.object(self.peer, "t3_console", side_effect=command) as console, \
             patch.object(module, "emulator_processes", return_value=[]), \
             patch.object(self.peer, "delete_device") as delete:
            grant = self.peer.claim("next", devices=["Pixel"], wait=False)
            delete.assert_not_called()
        self.assertEqual([(self.serial, "avd", "name"), (self.serial, "kill")],
                         [call.args for call in console.call_args_list])
        self.assertNotEqual(self.token, grant["token"])
        self.assertEqual([grant["token"]], [r["token"] for r in self.owner.queue()])
        with self.assertRaises(RuntimeError):
            self.owner.change_t3(self.token, "renew-t3")

    def test_reused_pid_after_device_name_check_blocks_shutdown(self):
        self.bind()
        self.age()
        self.identity.side_effect = [self.binding, dict(self.binding, started="replacement")]
        with patch.object(self.peer, "t3_console", return_value=["Pixel"]) as console:
            self.peer.reclaim_idle()
            self.peer.reclaim_idle()
            console.assert_called_once_with(self.serial, "avd", "name")
        self.assertEqual("blocked", self.state())

    def test_wrong_console_name_keeps_slot(self):
        self.bind()
        self.age()
        with patch.object(self.peer, "t3_console", return_value=["Personal"]) as console:
            with self.assertRaises(module.QueueBusy):
                self.peer.claim("next", devices=["Pixel"], wait=False)
            console.assert_called_once_with(self.serial, "avd", "name")
        self.assertEqual("blocked", self.state())

    def test_unconfirmed_exit_never_repeats_kill(self):
        self.bind()
        self.age()
        live = dict(pid=123, started="original", command="qemu -avd Pixel")
        with patch.object(self.peer, "t3_console", return_value=["Pixel"]) as console, \
             patch.object(module, "emulator_processes", return_value=[live]), patch.object(module.time, "sleep"):
            self.peer.reclaim_idle()
            self.peer.reclaim_idle()
            self.assertEqual(2, console.call_count)
        self.assertEqual("blocked", self.state())
        self.assertIn("unconfirmed", self.peer.queue()[0]["shutdown_error"])

    def test_interrupted_client_persists_shutdown_attempt(self):
        self.bind()
        self.age()
        with patch.object(self.peer, "t3_console", side_effect=[["Pixel"], KeyboardInterrupt]) as console:
            with self.assertRaises(KeyboardInterrupt):
                self.peer.reclaim_idle()
            self.owner.reclaim_idle()
            self.assertEqual(2, console.call_count)
        self.assertEqual("stopping", self.state())
        self.running.clear()
        with self.owner.db:
            self.owner.db.execute("UPDATE admission SET heartbeat=0")
        self.peer.claim("retry", devices=["Pixel"], wait=False)
        self.assertEqual("reserved", self.state())

    def test_design_reference_and_missing_owner_cannot_be_bound(self):
        self.running.clear()
        self.owner.release_t3(self.token)
        self.token = self.owner.claim("reference", devices=["Pixel_9_API_37_9"])["token"]
        with self.assertRaisesRegex(RuntimeError, "reference"):
            self.bind()
        self.owner.release_t3(self.token)
        self.owner.thread_id = ""
        self.token = self.owner.claim("outside T3", devices=["Pixel"])["token"]
        with self.assertRaisesRegex(RuntimeError, "T3 thread"):
            self.bind()
        self.assertEqual("reserved", self.state())


class ConsoleIdentityTests(unittest.TestCase):
    def test_listener_matches_unique_guest_on_both_hosts(self):
        guest = dict(pid=123, parent=1, started="start", command='qemu -avd "Pixel"')
        with patch.object(module, "emulator_processes", return_value=[guest]) as processes, \
             patch.object(module.subprocess, "run") as run:
            for windows, output in [(True, " TCP  127.0.0.1:5554  0.0.0.0:0  LISTENING  123"),
                                    (False, "p123\nf39\nf40")]:
                with patch.object(module, "WINDOWS", windows):
                    run.return_value.stdout = output
                    processes.return_value = [guest]
                    self.assertEqual(123, module.console_process("Pixel", "emulator-5554")["pid"])
                    with self.assertRaises(RuntimeError):
                        module.console_process("Other", "emulator-5554")
                    processes.return_value = [guest, dict(guest, pid=456)]
                    with self.assertRaises(RuntimeError):
                        module.console_process("Pixel", "emulator-5554")
                    processes.return_value = [dict(guest, pid=456)]
                    with self.assertRaises(RuntimeError):
                        module.console_process("Pixel", "emulator-5554")
            with self.assertRaises(RuntimeError):
                module.console_process("Pixel", "physical")


class RemoteQueueTests(unittest.TestCase):
    @patch.object(module, "MAC", True)
    @patch.object(module, "WINDOWS", False)
    def test_windows_request_keeps_user_input_out_of_ssh_command(self):
        owner = 'review "one" & other'
        with patch.object(module.subprocess, "run") as ssh:
            ssh.return_value.returncode = 3
            ssh.return_value.stdout = "review-mac\n"
            result = module.main(["--windows", "reserve-t3", "--no-wait", "--owner", owner, "Pixel"])
        self.assertEqual(3, result)
        command = ssh.call_args.args[0]
        self.assertEqual(["timebox-desktop", "python", "-u", "-"], command[-4:])
        self.assertNotIn(owner, " ".join(command))
        source = ssh.call_args.kwargs["input"].decode()
        self.assertIn(ascii(owner), source)
        self.assertIn(ascii(f"review-mac:{module.ROOT}"), source)
        compile(source, "<stdin>", "exec")

    @patch.object(module, "WINDOWS", False)
    @patch.object(module, "windows_queue")
    @patch.object(module.subprocess, "run")
    def test_probe_only_after_successful_bind_and_preserve_hold(self, run, queue):
        args = ["--windows", "bind-t3", "private-ticket", "emulator-5554"]
        queue.return_value = 1
        self.assertEqual(module.main(args), 1)
        run.assert_not_called()
        queue.return_value = 0
        run.return_value.returncode = 1
        self.assertEqual(module.main(args), 0)
        self.assertEqual(run.call_args.args[0][-2:], ["--serial", "emulator-5554"])
        self.assertNotIn("private-ticket", run.call_args.args[0])
