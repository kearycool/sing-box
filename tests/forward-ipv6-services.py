#!/usr/bin/env python3
"""Opt-in root-only live service test. Uses unique temporary services and loopback ports."""
import argparse
import concurrent.futures
import json
import os
from pathlib import Path
import socket
import socketserver
import subprocess
import tempfile
import threading

REPO = Path(__file__).resolve().parents[1]


class TCP(socketserver.BaseRequestHandler):
    def handle(self):
        while True:
            data = self.request.recv(4096)
            if not data:
                return
            self.request.sendall(data)


class UDP(socketserver.BaseRequestHandler):
    def handle(self):
        data, sock = self.request
        sock.sendto(data, self.client_address)


class TCPServer(socketserver.ThreadingTCPServer):
    daemon_threads = True


class UDPServer(socketserver.ThreadingUDPServer):
    daemon_threads = True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", choices=("systemd", "alpine"), required=True)
    parser.add_argument("--run", action="store_true", help="explicitly allow temporary live service creation")
    args = parser.parse_args()
    if not args.run or os.geteuid() != 0:
        parser.error("requires root and --run; Alpine must run in an isolated chroot/VM")
    if args.platform == "alpine" and os.environ.get("SB_TEST_ISOLATED_ALPINE") != "1":
        parser.error("set SB_TEST_ISOLATED_ALPINE=1 only in an isolated Alpine environment")
    with tempfile.TemporaryDirectory(prefix="sb-relay-live-") as temporary:
        root = Path(temporary)
        bins = root / "bin"
        bins.mkdir()
        state = root / "dns"
        state.write_text("127.0.0.1")
        scripts = {
            "iptables-save": '#!/bin/sh\necho "Permission denied" >&2\nexit 1\n',
            "iptables": '#!/bin/sh\nexit 1\n',
            "iptables-restore": '#!/bin/sh\nexit 1\n',
            "getent": '#!/bin/sh\n[ -s "$FW_LIVE_DNS" ] || exit 2\nprintf "%s STREAM ddns.example\\n" "$(cat "$FW_LIVE_DNS")"\n',
        }
        if args.platform == "alpine":
            scripts["rc-service"] = '#!/bin/sh\nexec /sbin/rc-service -D "$@"\n'
        for name, content in scripts.items():
            path = bins / name
            path.write_text(content)
            path.chmod(0o755)
        prefix = root.name + "-"
        env = {**os.environ, "PATH": str(bins) + ":" + os.environ["PATH"], "FW_LIVE_DNS": str(state),
               "SB_HOME": str(root / "home"), "SB_FORWARD_SOCAT_PREFIX": prefix,
               "SB_FORWARD_SYSTEMD_DIR": "/run/systemd/system", "SB_FORWARD_SKIP_SCHEDULER": "1",
               "SB_FORWARD_SYNC_LOCK": str(root / "lock"), "SB_FORWARD_BACKEND": "auto"}
        service_dir = Path("/etc/init.d" if args.platform == "alpine" else "/run/systemd/system")

        def shell(command, check=True):
            result = subprocess.run(["sh", "-c", '. ./lib/common.sh; . ./lib/forward.sh; SB_PLATFORM=$1; ' + command,
                                     "live-test", args.platform], cwd=REPO, env=env, text=True,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=90)
            if check and result.returncode:
                raise AssertionError(command + "\n" + result.stdout)
            return result

        def roundtrip(port):
            def client(index):
                for kind in (socket.SOCK_STREAM, socket.SOCK_DGRAM):
                    with socket.socket(socket.AF_INET6, kind) as sock:
                        sock.settimeout(3)
                        sock.connect(("::1", port))
                        for sequence in range(4):
                            payload = f"{index}/{sequence}/test-data".encode()
                            sock.sendall(payload)
                            assert sock.recv(4096) == payload
                return 8
            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
                return sum(pool.map(client, range(4)))

        with TCPServer(("0.0.0.0", 0), TCP) as tcp:
            target_port = tcp.server_address[1]
            with UDPServer(("127.0.0.1", target_port), UDP) as udp, UDPServer(("127.0.0.2", target_port), UDP) as udp_new:
                # Reply from the exact DDNS destination, not wildcard-selected 127.0.0.1.
                for server in (tcp, udp, udp_new):
                    threading.Thread(target=server.serve_forever, daemon=True).start()
                with socket.socket(socket.AF_INET6, socket.SOCK_STREAM) as reserve:
                    reserve.bind(("::1", 0))
                    port = reserve.getsockname()[1]
                try:
                    shell(f'command_forward_add --name live --listen-address ::1 --listen-port {port} --target-host ddns.example --target-port {target_port} --protocol both')
                    assert roundtrip(port) == 32
                    print(f"PASS {args.platform}: live services, 32 TCP/UDP request-response payloads", flush=True)
                    state.write_text("127.0.0.2")
                    shell('command_forward_sync --quiet')
                    meta = json.loads((root / "home/forwards/live.json").read_text())
                    assert meta["resolved_ip"] == "127.0.0.2"
                    assert roundtrip(port) == 32
                    state.write_text("")
                    shell('command_forward_sync --quiet')
                    assert roundtrip(port) == 32
                    print(f"PASS {args.platform}: DDNS A changed, fresh traffic passes; DNS failure retains cache", flush=True)
                    for protocol, kind in (("tcp", socket.SOCK_STREAM), ("udp", socket.SOCK_DGRAM)):
                        name = "blocked-" + protocol
                        with socket.socket(socket.AF_INET6, kind) as occupied:
                            occupied.bind(("::1", 0))
                            if protocol == "tcp":
                                occupied.listen()
                            busy_port = occupied.getsockname()[1]
                            result = shell(f'command_forward_add --name {name} --listen-address ::1 --listen-port {busy_port} --target-host 127.0.0.1 --target-port {target_port} --protocol {protocol}', check=False)
                            assert result.returncode != 0, "accepted occupied " + protocol + " listener"
                        assert not (root / f"home/forwards/{name}.json").exists()
                        assert roundtrip(port) == 32
                    print(f"PASS {args.platform}: occupied TCP/UDP ports rejected and original relay restored", flush=True)
                finally:
                    result = shell('command_forward_delete_all --yes', check=False)
                    tcp.shutdown()
                    udp.shutdown()
                    udp_new.shutdown()
                    if result.returncode:
                        print(result.stdout, flush=True)
                        raise AssertionError("temporary service cleanup failed: " + str(root))
                    leftovers = list(service_dir.glob(prefix + "*"))
                    assert not leftovers, f"temporary services remain: {leftovers}"
                    print(f"PASS {args.platform}: temporary services removed", flush=True)


if __name__ == "__main__":
    main()
