"""Offline and loopback-only WebSocket checks, including the actual frame bytes."""
import base64
import hashlib
import json
import struct
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from http_checks import repo, run


class Peer(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def handshake(self, protocol=None):
        self.connection.settimeout(6)
        self.close_connection = True
        key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(key.encode()).digest()).decode())
        if protocol:
            self.send_header("Sec-WebSocket-Protocol", protocol)
        self.end_headers()

    def send(self, opcode, body):
        size = len(body)
        prefix = bytes([size]) if size < 126 else struct.pack("!BH", 126, size)
        self.wfile.write(bytes([128 + opcode]) + prefix + body)

    def receive(self):
        header = self.rfile.read(2)
        if not header:
            return None, b""
        kind, length = header
        assert kind & 128 and length & 128
        length &= 127
        if length == 126:
            length, = struct.unpack("!H", self.rfile.read(2))
        elif length == 127:
            length, = struct.unpack("!Q", self.rfile.read(8))
        assert length <= 8 * 1024 * 1024
        mask = self.rfile.read(4)
        body = self.rfile.read(length)
        return kind & 15, bytes(b ^ mask[i % 4] for i, b in enumerate(body))

    def do_GET(self):
        if self.path == "/api/hold":
            try:
                self.handshake()
                kind, data = self.receive()
                if kind == 8:
                    self.send(kind, data)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        self.server.requests.append(self.path)
        if self.path == "/api/redirect":
            self.send_response(302)
            self.send_header("Location", "/api/must-not-follow")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/api/echo":
            assert "beta" in self.headers["Sec-WebSocket-Protocol"]
            self.handshake("beta")
            for expected in [(1,"花".encode()), (2,b"ok"), (2,b"\2\3"), (1,b""), (2,b""), (8,b"\x0b\xb9done")]:
                frame = self.receive()
                assert frame == expected, (frame, expected)
                self.send(*frame)
        elif self.path == "/api/pull":
            assert self.headers.get("Authorization") == "Bearer fixture"
            assert self.headers.get("Cookie") == "sid=demo"
            self.handshake()
            assert self.receive() == (1,b"start")
            assert self.receive() == (2,b"\0\1\xff")
            self.send(1, b"start")
            for n in range(24):
                self.send(1, str(n).encode())
            self.send(2, b"\0\1\xff")
            self.send(8, struct.pack("!H",3002) + b"bye")
            self.receive()
        elif self.path == "/api/drop":
            self.handshake()
            assert self.receive() == (1,b"drop")
        elif self.path == "/api/recover":
            self.handshake()
            code, data = self.receive()
            assert code == 8
            self.send(code, data)
        else:
            self.send_error(404)


def exercise(server, root):
    port = str(server.server_port)
    entry = repo / "tests/compat/WebSocket/App.tsx"
    packed = root / "socket.nshbc"
    run("--compile", entry, "-o", packed)
    for mode, source in [("--tsx", entry), ("--bytecode", packed)]:
        server.requests = []
        flags = ["--headless", mode, source]
        params = {"base": "ws://127.0.0.1:" + port}
        run(*flags, "--host-params", json.dumps(params), "--expect-text", "offline")
        assert not server.requests
        params["online"] = True
        run(*flags, "--test-http-port", port, "--host-params", json.dumps(params),
            "--await-text", "6500 socket passed", "--await-native", "1000", "--expect-text", "socket passed")
        assert server.requests == ["/api/redirect","/api/echo","/api/pull","/api/drop","/api/recover"], server.requests


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as folder, ThreadingHTTPServer(("127.0.0.1", 0), Peer) as gateway:
        threading.Thread(target=gateway.serve_forever, daemon=True).start()
        try:
            exercise(gateway, Path(folder))
        finally:
            gateway.shutdown()
