"""Run Sakura's two original conversation stores against fresh temporary data."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("bridge", type=Path)
parser.add_argument("library", type=Path)
parser.add_argument("--sakura", type=Path, default=repo.parent / "sakura")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
library = str(args.library.resolve(strict=True))


def run(*options):
    subprocess.run([args.bin, "--native", args.bridge.resolve(strict=True), *options],
                   check=True, timeout=30)


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp).resolve()
    src = root / "src"
    src.mkdir()
    entry = src / "App.ts"
    archive = root / "chat.nshbc"
    for module in ["conversationStore.ts", "sqliteConversationStore.ts", "sqlite.ts"]:
        shutil.copy(args.sakura / "src/services" / module, src)
    shutil.copyfile(repo / "tests/native/Conversations.ts", entry)
    rules = dict(read=["${dataDir}"], write=["${dataDir}"])
    (src / "nsh.json").write_text(json.dumps(dict(capabilities=dict(fs=rules))))
    run("--check-imports", entry)
    run("--compile", entry, "-o", archive)
    assert library.encode() not in archive.read_bytes()
    for write in (True, False):
        if not write:
            shutil.rmtree(src)
        source = ["--tsx", entry] if write else ["--bytecode", archive]
        for sqlite in (False, True):
            data = root / ("sqlite" if sqlite else "json")
            data.mkdir(exist_ok=True)
            params = dict(write=write, sqlite=sqlite, library=library)
            run("--headless", *source, "--data-dir", data, "--storage-dir", data / "prefs",
                "--host-params", json.dumps(params), "--await-native", "5000",
                "--expect-text", "conversation passed")
            blob = bytes([0, 128, 255])
            path = data / "blobs" / (hashlib.sha256(blob).hexdigest() + ".png")
            assert list(path.parent.iterdir()) == [path] and path.read_bytes() == blob
            if sqlite:
                db = data / "sakura.sqlite"
                assert db.is_file()
                conn = sqlite3.connect(db.as_uri() + "?mode=ro", uri=True)
                try:
                    payload, = conn.execute("SELECT payload_json FROM conversation_payloads").fetchone()
                finally:
                    conn.close()
            else:
                payload = (data / "conversations/chat.json").read_text()
            assert json.loads(payload)["messages"][0]["attachments"][0]["blobFile"] == path.name
            assert "AID/" not in payload
