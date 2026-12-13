"""Compare peak process RSS and wall time for an offscreen 8 MiB upload on macOS."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
from statistics import median
import subprocess
import tempfile
from threading import Thread
import time

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--baseline", required=True, type=Path)
parser.add_argument("--bin", type=Path, default=root / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--runs", type=int, default=9, help="pairs after one warmup per binary")
args = parser.parse_args()
if args.runs < 1:
    parser.error("--runs must be positive")


class Receiver(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        # The baseline sends Content-Length. The streamed request is chunked.
        total = 0
        fixed = self.headers.get("Content-Length")
        while True:
            size = int(fixed) if fixed else int(self.rfile.readline(128).split(b";", 1)[0], 16)
            if size < 0 or total + size > 8 * 1024 * 1024:
                return self.send_error(400)
            remaining = size
            while remaining:
                data = self.rfile.read(min(remaining, 65536))
                if not data:
                    return
                total += len(data)
                remaining -= len(data)
            if fixed:
                break
            if self.rfile.read(2) != b"\r\n":
                return
            if not size:
                break
        if total != 8 * 1024 * 1024:
            return self.send_error(400)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok")


def measure(binary, entry, port):
    url = f"http://127.0.0.1:{port}/upload"
    command = [binary.resolve(strict=True), "--headless", "--tsx", entry, "--test-http-port", str(port),
               "--host-params", json.dumps({"url": url}), "--await-text", "5000 ok", "--await-native", "1000"]
    start = time.monotonic()
    with subprocess.Popen(command) as child:
        _, status, usage = os.wait4(child.pid, 0)
        child.returncode = os.waitstatus_to_exitcode(status)
        if child.returncode:
            raise subprocess.CalledProcessError(child.returncode, command)
    # Darwin reports bytes. wait4 returns the usage of this child alone.
    return (time.monotonic() - start) * 1000, usage.ru_maxrss / 1048576


with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(("127.0.0.1", 0), Receiver) as server:
    entry = Path(tmp) / "Upload.tsx"
    entry.write_text('''import {mount, Text, signal, host} from "nsh";
let n = 128;
const done = signal("wait");
mount(() => <Text>{done()}</Text>);
fetch(String(host.params.url), {
  method:"POST", duplex:"half", body:new ReadableStream({pull(c) {
    if (n-- > 0) c.enqueue(new Uint8Array(65536).fill(65));
    else c.close();
  }})
}).then(r => r.text()).then(t => done.set(t));''')
    Thread(target=server.serve_forever, daemon=True).start()
    binaries = [args.baseline, args.bin]
    samples = [[], []]
    try:
        for i in range(args.runs + 1):
            for index in (i % 2, 1 - i % 2):
                result = measure(binaries[index], entry, server.server_port)
                if i:
                    samples[index].append(result)
    finally:
        server.shutdown()

for binary, runs in zip(binaries, samples):
    elapsed, rss = zip(*runs)
    print(f"{binary} median elapsed_ms={median(elapsed):.2f} peak_MiB={median(rss):.2f} runs={len(runs)}")
