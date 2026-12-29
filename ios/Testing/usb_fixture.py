"""Relay a running loopback Dev fixture only to a paired, wired Xcode phone."""

import argparse
import ipaddress
import json
import select
import socket
import socketserver
import subprocess
import time
from contextlib import suppress


def endpoints(connection):
    if connection["transportType"] != "wired" or connection["pairingState"] != "paired":
        raise SystemExit("Connect and trust the iPhone over USB.")
    phone = ipaddress.IPv6Address(connection["tunnelIPAddress"])
    if phone.packed[0] != 0xFD or int(phone) % (1 << 80) != 1:
        raise SystemExit("Unexpected CoreDevice tunnel address.")
    return str(phone), str(phone + 1)


def discover(device):
    result = subprocess.check_output(
        [
            "xcrun",
            "devicectl",
            "device",
            "info",
            "details",
            "--device",
            device,
            "--quiet",
            "--json-output",
            "-",
        ],
        timeout=15,
    )
    return endpoints(json.loads(result)["result"]["connectionProperties"])


class Relay(socketserver.ThreadingTCPServer):
    address_family = socket.AF_INET6
    daemon_threads = True
    allow_reuse_address = True

    def verify_request(self, request, client_address):
        return client_address[0] == self.phone


class Forward(socketserver.BaseRequestHandler):
    def handle(self):
        with socket.create_connection(("127.0.0.1", self.server.fixture_port), timeout=5) as api:
            api.settimeout(None)
            peers = {self.request: api, api: self.request}
            # XCTest can terminate the app with keep-alive connections still open.
            with suppress(ConnectionResetError, BrokenPipeError):
                while True:
                    for source in select.select(list(peers), [], [])[0]:
                        data = source.recv(65536)
                        if not data:
                            return
                        peers[source].sendall(data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device")
    parser.add_argument("--port", type=int, default=18056)
    parser.add_argument("--launch", action="store_true", help="Launch installed Timebox Dev")
    parser.add_argument("--alice", action="store_true", help="Start as Alice if signed out")
    args = parser.parse_args()
    phone, mac = discover(args.device)
    with socket.create_connection(("127.0.0.1", args.port), timeout=2):
        pass
    with Relay((mac, args.port), Forward) as server:
        server.phone = phone
        server.fixture_port = args.port
        server.timeout = 1
        launch_args = ["-TimeboxUSBHost", mac, "-TIMEBOX_DEV_PORT", str(args.port)]
        if args.alice:
            launch_args.append("-TimeboxUSBStartAlice")
        print("TimeboxDev launch arguments:", *launch_args, flush=True)
        if args.launch:
            # Foregrounding a running Dev process would keep its old fixture arguments.
            # Without the separator devicectl parses -TimeboxUSBHost as its timeout.
            result = subprocess.run(
                [
                    "xcrun",
                    "devicectl",
                    "device",
                    "process",
                    "launch",
                    "--device",
                    args.device,
                    "--terminate-existing",
                    "com.timebox.ios.dev",
                    "--",
                    *launch_args,
                ]
            )
            if result.returncode:
                raise SystemExit(result.returncode)
        # CoreDevice can retire an idle tunnel and assign a fresh prefix.
        while discover(args.device) == (phone, mac):
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                server.handle_request()
        raise SystemExit("Tunnel changed. Restart the relay and relaunch Dev.")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
