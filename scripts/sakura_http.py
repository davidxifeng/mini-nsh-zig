"""Drive Sakura's actual direct-mode workspace against an isolated HTTP/SSE gateway."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import threading

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugins", type=Path, nargs=3)
parser.add_argument("library", type=Path)
parser.add_argument("--sakura", type=Path, default=repo.parent / "sakura")
parser.add_argument("--livliv", type=Path, default=repo.parent / "livliv-nsh")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
app = [args.bin.resolve()]
for plugin in args.plugins:
    app.extend(["--native", plugin.resolve(strict=True)])
app.extend(["--dependency-root", args.livliv / "ext/livliv-nsh-native"])


def run(*options):
    subprocess.run([*app, *options], timeout=30, check=True,
                   env={**os.environ, "NSH_ZIG_LIB": str(args.library.resolve(strict=True))})


class Kikyo(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        self.server.paths.append(self.path)
        if self.path == "/health":
            reply = {"status": "ok", "models": {"llm": "local-test"}}
        elif self.path == "/v1/models/capabilities":
            model = {"id": "local-test", "status": "loaded", "capabilities": {"chat": True}}
            reply = {"groups": {"llm": {"models": [model]}}}
        else:
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(reply).encode())

    def event(self, text, done=False):
        choice = {"delta": {"content": text}, "finish_reason": "stop" if done else None}
        event = {"choices": [choice]}
        if done:
            event["usage"] = {"prompt_tokens": 7, "completion_tokens": 5}
            event["timings"] = {"ttft_ms": 42}
        raw = json.dumps(event, ensure_ascii=False).encode()
        self.wfile.write(b"data: " + raw + b"\r\n\r\n")

    def do_POST(self):
        self.server.paths.append(self.path)
        if self.path != "/v1/chat/completions":
            return self.send_error(404)
        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.chats.append(payload)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("x-kikyo-route", "local-gateway")
        self.end_headers()
        if len(self.server.chats) == 1:
            self.event("桜の")
            self.event("返信", done=True)
            self.wfile.write(b"data: [DONE]\n\n")
        else:
            # No end marker or EOF. Only stopping generation can unblock us.
            self.event("Partial reply")
            self.connection.settimeout(10)
            if self.connection.recv(1) == b"":
                self.server.stopped.set()


def exercise(root, server):
    port = str(server.server_port)
    entry = args.sakura / "App.tsx"
    archive = root / "workspace.nshbc"
    run("--compile", entry, "-o", archive)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        server.paths, server.chats, server.stopped = [], [], threading.Event()
        data = root / mode[2:]
        data.mkdir()
        settings = {"baseUrl": "http://127.0.0.1:" + port, "runtimeMode": "direct",
                    "voiceAutoRead": False, "avatarEnabled": False, "trayEnabled": False}
        (data / "storage.json").write_text(json.dumps({"sakura.settings.v1": json.dumps(settings)}))
        flags = ["--headless", "--smoke-test", "--home-dir", root, "--data-dir", data, "--plugin-dir", root,
                 "--test-http-port", port, "--viewport", "1180x780"]
        print(f"== Sakura direct chat {mode} ==", flush=True)
        try:
            run(*flags, mode, source, "--await-native", "5000", "--expect-window-title", "Sakura",
                "--expect-text", "local-test", "--fill-id", "chat-input Hello",
                "--press-id", "send-button", "--await-native", "5000", "--advance-ms", "150",
                "--expect-text", "桜の返信", "--fill-id", "chat-input Second",
                "--press-id", "send-button", "--await-text", "5000 Partial reply",
                "--press-id", "stop-button", "--await-native", "5000", "--advance-ms", "200",
                "--expect-text", "Stopped", "--expect-text", "Partial reply")
        finally:
            print("Gateway requests", server.paths, flush=True)
        assert server.stopped.wait(2)
        first, second = server.chats
        assert first["model"] == "local-test" and first["stream"] is True
        assert first["messages"][-1]["content"] == "Hello"
        assert [m["content"] for m in second["messages"][-3:]] == ["Hello", "桜の返信", "Second"]
        db = sqlite3.connect((data / "sakura.sqlite").as_uri() + "?mode=ro", uri=True)
        try:
            chats = [json.loads(row[0]) for row in db.execute("SELECT payload_json FROM conversation_payloads")]
        finally:
            db.close()
        messages = next(chat["messages"] for chat in chats if len(chat["messages"]) == 4)
        assert messages[1]["status"] == "done" and messages[1]["content"] == "桜の返信"
        assert messages[1]["metrics"]["completionTokens"] == 5 and messages[1]["metrics"]["route"] == "local-gateway"
        assert messages[3]["status"] == "stopped" and messages[3]["content"] == "Partial reply"
        run(*flags, "--bytecode", archive, "--await-native", "5000",
            "--expect-text", "桜の返信", "--expect-text", "Partial reply", "--expect-text", "Stopped")
        assert len(server.chats) == 2


with tempfile.TemporaryDirectory() as folder, ThreadingHTTPServer(("127.0.0.1", 0), Kikyo) as gateway:
    threading.Thread(target=gateway.serve_forever, daemon=True).start()
    try:
        exercise(Path(folder).resolve(), gateway)
    finally:
        gateway.shutdown()
