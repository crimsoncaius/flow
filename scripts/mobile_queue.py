"""Mac build and iOS simulator admission in the Android pool's host registry."""
import argparse
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
HOME = Path.home() / "TimeboxRuntime" / "emulators"
SIM_LIMIT = 2
BOOT_GRACE = 300


def simulators():
    raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"], timeout=20)
    return {d["udid"].upper(): d["state"] for runtime, devices in json.loads(raw)["devices"].items()
            if ".iOS-" in runtime for d in devices}


def identity(pid):
    # exec preserves both fields. A recycled PID must not keep a dead job alive.
    result = subprocess.run(["ps", "-p", str(pid), "-o", "lstart=,stat="],
                            text=True, stdout=subprocess.PIPE, env=dict(os.environ, LC_ALL="C", TZ="UTC"))
    if result.returncode == 1 and not result.stdout.strip():
        return None
    result.check_returncode()
    start, state = result.stdout.strip().rsplit(None, 1)
    return None if state.startswith("Z") else start


def connect(home):
    home.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(home / "registry.sqlite", timeout=30)
    db.row_factory = sqlite3.Row
    db.execute("""CREATE TABLE IF NOT EXISTS mobile_jobs (
        id INTEGER PRIMARY KEY AUTOINCREMENT, worktree TEXT, kind TEXT, device TEXT,
        pid INTEGER, started TEXT, granted REAL)""")
    return db


def jobs(db):
    return [dict(row) for row in db.execute("SELECT * FROM mobile_jobs ORDER BY id")]


def eligible(rows, states, free):
    busy = {device for device, state in states.items() if state != "Shutdown"}
    active = [row for row in rows if row["granted"]]
    busy.update(row["device"] for row in active if row["device"])
    building = any(row["kind"] != "reserve" for row in active)
    for row in rows:
        if row["granted"]:
            continue
        device = row["device"]
        if device:
            if device not in states or (device not in busy and len(busy) >= SIM_LIMIT):
                continue
            if any(r["device"] == device and r["worktree"] != row["worktree"] for r in active):
                continue
        if free < (25 if row["kind"] == "gradle" else 20):
            continue
        if building and row["kind"] != "reserve":
            continue
        return row["id"]
    return None


def poll(db, ticket=None):
    # Probe CoreSimulator outside the shared write lock. Retry if another
    # worktree changed the queue while collecting the device snapshot.
    rows = jobs(db)
    stale = set()
    for row in rows:
        if row["pid"] is None:
            if time.time() - row["granted"] >= BOOT_GRACE:
                stale.add(row["id"])
        elif identity(row["pid"]) != row["started"]:
            stale.add(row["id"])
    states = {}
    if ticket and any(r["device"] and r["id"] not in stale for r in rows):
        try:
            states = simulators()
        except (OSError, subprocess.SubprocessError):
            # An unavailable CoreSimulator must not break Android builds.
            if any(r["id"] == ticket and r["device"] for r in rows):
                raise
    free = shutil.disk_usage(HOME).free / 1024**3
    with db:
        db.execute("BEGIN IMMEDIATE")
        if rows != jobs(db):
            return False
        db.executemany("DELETE FROM mobile_jobs WHERE id=?", [(i,) for i in stale])
        if ticket is None:
            return True
        rows = jobs(db)
        mine = next(r for r in rows if r["id"] == ticket)
        if mine["device"] and mine["device"] not in states:
            raise SystemExit("Unknown or unavailable iOS simulator. Choose an available UUID.")
        if eligible(rows, states, free) != ticket:
            return False
        db.execute("UPDATE mobile_jobs SET granted=?, pid=? WHERE id=?",
                   (time.time(), None if mine["kind"] == "reserve" else os.getpid(), ticket))
        return True


def acquire(db, kind, device):
    pid = os.getpid()
    with db:
        ticket = db.execute("""INSERT INTO mobile_jobs(worktree,kind,device,pid,started)
                               VALUES (?,?,?,?,?)""",
                            (str(ROOT), kind, device, pid, identity(pid))).lastrowid
    try:
        announced = False
        while not poll(db, ticket):
            if not announced:
                print(f"Waiting for mobile queue ticket {ticket} ({kind}). "
                      "Inspect with python3 scripts/mobile_queue.py status", file=sys.stderr, flush=True)
                announced = True
            time.sleep(2)
        return ticket
    except BaseException:
        with db:
            db.execute("DELETE FROM mobile_jobs WHERE id=?", (ticket,))
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=["status", "reserve", "sim", "run", "gradle"])
    parser.add_argument("args", nargs=argparse.REMAINDER)
    options = parser.parse_args()
    kind, args = options.kind, options.args
    device = None
    if kind in ("reserve", "sim"):
        try:
            device = str(uuid.UUID(args.pop(0))).upper()
        except (IndexError, ValueError):
            parser.error("Specify an iOS simulator UUID.")
    needs_command = kind not in ("status", "reserve")
    if bool(args) != needs_command:
        parser.error("run, sim and gradle require a command. status and reserve take no command.")
    if kind == "gradle" and os.environ.get("TIMEBOX_MANAGED_GRADLE") == "1":
        # A managed guest already passed the projected disk check at boot.
        kind = "managed-gradle"
    db = connect(HOME)
    if kind == "status":
        while not poll(db):
            time.sleep(0.1)
        print(json.dumps({"jobs": jobs(db), "simulator_limit": SIM_LIMIT,
                          "booted": [d for d, state in simulators().items() if state != "Shutdown"],
                          "free_gib": round(shutil.disk_usage(HOME).free / 1024**3, 1)}, indent=2))
        return
    ticket = acquire(db, kind, device)
    db.close()
    if kind == "reserve":
        print(f"Granted {device} (ticket {ticket}). Open in T3 within five minutes.")
        return
    # Keep shell signal semantics and exit status. Next poll reaps finished jobs.
    os.environ["TIMEBOX_BUILD_PID"] = str(os.getpid())
    os.execvp(args[0], args)


if __name__ == "__main__":
    main()
