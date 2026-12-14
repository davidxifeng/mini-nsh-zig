"""Exercise real URLSession requests against a private, ephemeral loopback server."""
import base64
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time

repo = Path(__file__).resolve().parents[1]
binary = Path(os.environ.get("MINI_NSH_BIN", repo / "zig-out/bin/mini-nsh-zig")).resolve()


class Gateway(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, body, status=200, **headers):
        self.send_response(status)
        for name, value in headers.items():
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        self.server.requests.append(self.path)
        if self.path in ("/upload", "/stop"):
            assert self.headers.get("Transfer-Encoding", "").lower() == "chunked"
            data = bytearray()
            while True:
                line = self.rfile.readline()
                if not line:
                    assert self.path == "/stop"
                    self.server.upload_stopped.set()
                    return
                count = int(line.split(b";", 1)[0], 16)
                data.extend(self.rfile.read(count))
                assert self.rfile.read(2) == b"\r\n"
                if not count:
                    break
                # Signal only the first chunk. A later chunk from /upload
                # must never release the following /stop probe.
                if len(data) == count:
                    self.server.seen.set()
            if self.path == "/stop":
                # URLSession can flush the final zero chunk while cancelling.
                # Either way the peer must disconnect without a response.
                self.connection.settimeout(3)
                assert self.rfile.read(1) == b""
                self.server.upload_stopped.set()
                return
            assert data == b"A"*(192*1024+3)+bytes([0,1,255])
            self.reply(b"uploaded")
            return
        raw = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/echo":
            value = {"value": raw.decode(), "header": self.headers.get("X-Test")}
            self.reply(json.dumps(value).encode(), 201, **{"X-Reply": "ok"})
        else:
            self.reply(b"unexpected request", 400)

    def do_GET(self):
        self.server.requests.append(self.path)
        if self.path == "/api/deny":
            self.reply(b"", 302, Location="/secret")
        elif self.path == "/api/redirect":
            self.reply(b"", 302, Location="/api/ok")
        elif self.path == "/api/ok":
            self.reply(b"yes")
        elif self.path == "/api/seen":
            ok = self.server.seen.wait(3)
            self.server.seen.clear()
            self.reply(b"seen" if ok else b"not yet")
        elif self.path == "/api/release":
            self.server.release.set()
            self.reply(b"yes")
        elif self.path == "/api/watch/first":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            self.wfile.write(b"A")
            if self.server.release.wait(12):
                self.wfile.write(b"B")
                self.connection.settimeout(12)
                try:
                    if self.connection.recv(1) == b"":
                        self.server.retired.set()
                except ConnectionResetError:
                    self.server.retired.set()
        elif self.path == "/api/watch/next":
            self.reply(b"C" if self.server.retired.wait(5) else b"old transport still live")
        elif self.path == "/api/started":
            self.reply(b"both reading" if all(e.wait(3) for e in self.server.reading.values()) else b"not yet")
        elif self.path in ("/api/stalled", "/api/superseded"):
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.end_headers()
            self.wfile.write(b"partial")
            self.server.reading[self.path].set()
            self.connection.settimeout(5)
            if self.connection.recv(1) == b"":
                self.server.aborted[self.path].set()
        elif self.path == "/api/image":
            self.reply(base64.b64decode(
                "iVBORw0KGgoAAAANSUhEUgAAADAAAAAYCAIAAAAzn+mLAAAAQ0lEQVR4nM3OQQEAIBCAMKSFxY1oDv9X"
                "QJZga59LicRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjL8D0wPSowHF7OGUJQAAAABJRU5ErkJggg=="))
        elif self.path == "/api/big":
            self.reply(b"Q" * (3 << 20))
        elif self.path in ("/api/stream", "/api/abort", "/api/resource"):
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            self.wfile.write(b"start\xe8")
            if self.path != "/api/stream":
                self.connection.settimeout(5)
                if self.connection.recv(1) == b"":
                    self.server.aborted[self.path].set()
            elif self.server.release.wait(5):
                self.wfile.write(b"\x8a\xb1end")
        else:
            self.reply(b"missing", 404)


def run(*args):
    subprocess.run([binary, *args], timeout=20, check=True)


def exercise(server, root):
    port = str(server.server_port)
    entry = repo / "tests/compat/Http/App.tsx"
    packed = root / "http.nshbc"
    run("--compile", entry, "-o", packed)
    for mode, source in [("--tsx", entry), ("--bytecode", packed)]:
        server.requests = []
        server.release = threading.Event()
        server.aborted = {path: threading.Event() for path in ("/api/abort", "/api/resource")}
        server.seen = threading.Event()
        server.upload_stopped = threading.Event()
        flags = ["--headless", "--smoke-test", mode, source]
        params = {"base": "http://127.0.0.1:" + port}
        run(*flags, "--host-params", json.dumps(params), "--expect-text", "offline")
        assert not server.requests
        params["online"] = True
        result = subprocess.run([binary, *flags, "--trace", "--test-http-port", port, "--host-params", json.dumps(params),
                                 "--await-text", "11000 image 48x24", "--await-native", "1000", "--expect-text", "image 48x24"],
                                capture_output=True, text=True, timeout=20)
        assert result.returncode == 0, result.stderr
        # Redirects are part of the original fetch. Refused grants and an
        # already-aborted signal never install an in-flight listener.
        assert "[trace] fetch_started=15 finished=15 aborted=3 listeners=0 transport_pending=0" in result.stderr, result.stderr
        assert all(event.wait(2) for event in server.aborted.values()) and server.upload_stopped.wait(2)
        prefix = ["/echo", "/api/deny", "/api/deny", "/api/redirect", "/api/ok",
                  "/api/error", "/api/stream", "/api/release", "/api/big", "/api/abort", "/api/resource"]
        assert server.requests[:len(prefix)] == prefix, server.requests
        # The second pull starts a GET while URLSession sends the first
        # chunk. The two server threads may accept that pair in either order.
        uploads = server.requests[len(prefix):]
        for path in ("/upload", "/stop"):
            assert sorted(uploads[:2]) == sorted([path, "/api/seen"]), server.requests
            uploads = uploads[2:]
        assert uploads == ["/api/image"], server.requests


def reload_stream(server, root):
    """The live pipe survives a failed staging VM and stops on replacement."""
    server.release = threading.Event()
    server.retired = threading.Event()
    server.requests = []
    fixture = repo / "tests/compat/Http"
    shutil.copyfile(fixture / "nsh.json", root / "nsh.json")
    entry = root / "App.tsx"
    source = (fixture / "Reload.tsx").read_text()
    entry.write_text(source)
    port = str(server.server_port)
    steps = [dict(showing="first 1"), dict(showing="first 1", overlay=True),
             dict(showing="first 2", overlay=True), dict(showing="next complete 1", replaced=True)]
    args = [binary, "--headless", "--trace", "--tsx", entry, "--watch", "--watch-editor", json.dumps(steps),
            "--test-http-port", port, "--host-params", json.dumps({"base":"http://127.0.0.1:" + port})]
    log = root / "stream.log"
    with log.open("w") as out, subprocess.Popen(args, stdout=out, stderr=out) as proc:
        try:
            for i, revision in enumerate(["broken", None, "next"], 1):
                deadline = time.monotonic() + 12
                while f"watch_editor={i} " not in log.read_text():
                    if proc.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError(log.read_text())
                    time.sleep(0.01)
                if revision:
                    tmp = entry.with_suffix(".tmp")
                    tmp.write_text(source.replace('String("first")', f'String("{revision}")'))
                    tmp.replace(entry)
                else:
                    server.release.set()
            if proc.wait(timeout=15):
                raise RuntimeError(log.read_text())
        finally:
            server.release.set()
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    output = log.read_text()
    assert "reject staged stream" in output and "watch_editor=4 " in output, output
    assert server.retired.is_set(), output
    # The rejected staging VM and the retired original each cancel once.
    # The published replacement is the only response to reach EOF.
    stats = [line for line in output.splitlines() if "fetch_started=" in line]
    assert stats == [f"[trace] fetch_started=1 finished=1 aborted={n} listeners=0 transport_pending=0"
                     for n in (1, 1, 0)], output
    print("stream reload passed, no remaining fetch listeners or pending transports")


def image_lifecycle(server, root):
    entry = repo / "tests/compat/Http/Images.tsx"
    packed = root / "images.nshbc"
    run("--compile", entry, "-o", packed)
    for mode, source in [("--tsx", entry), ("--bytecode", packed)]:
        server.requests = []
        server.reading = {path: threading.Event() for path in ("/api/stalled", "/api/superseded")}
        server.aborted = {path: threading.Event() for path in server.reading}
        port = str(server.server_port)
        run("--headless", "--smoke-test", mode, source, "--test-http-port", port, "--host-params",
            json.dumps({"base": "http://127.0.0.1:" + port}), "--await-text", "5000 both reading",
            "--press-id", "switch", "--await-text", "4000 copy 24", "--await-native", "1000",
            "--expect-text", "[[+48]", "--expect-layer", "primary imageWidth 48", "--expect-layer", "copy imageWidth 48")
        assert all(event.wait(2) for event in server.aborted.values())
        assert sorted(server.requests) == sorted([*server.reading, "/api/started", "/api/image"]), server.requests


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as folder, ThreadingHTTPServer(("127.0.0.1", 0), Gateway) as gateway:
        threading.Thread(target=gateway.serve_forever, daemon=True).start()
        try:
            exercise(gateway, Path(folder))
            image_lifecycle(gateway, Path(folder))
            reload_stream(gateway, Path(folder))
        finally:
            gateway.shutdown()
