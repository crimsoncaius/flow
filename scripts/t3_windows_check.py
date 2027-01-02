"""Read-only preflight for the Mac -> Windows/WSL T3 review workflow."""
import argparse
import http.client
import json
from pathlib import Path
import re
import socket
import subprocess
import sys
import time
import zipfile


def dev_port(apk):
    with zipfile.ZipFile(apk) as archive:
        package = "com.timebox.android.issue353.dev"
        if ("AndroidManifest.xml" not in archive.namelist()
                or package.encode("utf-16le") not in archive.read("AndroidManifest.xml")):
            raise ValueError("Expected the Flowbox Dev APK built by assembleDev.")
        ports = {int(port) for name in archive.namelist()
                 if re.fullmatch(r"classes\d*\.dex", name)
                 for port in re.findall(rb"http://10\.0\.2\.2:(\d{1,5})/", archive.read(name))}
    if len(ports) != 1 or not 1024 <= min(ports) <= 65535:
        raise ValueError("Expected one emulator Dev origin in APK. Check devUsb and devApiPort.")
    return ports.pop()


def check_dev(port):
    # Invalid profile exercises the synthetic route without issuing or rotating tokens.
    for method, path, status, key, value in [
        ("GET", "/health", 200, "status", "ok"),
        ("POST", "/auth/v1/token?grant_type=dev", 400, "error_code", "unknown_profile"),
    ]:
        connection = http.client.HTTPConnection("127.0.0.1", port, timeout=4)
        try:
            connection.request(method, path, b"{}" if method == "POST" else None,
                               {"Content-Type": "application/json"})
            response = connection.getresponse()
            data = json.loads(response.read(4096))
            if response.status == status and isinstance(data, dict) and data.get(key) == value:
                continue
        except (OSError, http.client.HTTPException, ValueError):
            pass
        finally:
            connection.close()
        raise RuntimeError(f"Windows port {port} failed {path}. Check server ownership and APK port.")
    print(f"Windows Dev health and synthetic auth route reachable on {port}. Verify account in Flowbox.")


def relay_matches(pid, serial):
    try:
        args = (Path("/proc") / pid / "cmdline").read_bytes().rstrip(b"\0").split(b"\0")
    except OSError:
        return False
    script = Path.home() / ".local/share/timebox-t3-bridge/grpc.py"
    return args[-2:] == [bytes(script), serial.encode()]


def relay_port(directory, serial):
    ports = []
    for path in directory.glob("pid_*.ini"):
        match = re.fullmatch(r"pid_(\d+)\.ini", path.name)
        if not match or not relay_matches(match[1], serial):
            continue
        try:
            fields = dict(line.split("=", 1) for line in path.read_text().splitlines() if "=" in line)
            if fields.get("port.serial") == serial and fields.get("grpc.token"):
                ports.append(int(fields["grpc.port"]))
        except (OSError, ValueError, KeyError):
            continue
    if len(ports) != 1 or not 1 <= ports[0] <= 65535:
        raise RuntimeError("Missing or ambiguous live WSL gRPC discovery. Check the emulator wrapper.")
    return ports[0]


def check_http2(port):
    # A listening WSL socket alone does not establish that python.exe reached Windows.
    with socket.create_connection(("127.0.0.1", port), timeout=4) as stream:
        stream.sendall(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n" + bytes.fromhex("000000040000000000"))
        with stream.makefile("rb") as reader:
            header = reader.read(9)
            if header[3:] != bytes.fromhex("040000000000"):
                raise RuntimeError("No HTTP/2 SETTINGS from emulator relay.")


def report(message):
    print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), message, flush=True)


def check_video(serial):
    adb = Path.home() / ".local/share/timebox-t3-bridge/adb"
    failures = []
    # serve-emu tolerates wm size failure but aborts if dumpsys power times out.
    for command, label, pattern in [
        (["wm", "size"], "display size", rb"\d+x\d+"),
        (["dumpsys", "power"], "power state", rb"mWakefulness=\w+"),
    ]:
        started = time.monotonic()
        try:
            result = subprocess.run([str(adb), "-s", "emulator-" + serial, "shell", *command],
                                    capture_output=True, timeout=5, check=True)
            if not re.search(pattern, result.stdout):
                failures.append(f"WSL adb returned no {label}")
        except subprocess.TimeoutExpired:
            failures.append(f"WSL adb {label} timed out after 5s")
        except (OSError, subprocess.CalledProcessError):
            failures.append(f"WSL adb {label} command failed")
        report(f"{label} elapsed {time.monotonic() - started:.2f}s")
    started = time.monotonic()
    try:
        port = relay_port(Path.home() / ".android/avd/running", serial)
        check_http2(port)
        report(f"relay port={port} HTTP/2 ready in {time.monotonic() - started:.2f}s")
    except RuntimeError as error:
        failures.append(str(error))
    except OSError:
        failures.append("WSL gRPC transport unavailable")
    if failures:
        raise RuntimeError(" / ".join(failures))
    print("WSL adb size, power query and HTTP/2 relay passed. Confirm a fresh T3 screenshot and live video.")


def video_preflight(serial):
    for attempt in (1, 2):
        report(f"emulator-{serial} WSL probe attempt {attempt}")
        try:
            return check_video(serial)
        except RuntimeError as error:
            report(str(error))
            if attempt == 2:
                raise RuntimeError(f"Check ~/.local/share/timebox-t3-bridge/relay-{serial}.log on WSL") from None
            report("Retrying read-only probes once after the hub cooldown")
            time.sleep(5.2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apk", type=Path, help="Flowbox Dev emulator APK")
    parser.add_argument("--serial", help="This thread's bound emulator-NNNN")
    args = parser.parse_args()
    if not args.apk and not args.serial:
        parser.error("Supply --apk or --serial or both")
    checks = []
    if args.serial:
        if not re.fullmatch(r"emulator-[0-9]{4,5}", args.serial):
            parser.error("Expected emulator-NNNN")
        checks.append(("timebox-wsl", "python3", f"video_preflight('{args.serial[9:]}')"))
    if args.apk:
        checks.append(("timebox-desktop", "python", f"check_dev({dev_port(args.apk)})"))
    failed = False
    for host, python, call in checks:
        program = (
            "__name__ = 'probe'\n" + Path(__file__).read_text(encoding="utf-8")
            + f"\ntry:\n    {call}\nexcept RuntimeError as error:\n    sys.exit(str(error))\n"
        )
        try:
            result = subprocess.run(["ssh", "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
                                     host, python, "-"], input=program.encode(), timeout=45 if host == "timebox-wsl" else 20)
            failed |= result.returncode != 0
        except subprocess.TimeoutExpired:
            print(f"{host} probe timed out", file=sys.stderr)
            failed = True
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, zipfile.BadZipFile) as error:
        sys.exit(str(error))
