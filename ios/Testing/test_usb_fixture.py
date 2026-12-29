import socket
import threading

import pytest
from usb_fixture import Forward, Relay, endpoints


def test_only_paired_wired_tunnel():
    connection = dict(transportType="wired", pairingState="paired", tunnelIPAddress="fdab:1:2::1")
    assert endpoints(connection) == ("fdab:1:2::1", "fdab:1:2::2")
    for change in [
        dict(transportType="wireless"),
        dict(pairingState="unpaired"),
        dict(tunnelIPAddress="2001:db8:2::1"),
        dict(tunnelIPAddress="fdab:1:2::3"),
    ]:
        with pytest.raises(SystemExit):
            endpoints(connection | change)


def test_relay_restricts_peer_and_forwards_both_ways():
    with socket.create_server(("127.0.0.1", 0)) as fixture, Relay(("::1", 0), Forward) as relay:
        relay.fixture_port = fixture.getsockname()[1]
        relay.phone = "::1"
        assert not relay.verify_request(None, ("fdab:1:2::3", 1234))
        relay.timeout = 3
        fixture.settimeout(3)
        worker = threading.Thread(target=relay.handle_request)
        worker.start()
        with socket.create_connection(relay.server_address[:2], timeout=3) as phone:
            phone.sendall(b"request")
            with fixture.accept()[0] as api:
                api.settimeout(3)
                assert api.recv(7, socket.MSG_WAITALL) == b"request"
                api.sendall(b"reply")
                assert phone.recv(5, socket.MSG_WAITALL) == b"reply"
        worker.join()


def test_launch_passes_timebox_flags_after_separator(monkeypatch):
    from unittest.mock import MagicMock

    import usb_fixture

    monkeypatch.setattr("sys.argv", ["usb_fixture.py", "phone", "--launch", "--alice"])
    monkeypatch.setattr(usb_fixture, "discover", lambda _: ("fdab:1:2::1", "fdab:1:2::2"))
    monkeypatch.setattr(usb_fixture.socket, "create_connection", MagicMock())
    monkeypatch.setattr(usb_fixture, "Relay", MagicMock())
    run = MagicMock()
    run.return_value.returncode = 1
    monkeypatch.setattr(usb_fixture.subprocess, "run", run)
    with pytest.raises(SystemExit, match="1"):
        usb_fixture.main()
    run.assert_called_once_with(
        [
            "xcrun",
            "devicectl",
            "device",
            "process",
            "launch",
            "--device",
            "phone",
            "--terminate-existing",
            "com.timebox.ios.dev",
            "--",
            "-TimeboxUSBHost",
            "fdab:1:2::2",
            "-TIMEBOX_DEV_PORT",
            "18056",
            "-TimeboxUSBStartAlice",
        ]
    )
