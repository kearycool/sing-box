#!/usr/bin/env python3
"""Opt-in Linux data-plane test: real socat + sing-box, loopback only, no service installation."""
import concurrent.futures
import json
import os
from pathlib import Path
import shlex
import shutil
import signal
import socket
import socketserver
import subprocess
import tempfile
import threading
import time

REPO = Path(__file__).resolve().parents[1]


class EchoTCP(socketserver.BaseRequestHandler):
    def handle(self):
        while True:
            data = self.request.recv(65535)
            if not data:
                return
            self.request.sendall(data)


class EchoUDP(socketserver.BaseRequestHandler):
    def handle(self):
        data, sock = self.request
        client = data.split(b"/", 2)[1]
        with self.server.peer_lock:
            previous = self.server.peers.setdefault(client, self.client_address)
            if previous != self.client_address:
                self.server.peer_errors.append((previous, self.client_address))
        sock.sendto(data, self.client_address)


class ThreadTCP(socketserver.ThreadingTCPServer):
    daemon_threads = True


class ThreadUDP(socketserver.ThreadingUDPServer):
    daemon_threads = True


def receive_exact(sock, size):
    result = b""
    while len(result) < size:
        data = sock.recv(size - len(result))
        if not data:
            raise AssertionError("relay closed before returning the payload")
        result += data
    return result


def run_protocol(protocol, root):
    server_type = ThreadTCP if protocol == "tcp" else ThreadUDP
    with server_type(("127.0.0.1", 0), EchoTCP if protocol == "tcp" else EchoUDP) as server:
        server.peer_lock = threading.Lock()
        server.peers = {}
        server.peer_errors = []
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        kind = socket.SOCK_STREAM if protocol == "tcp" else socket.SOCK_DGRAM
        with socket.socket(socket.AF_INET6, kind) as reserve:
            reserve.bind(("::1", 0))
            port = reserve.getsockname()[1]
        config = root / (protocol + ".json")
        unit = root / (protocol + ".service")
        config.write_text(json.dumps({"name": "traffic-test", "listen_address": "::1",
                                     "listen_port": port, "target": {"port": server.server_address[1]}}))
        script = '. ./lib/common.sh; . ./lib/forward.sh; SB_PLATFORM=systemd; forward_socat_write_unit "$1" 127.0.0.1 "$2" "$3"'
        subprocess.run(["sh", "-c", script, "test", str(config), protocol, str(unit)], cwd=REPO, check=True,
                       env={**os.environ, "SB_HOME": str(root), "SB_FORWARD_RUNTIME_DIR": str(root)})
        command = next(line.removeprefix("ExecStart=") for line in unit.read_text().splitlines()
                       if line.startswith("ExecStart="))
        with (root / (protocol + ".log")).open("w+") as log:
            relay = subprocess.Popen(shlex.split(command), start_new_session=True, stderr=log)
            try:
                time.sleep(0.3)
                if relay.poll() is not None:
                    raise AssertionError("generated relay exited: " + str(relay.returncode))

                def exchange(client):
                    with socket.socket(socket.AF_INET6, kind) as sock:
                        sock.settimeout(4)
                        sock.connect(("::1", port))
                        for sequence in range(8):
                            payload = (f"{protocol}/{client}/{sequence}/".encode() + bytes(range(256))) * 4
                            for attempt in range(4):
                                sock.sendall(payload)
                                try:
                                    echoed = receive_exact(sock, len(payload)) if protocol == "tcp" else sock.recv(65535)
                                    break
                                except socket.timeout:
                                    if protocol == "tcp" or attempt == 3:
                                        raise
                            assert echoed == payload, "response differs from request"
                    return 8

                with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
                    count = sum(pool.map(exchange, range(4)))
                assert not server.peer_errors, "UDP relay changed upstream source port within a client session"
                print(f"PASS real {protocol.upper()}: [::1]:{port} -> 127.0.0.1:{server.server_address[1]}, {count} bidirectional payloads")
                # Socket must not consume the IPv4 port too.
                with socket.socket(socket.AF_INET, kind) as other_family:
                    other_family.bind(("127.0.0.1", port))
            finally:
                if relay.poll() is None:
                    os.killpg(relay.pid, signal.SIGTERM)
                relay.wait(timeout=5)
                server.shutdown()
                log.seek(0)
                errors = log.read()
                unexpected = [line for line in errors.splitlines() if " E " in line]
                if unexpected:
                    raise AssertionError("relay errors: " + "\n".join(unexpected))


def main():
    if not shutil.which("socat") or not shutil.which("sing-box"):
        raise SystemExit("socat and sing-box are required for this opt-in test")
    with socket.socket(socket.AF_INET6, socket.SOCK_STREAM) as probe:
        probe.bind(("::1", 0))
    with tempfile.TemporaryDirectory(prefix="sb-forward-traffic-") as temporary:
        for protocol in ("tcp", "udp"):
            run_protocol(protocol, Path(temporary))


if __name__ == "__main__":
    main()
