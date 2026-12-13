"""Drive Sakura's actual direct-mode workspace against an isolated HTTP/SSE gateway."""
import argparse
from contextlib import contextmanager
from functools import partial
from email.parser import BytesParser
from email.policy import default
import shutil
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import threading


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
        if self.path == "/v1/files":
            mime = self.headers["Content-Type"]
            body = self.rfile.read(int(self.headers["Content-Length"]))
            envelope = BytesParser(policy=default).parsebytes(
                ("Content-Type: " + mime + "\r\n\r\n").encode() + body)
            self.server.upload = {part.get_param("name", header="content-disposition"): part
                                  for part in envelope.iter_parts()}
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"id":"asset-42"}')
            return
        if self.path != "/v1/chat/completions":
            return self.send_error(404)
        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.chats.append(payload)
        self.chat_response(payload)

    def chat_response(self, payload):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("x-kikyo-route", "local-gateway")
        self.end_headers()
        self.reply(payload)

    def reply(self, payload):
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


def upload(root, server, args, run):
    project = root / "upload"
    project.mkdir()
    for name in ("kikyo.ts", "kikyoFiles.ts"):
        shutil.copyfile(args.sakura / "src/services" / name, project / name)
    shutil.copyfile(args.sakura / "nsh.json", project / "nsh.json")
    shutil.copyfile(args.sakura / "theme.json", project / "theme.json")
    entry = project / "App.tsx"
    entry.write_text("""
import {host, mount, Text, signal} from "nsh";
import {uploadFileToKikyo} from "./kikyoFiles";
const status = signal("uploading");
mount(() => <Text>{status()}</Text>);
const base = String(host.params.base);
const file = new Uint8Array([77,0,255,10,13,128,77]).subarray(1,6);
uploadFileToKikyo(base,file,"桜.bin","application/octet-stream","audio").then(result => {
  if (result.bytes === 5 && result.url === base + "/v1/files/asset-42/content") status.set("uploaded");
});
""")
    archive = root / "upload.nshbc"
    run("--compile", entry, "-o", archive)
    port = str(server.server_port)
    server.paths = []
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        server.upload = {}
        run("--headless", mode, source, "--test-http-port", port, "--host-params",
            json.dumps({"base": "http://127.0.0.1:" + port}), "--await-native", "5000", "--expect-text", "uploaded")
        parts = server.upload
        assert parts["file"].get_filename() == "桜.bin"
        assert parts["file"].get_payload(decode=True) == bytes([0,255,10,13,128])
        assert parts["purpose"].get_content() == "audio"
        assert parts["mime_type"].get_content() == parts["file"].get_content_type() == "application/octet-stream"
        if mode == "--tsx":
            shutil.rmtree(project)


@contextmanager
def local_gateway(handler=Kikyo):
    with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        server.paths, server.chats, server.stopped = [], [], threading.Event()
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            yield server
        finally:
            server.shutdown()
            worker.join()


def exercise_chat(server, data, start, restart):
    port = str(server.server_port)
    server.paths, server.chats, server.stopped = [], [], threading.Event()
    data.mkdir()
    settings = {"baseUrl": "http://127.0.0.1:" + port, "runtimeMode": "direct",
                "voiceAutoRead": False, "avatarEnabled": False, "trayEnabled": False}
    (data / "storage.json").write_text(json.dumps({"sakura.settings.v1": json.dumps(settings)}))
    flags = ["--test-http-port", port]
    try:
        start(*flags, "--await-native", "5000", "--expect-window-title", "Sakura",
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
    restart(*flags, "--await-native", "5000",
            "--expect-text", "桜の返信", "--expect-text", "Partial reply", "--expect-text", "Stopped")
    assert len(server.chats) == 2


def main():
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

    with tempfile.TemporaryDirectory() as folder, local_gateway() as gateway:
        root = Path(folder).resolve()
        upload(root, gateway, args, run)
        entry = args.sakura / "App.tsx"
        archive = root / "workspace.nshbc"
        run("--compile", entry, "-o", archive)
        for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
            print(f"== Sakura direct chat {mode} ==", flush=True)
            data = root / mode[2:]
            launch = partial(run, "--headless", "--smoke-test", "--home-dir", root, "--data-dir", data,
                             "--plugin-dir", root, "--viewport", "1180x780")
            exercise_chat(gateway, data, partial(launch, mode, source), partial(launch, "--bytecode", archive))


if __name__ == "__main__":
    main()
