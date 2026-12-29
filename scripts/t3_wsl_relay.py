"""Installed as ~/.local/share/timebox-t3-bridge/grpc.py on timebox-wsl."""
import logging
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import threading
import time

ROOT = Path(__file__).resolve().parent
SOURCE = Path("/mnt/c/Users/Caius/AppData/Local/Temp/avd/running")
TARGET = Path.home() / ".android/avd/running"
NETSTAT = "/mnt/c/Windows/System32/netstat.exe"

# The Windows subprocess sees Windows loopback. Never pass discovery tokens
# to the command line, log, or environment.
CLIENT = """
import socket,sys,os,threading
with socket.create_connection(('127.0.0.1',int(sys.argv[1])),timeout=5) as sock:
    sock.settimeout(None)
    def upload():
        try:
            while data:=os.read(0,65536):
                sock.sendall(data)
        finally:
            sock.shutdown(socket.SHUT_WR)
    threading.Thread(target=upload,daemon=True).start()
    while data:=sock.recv(65536):
        sys.stdout.buffer.write(data)
        sys.stdout.buffer.flush()
"""


def owns_ports(pid, serial, port):
    output = subprocess.run([NETSTAT, "-ano", "-p", "tcp"], timeout=5,
                            capture_output=True, check=True).stdout.decode(errors="replace")
    owners = {serial: set(), port: set()}
    for line in output.splitlines():
        fields = line.split()
        if len(fields) == 5 and fields[3] == "LISTENING":
            number = fields[1].rsplit(":", 1)[-1]
            if number.isdigit() and int(number) in owners:
                owners[int(number)].add(fields[4])
    return serial != port and all(values == {pid} for values in owners.values())


def candidates(serial):
    for path in SOURCE.glob("pid_*.ini"):
        match = re.fullmatch(r"pid_(\d+)\.ini", path.name)
        if not match:
            continue
        try:
            data = dict(line.split("=", 1) for line in path.read_text().splitlines() if "=" in line)
            if data.get("port.serial") == str(serial) and data.get("grpc.token"):
                port = int(data["grpc.port"])
                if 0 < port <= 65535:
                    yield path, match[1], port
        except (OSError, ValueError, KeyError):
            continue


def relay(conn, port):
    with conn:
        try:
            subprocess.run([str(ROOT / "python.exe"), "-u", "-c", CLIENT, str(port)],
                           stdin=conn, stdout=conn, stderr=subprocess.DEVNULL, check=True)
        except (OSError, subprocess.SubprocessError) as error:
            logging.warning("upstream connection or transfer failed (%s)", type(error).__name__)


def serve(listener, entry, serial):
    path, pid, port = entry
    link = TARGET / f"pid_{os.getpid()}.ini"
    listener.listen(8)
    listener.settimeout(2)
    link.symlink_to(path)
    try:
        logging.info("published windows_pid=%s port=%d", pid, port)
        while path.exists():
            try:
                conn, _ = listener.accept()
            except socket.timeout:
                continue
            # Refuse a new connection if the serial or port was reused.
            try:
                if entry not in candidates(serial) or not owns_ports(pid, serial, port):
                    logging.warning("discovery changed or owner mismatch")
                    conn.close()
                    break
            except (OSError, subprocess.SubprocessError) as error:
                logging.warning("owner check unavailable (%s)", type(error).__name__)
                conn.close()
                continue
            threading.Thread(target=relay, args=(conn, port), daemon=True).start()
    finally:
        if link.is_symlink() and link.readlink() == path:
            link.unlink(missing_ok=True)
        logging.info("relay stopped")


def main(serial):
    os.environ["WSL_INTEROP"] = "/run/WSL/1_interop"
    os.umask(0o077)
    TARGET.mkdir(parents=True, exist_ok=True)
    logging.Formatter.converter = time.gmtime
    logging.basicConfig(filename=ROOT / f"relay-{serial}.log", level=logging.INFO,
                        format="%(asctime)sZ relay=%(process)d %(message)s")
    logging.info("waiting for Windows discovery")
    deadline = time.monotonic() + 300
    last = None
    while time.monotonic() < deadline:
        for entry in candidates(serial):
            _, pid, port = entry
            try:
                if not owns_ports(pid, serial, port):
                    reason = "waiting for matching Windows console and gRPC listeners"
                else:
                    with socket.socket() as listener:
                        listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                        try:
                            listener.bind(("127.0.0.1", port))
                        except OSError as error:
                            reason = f"WSL bind failed errno={error.errno}"
                        else:
                            return serve(listener, entry, serial)
            except (OSError, subprocess.SubprocessError) as error:
                reason = f"relay setup failed ({type(error).__name__})"
            if reason != last:
                logging.warning(reason)
                last = reason
        time.sleep(1)
    logging.error("discovery deadline expired")
    return 1


if __name__ == "__main__":
    sys.exit(main(int(sys.argv[1])))
