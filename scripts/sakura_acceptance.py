"""Drive the original Sakura workspace with private storage and loopback-only HTTP."""
import argparse
from contextlib import closing, contextmanager
from dataclasses import dataclass
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import traceback

from sakura_http import Kikyo, local_gateway
from upstream_cases import revision, sha256

REPO = Path(__file__).resolve().parents[1]
PATCH = REPO / "docs/patches/sakura-stream-checkpoint.patch"
READY = ("--await-native", "10000", "--expect-window-title", "Sakura", "--expect-text", "local-test")
SETTLE = ("--await-native", "10000", "--advance-ms", "150", "--await-native", "10000")


@dataclass(frozen=True)
class Target:
    name: str
    command: tuple
    library: Path | None

    def launch(self, home, server):
        args = [*self.command, "--headless", "--smoke-test", "--home-dir", home, "--data-dir", home / "data",
                "--plugin-dir", home, "--viewport", "1180x780", "--test-http-port", str(server.server_port)]
        env = dict(os.environ, HOME=str(home))
        env.pop("NSH_ZIG_LIB", None)
        if self.library:
            env["NSH_ZIG_LIB"] = str(self.library)
        return args, dict(cwd=home, env=env)

    def run(self, home, server, *steps, trace=False):
        args, opts = self.launch(home, server)
        if not trace:
            subprocess.run([*args, *READY, *steps], **opts, check=True, timeout=60)
            return
        result = subprocess.run([*args, "--trace", *READY, *steps], **opts, text=True, timeout=60,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        for line in result.stdout.splitlines():
            if not line.startswith("[trace]") or "fetch_started=" in line:
                print(line)
        result.check_returncode()
        return result.stdout


def targets(root, args):
    project = root / "sakura"
    project.mkdir()
    for name in ("App.tsx", "nsh.json", "theme.json"):
        shutil.copyfile(args.sakura / name, project / name)
    shutil.copytree(args.sakura / "src", project / "src")
    if args.with_fix:
        subprocess.run(["git", "apply", "--no-index", PATCH], cwd=project, check=True)
    # Keep all original manifest paths, including the sibling TSX package.
    (project / "ext").symlink_to((args.sakura / "ext").resolve(), target_is_directory=True)
    dependency = (args.livliv / "ext/livliv-nsh-native").resolve(strict=True)
    (root / "livliv-nsh").symlink_to(args.livliv.resolve(), target_is_directory=True)
    entry = project / "App.tsx"
    native = [opt for lib in args.plugins for opt in ("--native", lib)]
    yield Target("tsx", (args.bin, *native, "--dependency-root", dependency, "--tsx", entry), args.library)
    original = root / "build/Sakura.app"
    subprocess.run([sys.executable, REPO / "scripts/package_macos.py", entry, "--bin", args.bin, *native,
                    "--zig-lib", args.library, "--dependency-root", dependency, "-o", original],
                   check=True, timeout=90)
    moved = root / "移動 先/Sakura.app"
    moved.parent.mkdir()
    original.rename(moved)
    archive = root / "detached.nshbc"
    shutil.copyfile(moved / "Contents/Resources/App.nshbc", archive)
    shutil.rmtree(project)
    (root / "livliv-nsh").unlink()
    yield Target("bytecode", (args.bin, *native, "--bytecode", archive), args.library)
    archive.unlink()
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", moved], check=True)
    yield Target("bundle", (moved / "Contents/MacOS/mini-nsh-app",), None)


def configure(home, server):
    data = home / "data"
    data.mkdir(parents=True)
    settings = dict(baseUrl=f"http://127.0.0.1:{server.server_port}", runtimeMode="direct",
                    voiceAutoRead=False, avatarEnabled=False, trayEnabled=False)
    (data / "storage.json").write_text(json.dumps({"sakura.settings.v1": json.dumps(settings)}))


def open_db(home, readonly=True):
    path = home / "data/sakura.sqlite"
    return closing(sqlite3.connect(path.as_uri() + ("?mode=ro" if readonly else "?mode=rw"), uri=True))


def snapshot(home):
    """Take a consistent read-only snapshot independently of Sakura's Zig bridge."""
    with open_db(home) as db:
        db.execute("BEGIN")
        assert db.execute("PRAGMA integrity_check").fetchall() == [("ok",)]
        assert not db.execute("PRAGMA foreign_key_check").fetchall()
        active, = db.execute("SELECT value FROM app_kv WHERE key='active_conversation_id'").fetchone()
        rows = db.execute("SELECT conversation_id,sort_order,payload_json FROM conversation_payloads ORDER BY sort_order").fetchall()
        ids = [row[0] for row in rows]
        assert active in ids and [r[1] for r in rows] == list(range(len(rows))), (active, ids)
        chats = {cid: json.loads(payload) for cid, _, payload in rows}
        assert all(cid == c["id"] for cid, c in chats.items())
        assert sorted((cid, c["title"]) for cid, c in chats.items()) == db.execute(
            "SELECT id,title FROM conversations ORDER BY id").fetchall()
        messages = sorted((m["id"], cid, m["role"], m["content"], m["status"])
                          for cid, c in chats.items() for m in c["messages"])
        assert db.execute("SELECT id,conversation_id,role,content,status FROM messages ORDER BY id").fetchall() == messages
        assert db.execute("SELECT message_id,conversation_id,role,content FROM messages_fts ORDER BY message_id").fetchall() == [
            m[:4] for m in messages]
        return active, chats


def send(prompt):
    return ["--fill-id", "chat-input " + prompt, "--press-id", "send-button"]


class ArchiveGateway(Kikyo):
    def reply(self, payload):
        text = {"Trip 京都": "Maple 紅葉 京都", "Lunch 上海": "Dumplings 上海"}[payload["messages"][-1]["content"]]
        self.event(text, done=True)
        self.wfile.write(b"data: [DONE]\n\n")


def history(home, target, project):
    with local_gateway(ArchiveGateway) as server:
        configure(home, server)
        target.run(home, server, *send("Trip 京都"), *SETTLE, "--expect-text", "Maple 紅葉 京都",
                   "--press-id", "sidebar-new-chat", *SETTLE, *send("Lunch 上海"), *SETTLE,
                   "--expect-text", "Dumplings 上海", "--expect-absent", "Maple 紅葉 京都")
        active, chats = snapshot(home)
        second, first = chats
        assert active == second
        assert [[(m["content"], m["status"]) for m in chats[key]["messages"]] for key in (first, second)] == [
            [("Trip 京都", "done"), ("Maple 紅葉 京都", "done")],
            [("Lunch 上海", "done"), ("Dumplings 上海", "done")]]
        first_hit = chats[first]["messages"][1]["id"]
        second_hit = chats[second]["messages"][1]["id"]
        with open_db(home) as db:
            assert db.execute("SELECT message_id FROM messages_fts WHERE messages_fts MATCH ?", ("maple",)).fetchall() == [(first_hit,)]
        # Submit competing searches before pumping native replies. Only the
        # latest matches may be actionable, and the choice must survive restart.
        target.run(home, server, "--expect-text", "Dumplings 上海", "--expect-absent", "Maple 紅葉 京都",
                   "--fill-id", "sidebar-search Dumplings", "--fill-id", "sidebar-search maple", *SETTLE,
                   "--expect-text", "Message matches (FTS5)", "--expect-no-id", "fts-hit-" + second_hit,
                   "--press-id", "fts-hit-" + first_hit, *SETTLE, "--fill-id", "sidebar-search", *SETTLE,
                   "--expect-absent", "Message matches (FTS5)", "--expect-text", "Maple 紅葉 京都",
                   "--press-id", "header-chat-search", "--fill-id", "chat-search-input 京都",
                   "--expect-text", "1 / 2", "--press-id", "chat-search-next", "--expect-text", "2 / 2",
                   "--press-id", "chat-search-next", "--expect-text", "1 / 2",
                   "--fill-id", "chat-search-input missing", "--expect-text", "0 matches", "--press-id", "chat-search-close")
        assert snapshot(home) == (first, chats)
        target.run(home, server, "--expect-text", "Maple 紅葉 京都", "--expect-absent", "Dumplings 上海")
        assert snapshot(home) == (first, chats) and len(server.chats) == 2
        # Simulate one damaged payload. The remaining chat must open without
        # silently overwriting the corrupt row or the saved active preference.
        with open_db(home, False) as db:
            original, = db.execute("SELECT payload_json FROM conversation_payloads WHERE conversation_id=?", (first,)).fetchone()
            db.execute("UPDATE conversation_payloads SET payload_json='{' WHERE conversation_id=?", (first,))
            db.commit()
        target.run(home, server, "--expect-text", "Dumplings 上海", "--expect-no-id", "conv-item-" + first)
        with open_db(home) as db:
            assert db.execute("SELECT payload_json FROM conversation_payloads WHERE conversation_id=?", (first,)).fetchone() == ("{",)
            assert db.execute("SELECT value FROM app_kv WHERE key='active_conversation_id'").fetchone() == (first,)
        with open_db(home, False) as db:
            db.execute("UPDATE conversation_payloads SET payload_json=? WHERE conversation_id=?", (original, first))
            db.commit()
        target.run(home, server, "--expect-text", "Maple 紅葉 京都", "--expect-absent", "Dumplings 上海")
        assert snapshot(home) == (first, chats) and len(server.chats) == 2
        return dict(conversations=2, messages=4, restarts=4, malformed_row_preserved=True)


def wait_for_disconnect(handler):
    handler.connection.settimeout(15)
    try:
        closed = handler.connection.recv(1) == b""
    except ConnectionResetError:
        closed = True
    if closed:
        handler.server.stopped.set()


class StreamGateway(Kikyo):
    def chat_response(self, payload):
        prompt = payload["messages"][-1]["content"]
        if prompt == "Break":
            self.send_response(503)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"error":{"message":"Temporary gateway failure"}}')
            return
        super().chat_response(payload)

    def reply(self, payload):
        prompt = payload["messages"][-1]["content"]
        if prompt in ("Pause", "Await"):
            if prompt == "Pause":
                self.event("Partial 桜")
            else:
                self.server.awaiting.set()
            # Do not finish this response. Require cancellation on the wire,
            # before the *same* process can receive the next completed reply.
            wait_for_disconnect(self)
            return
        if prompt == "Continue" and not self.server.stopped.wait(8):
            self.event("Old stream is still connected", done=True)
            return
        self.event({"Start": "Hello ", "Continue": "Resumed ", "Retry": "Recovered "}[prompt])
        self.event("🌸", done=True)
        self.wfile.write(b"data: [DONE]\n\n")


def stream(home, target, project):
    with local_gateway(StreamGateway) as server:
        configure(home, server)
        output = target.run(home, server, *send("Start"), *SETTLE, "--expect-text", "Hello 🌸",
                   *send("Pause"), "--await-text", "10000 Partial 桜",
                   "--press-id", "stop-button", "--expect-text", "Stopped", "--expect-no-id", "stop-button",
                   *send("Continue"), *SETTLE, "--expect-text", "Resumed 🌸",
                   *send("Break"), *SETTLE, "--expect-text-contains", "Temporary gateway failure",
                   *send("Retry"), *SETTLE, "--expect-text", "Recovered 🌸",
                   "--expect-text", "Partial 桜", "--expect-text", "Stopped", "--expect-no-id", "stop-button", trace=True)
        assert server.stopped.is_set()
        assert "[trace] fetch_started=7 finished=7 aborted=1 listeners=0 transport_pending=0" in output
        assert [p["messages"][-1]["content"] for p in server.chats] == ["Start", "Pause", "Continue", "Break", "Retry"]
        assert all(p["stream"] and p["model"] == "local-test" for p in server.chats)
        assert [m["content"] for m in server.chats[2]["messages"] if m["role"] != "system"] == [
            "Start", "Hello 🌸", "Pause", "Partial 桜", "Continue"]
        assert not any("Temporary gateway failure" in str(m) for m in server.chats[4]["messages"])
        active, chats = snapshot(home)
        assert list(chats) == [active]
        messages = chats[active]["messages"]
        assert [m["content"] for m in messages[::2]] == ["Start", "Pause", "Continue", "Break", "Retry"]
        assert [(m["content"], m["status"]) for m in messages[1::2]] == [
            ("Hello 🌸", "done"), ("Partial 桜", "stopped"), ("Resumed 🌸", "done"),
            ("", "error"), ("Recovered 🌸", "done")]
        assert messages[7]["errorMessage"] == "Temporary gateway failure"
        for i in (1, 5, 9):
            metrics = messages[i]["metrics"]
            assert metrics["completionTokens"] == 5 and metrics["route"] == "local-gateway"
        target.run(home, server, "--expect-text", "Partial 桜", "--expect-text", "Stopped",
                   "--expect-text", "Resumed 🌸", "--expect-text-contains", "Temporary gateway failure",
                   "--expect-text", "Recovered 🌸", "--expect-no-id", "stop-button")
        assert len(server.chats) == 5 and snapshot(home) == (active, chats)
        return dict(requests=5, messages=10, stopped_before_next_reply=True, restarts=1)


class ReloadGateway(Kikyo):
    def do_GET(self):
        # Hold discovery in the first successful replacement. The following
        # replacement must release this connection while the app is still live.
        if self.path == "/v1/models/capabilities" and self.server.hold.is_set():
            self.server.hold.clear()
            self.server.paths.append(self.path)
            self.server.pending.set()
            wait_for_disconnect(self)
            return
        super().do_GET()

    def reply(self, payload):
        if payload["messages"][-1]["content"] == "Survive":
            self.event("Before")
            if not self.server.resume.wait(18):
                return
            self.event(" rejection")
            if not self.server.finish.wait(12):
                return
            self.event(" recovered", done=True)
        else:
            if not self.server.stopped.wait(5):
                return
            self.event("New answer", done=True)
        self.wfile.write(b"data: [DONE]\n\n")


# A restored message can name its old model before this VM has finished
# discovery. Synchronize first input with the new connection status.
ONLINE = "kikyo · Online"


def composer(text="", **kwargs):
    return dict(inputLabel="Message input", text=text, **kwargs)


@contextmanager
def watch_dependency(home, target, project, server, steps):
    # Only the staged dependency changes. Synchronize on mounted AppKit content
    # and real HTTP events so a fast reload cannot skip a pending operation.
    dependency = project / "src/services/kikyo.ts"
    source = dependency.read_bytes()
    log = home / "reload.log"

    def replace(value):
        staged = dependency.with_suffix(".new")
        staged.write_bytes(source + b"\n" + value.encode() + b"\n")
        staged.replace(dependency)

    args, opts = target.launch(home, server)
    flags = [*args, "--trace", "--watch", "--watch-editor", json.dumps(steps)]
    with log.open("w") as out, subprocess.Popen(flags, stdout=out, stderr=out, **opts) as proc:
        def wait(marker):
            deadline = time.monotonic() + 15
            while marker not in log.read_text():
                if proc.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError(f"reload did not reach {marker}")
                time.sleep(0.01)

        try:
            yield wait, replace, log
            status = proc.wait(timeout=30)
            if status:
                raise RuntimeError(f"watch process exited {status}, paths={server.paths}, disconnected={server.stopped.is_set()}")
        finally:
            if proc.poll() is None:
                proc.kill()
            proc.wait(timeout=5)
            dependency.write_bytes(source)
            for line in log.read_text().splitlines():
                if not line.startswith("[trace]") or "fetch_started=" in line:
                    print(line[:240])


def reload_stream(home, target, project):
    submit = {"return": True}
    answer = "Before rejection recovered"
    steps = [
        composer(showing=ONLINE, edit={"insert": "Survive"}),
        composer("Survive", edit=submit),
        composer(showing="Before"),
        composer(showing="Before", overlay=True),
        composer(showing="Before rejection", overlay=True),
        composer(showing=answer, overlay=True),
        composer(showing=answer, replaced=True),
        composer(showing=answer, replaced=True),
        composer(showing=ONLINE, edit={"insert": "Fresh"}),
        composer("Fresh", edit=submit),
        composer(showing="New answer"),
    ]
    with local_gateway(ReloadGateway) as server:
        configure(home, server)
        server.resume, server.finish = threading.Event(), threading.Event()
        server.hold, server.pending = threading.Event(), threading.Event()
        with watch_dependency(home, target, project, server, steps) as (wait, replace, log):
            wait("watch_editor=3 ")
            replace("export const broken = ;")
            wait("Keeping the current UI.")
            wait("watch_editor=4 ")
            replace('throw new Error("rejected stream dependency");')
            wait("[Engine] reload error: JsEvalFailed")
            server.resume.set()
            wait("watch_editor=5 ")
            server.finish.set()
            wait("watch_editor=6 ")
            deadline = time.monotonic() + 5
            while True:
                with open_db(home) as db:
                    if db.execute("SELECT count(*) FROM messages WHERE content=? AND status='done'", (answer,)).fetchone() == (1,):
                        break
                if time.monotonic() >= deadline:
                    raise RuntimeError("completed response never reached SQLite")
                time.sleep(0.01)
            active, chats = snapshot(home)
            server.hold.set()
            replace("export const revision = 2;")
            wait("watch_editor=7 ")
            assert server.pending.wait(5), server.paths
            assert not server.stopped.is_set()
            replace("export const revision = 3;")
            wait("watch_editor=8 ")
            assert server.stopped.wait(5), "previous model discovery still connected after replacement"
        output = log.read_text()
        # These are pre-destruction counts. In the middle VM a pending
        # listener is expected. Peer EOF is the independent teardown check.
        clean = "[trace] fetch_started=3 finished=3 aborted=0 listeners=0 transport_pending=0"
        held = "[trace] fetch_started=2 finished=1 aborted=0 listeners=1 transport_pending=1"
        assert [line for line in output.splitlines() if line.startswith("[trace] fetch_started=")] == [clean, held, clean]
        assert server.paths.count("/health") == server.paths.count("/v1/models/capabilities") == 3
        assert "rejected stream dependency" in output and "kikyo.ts:" in output
        assert "watch_editor=5 generation=0 overlay=true" in output
        assert "watch_editor=7 generation=2 overlay=false" in output
        assert "watch_editor=11 generation=3 overlay=false" in output
        assert server.stopped.is_set() and len(server.chats) == 2
        assert [m["content"] for m in server.chats[-1]["messages"] if m["role"] != "system"] == ["Survive", answer, "Fresh"]
        current, saved = snapshot(home)
        assert current == active and list(saved) == [active]
        assert saved[active]["messages"][:2] == chats[active]["messages"]
        assert all(m["status"] == "done" for m in saved[active]["messages"])
        assert [m["content"] for m in saved[active]["messages"]] == ["Survive", answer, "Fresh", "New answer"]
        target.run(home, server, "--expect-text", answer, "--expect-text", "New answer")
        assert snapshot(home) == (current, saved) and len(server.chats) == 2
        return dict(rejected=2, replaced=2, messages=4, pending_cancelled=True, restarts=1)


def interrupted(home, target, project):
    return replace_during_chat(home, target, project, "Pause", "Partial 桜")


def pending_prompt(home, target, project):
    return replace_during_chat(home, target, project, "Await", "")


def replace_during_chat(home, target, project, prompt, partial):
    """A successful replacement must not discard the submitted user turn."""
    steps = [
        composer(showing=ONLINE, edit={"insert": prompt}),
        composer(prompt, edit={"return": True}),
        composer(showing=partial or prompt),
        composer(showing="Hello 🌸", replaced=True),
        composer(showing=ONLINE),
    ]
    with local_gateway(StreamGateway) as server:
        configure(home, server)
        target.run(home, server, *send("Start"), *SETTLE, "--expect-text", "Hello 🌸")
        original, seed = snapshot(home)
        server.awaiting = threading.Event()
        with watch_dependency(home, target, project, server, steps) as (wait, replace, log):
            wait("watch_editor=3 ")
            if not partial:
                assert server.awaiting.wait(5), "prompt never reached the gateway"
            assert len(server.chats) == 2 and not server.stopped.is_set()
            # Give a checkpoint time to reach the independent connection.
            # Always replace the VM, even when no checkpoint was written.
            deadline = time.monotonic() + 2
            while time.monotonic() < deadline:
                with open_db(home) as db:
                    if db.execute("SELECT 1 FROM conversation_payloads WHERE instr(payload_json,?)",
                                  (partial or prompt,)).fetchone():
                        break
                time.sleep(0.025)
            replace("export const revision = 2;")
        output = log.read_text()
        assert "watch_editor=5 generation=1 overlay=false" in output
        assert "fetch_started=3 finished=2 aborted=0 listeners=1 transport_pending=1" in output
        assert server.stopped.wait(3)
        current, saved = snapshot(home)
        assert current == original and saved[current]["messages"][:2] == seed[original]["messages"]
        tail = [(m["content"], m["status"]) for m in saved[current]["messages"][2:]]
        checks = ["--expect-text", "Hello 🌸", "--expect-no-id", "stop-button"]
        expected = [(prompt, "done"), (partial, "stopped")]
        if tail == expected:
            checks.extend(["--expect-text", prompt, "--expect-text", "Stopped",
                           "--expect-id", "regen-" + saved[current]["messages"][-1]["id"]])
            if partial:
                checks.extend(["--expect-text", partial])
        target.run(home, server, *checks)
        assert snapshot(home) == (current, saved) and len(server.chats) == 2
        assert tail == expected, f"interrupted turn after restart: {tail!r}, expected {expected!r}"
        return dict(replaced=1, messages=4, partial_recovered=bool(partial), restarts=1)


PRODUCT = (pending_prompt, interrupted)
CHECKS = (history, stream, reload_stream, *PRODUCT)
SOURCE_ONLY = (reload_stream, *PRODUCT)


def main():
    if not __debug__:
        raise RuntimeError("run acceptance checks with Python assertions enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("plugins", type=Path, nargs=3)
    parser.add_argument("library", type=Path)
    parser.add_argument("--sakura", type=Path, default=REPO.parent / "sakura")
    parser.add_argument("--livliv", type=Path, default=REPO.parent / "livliv-nsh")
    parser.add_argument("--bin", type=Path, default=REPO / "zig-out/bin/mini-nsh-zig")
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--case", choices=[f.__name__ for f in CHECKS])
    selection.add_argument("--framework", action="store_true", help="omit the interrupted-turn product gate")
    parser.add_argument("--with-fix", action="store_true", help="apply the draft checkpoint patch to the temporary copy only")
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    args.bin, args.library = args.bin.resolve(strict=True), args.library.resolve(strict=True)
    args.plugins = [lib.resolve(strict=True) for lib in args.plugins]
    rows = []
    report = dict(version=1, revision=revision(REPO), sakura=revision(args.sakura), dependency=revision(args.livliv),
                  binary_sha256=sha256(args.bin), entry_sha256=sha256(args.sakura / "App.tsx"),
                  adapters=[sha256(path) for path in [*args.plugins, args.library]], results=rows)
    report["checkpoint_patch_sha256"] = sha256(PATCH) if args.with_fix else None
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder).resolve()
        for target in targets(root, args):
            for check in CHECKS:
                if args.framework and check in PRODUCT:
                    continue
                if check in SOURCE_ONLY and target.name != "tsx":
                    continue
                if args.case and check.__name__ != args.case:
                    continue
                print(f"== {target.name} / {check.__name__} ==", flush=True)
                row = dict(case=check.__name__, mode=target.name)
                try:
                    details = check(root / target.name / check.__name__, target, root / "sakura")
                    row.update(status="pass", details=details)
                except (AssertionError, OSError, RuntimeError, ValueError, sqlite3.Error, subprocess.SubprocessError) as err:
                    traceback.print_exc()
                    row.update(status="fail", reason=str(err) or type(err).__name__)
                rows.append(row)
            if args.case in (check.__name__ for check in SOURCE_ONLY):
                break
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    passed = sum(r["status"] == "pass" for r in rows)
    print(f"Sakura {passed}/{len(rows)} passed")
    return int(not rows or passed != len(rows))


if __name__ == "__main__":
    raise SystemExit(main())
