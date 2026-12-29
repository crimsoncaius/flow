"""Exclusive leases for this Mac's two enrolled USB Dev phones. Never starts or stops a phone."""

import argparse
import json
import os
import sqlite3
import subprocess
import sys
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HOME = Path.home() / "TimeboxRuntime" / "phones"
MODELS = {"ios": "iPhone 17e", "android": "Samsung SM-S918B"}
LEASE = 30 * 60


class Busy(RuntimeError):
    pass


def discover(platform):
    if platform == "ios":
        data = subprocess.check_output(
            ["xcrun", "devicectl", "list", "devices", "--quiet", "--json-output", "-"], timeout=20
        )
        for device in json.loads(data)["result"]["devices"]:
            hw = device["hardwareProperties"]
            conn = device["connectionProperties"]
            if (
                hw.get("reality") == "physical"
                and hw.get("productType") == "iPhone18,5"
                and conn.get("transportType") == "wired"
                and conn.get("pairingState") == "paired"
                and conn.get("tunnelState") == "connected"
                and device["deviceProperties"].get("developerModeStatus") == "enabled"
            ):
                yield hw["udid"]
    else:
        sdk = (
            os.environ.get("ANDROID_SDK_ROOT")
            or os.environ.get("ANDROID_HOME")
            or Path.home() / "Library/Android/sdk"
        )
        data = subprocess.check_output(
            [str(Path(sdk) / "platform-tools/adb"), "devices", "-l"], text=True, timeout=10
        )
        for line in data.splitlines():
            fields = line.split()
            if (
                len(fields) > 2
                and fields[1] == "device"
                and "model:SM_S918B" in fields[2:]
                and any(x.startswith("usb:") for x in fields[2:])
                and not fields[0].startswith("emulator-")
                and ":" not in fields[0]
            ):
                yield fields[0]


class Phones:
    def __init__(self, home=HOME):
        home.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.db = sqlite3.connect(home / "registry.sqlite", timeout=10)
        self.db.row_factory = sqlite3.Row
        self.db.execute("""CREATE TABLE IF NOT EXISTS phones (
            platform TEXT PRIMARY KEY, device TEXT UNIQUE NOT NULL, token TEXT UNIQUE,
            owner TEXT, thread TEXT, worktree TEXT, state TEXT, renewed REAL)""")

    def run(self, action, platform, *, thread, worktree, owner=None, token=None):
        if action not in ("status", "enroll") and not thread:
            raise RuntimeError("Run this command in the owning T3 thread.")
        # Keep slow device discovery outside the cross-worktree write lock.
        connected = set(discover(platform)) if action != "release" else set()
        with self.db:
            self.db.execute("BEGIN IMMEDIATE")
            row = self.db.execute("SELECT * FROM phones WHERE platform=?", (platform,)).fetchone()
            if action == "enroll":
                if len(connected) != 1:
                    raise Busy("Connect exactly one eligible phone of this model.")
                device = connected.pop()
                if row and row["device"] != device:
                    raise RuntimeError("A different phone is enrolled. Refusing to replace it.")
                self.db.execute(
                    "INSERT OR IGNORE INTO phones(platform,device) VALUES (?,?)", (platform, device)
                )
                return {"enrolled": MODELS[platform]}
            present = bool(row and row["device"] in connected)
            now = time.time()
            state = row["state"] if row else None
            if state == "active" and now - row["renewed"] >= LEASE:
                state = "expired"
            if action == "status":
                return {
                    "model": MODELS[platform],
                    "enrolled": bool(row),
                    "connected": present,
                    "state": state or "free",
                    "owner": row["owner"] if state else None,
                }
            if action == "reserve":
                if not present or state in ("active", "review"):
                    raise Busy("Phone unavailable or reserved. Use the virtual device workflow.")
                token = uuid.uuid4().hex
                self.db.execute(
                    """UPDATE phones SET state='active', token=?, owner=?, thread=?,
                                   worktree=?, renewed=? WHERE platform=?""",
                    (token, owner, thread, worktree, now, platform),
                )
                state = "active"
            else:
                if (
                    not row
                    or not token
                    or (row["token"], row["thread"], row["worktree"]) != (token, thread, worktree)
                ):
                    raise RuntimeError("No matching phone reservation in this thread and worktree.")
                if action == "release":
                    self.db.execute(
                        """UPDATE phones SET token=NULL,owner=NULL,thread=NULL,worktree=NULL,
                                       state=NULL,renewed=NULL WHERE token=?""",
                        (token,),
                    )
                    return {"released": MODELS[platform]}
                before, after = {
                    "renew": ("active", "active"),
                    "review": ("active", "review"),
                    "resume": ("review", "active"),
                }[action]
                if not present or state != before:
                    raise Busy(f"Expected an attached phone with a {before} reservation.")
                self.db.execute("UPDATE phones SET state=?,renewed=? WHERE token=?", (after, now, token))
                state = after
            return {"platform": platform, "device": row["device"], "token": token, "state": state}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    for action in ("status", "enroll", "reserve", "renew", "review", "resume", "release"):
        p = actions.add_parser(action)
        p.add_argument("platform", choices=MODELS)
        if action == "reserve":
            p.add_argument("--owner", required=True)
        elif action not in ("status", "enroll"):
            p.add_argument("token")
    args = parser.parse_args()
    phones = Phones()
    try:
        result = phones.run(**vars(args), thread=os.getenv("T3CODE_THREAD_ID"), worktree=str(ROOT))
        print(json.dumps(result))
    finally:
        phones.db.close()


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, sqlite3.Error, ValueError, subprocess.SubprocessError) as error:
        print(f"USB phone: {error}", file=sys.stderr)
        sys.exit(3 if isinstance(error, Busy) else 1)
