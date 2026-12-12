"""Run Sakura's two original conversation stores against fresh temporary data."""
import argparse
import base64
import hashlib
import json
import os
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
parser.add_argument("--desktop", nargs=2, type=Path, metavar=("SAKURA_NATIVE", "LIVLIV_NATIVE"),
                    help="also run Sakura App.tsx and its archived entry against the saved chat")
parser.add_argument("--livliv", type=Path, default=repo.parent / "livliv-nsh")
args = parser.parse_args()
library = str(args.library.resolve(strict=True))


def run(*options):
    subprocess.run([args.bin, "--native", args.bridge.resolve(strict=True), *options],
                   check=True, timeout=30, env={**os.environ, "NSH_ZIG_LIB": library})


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

    if args.desktop:
        # Run the real application against a fresh copy of the native store
        # each time. Headless tests keep the gateway offline by default.
        entry = args.sakura / "App.tsx"
        packed = root / "sakura.nshbc"
        flags = ["--native", args.desktop[0], "--native", args.desktop[1],
                 "--dependency-root", args.livliv / "ext/livliv-nsh-native"]
        run(*flags, "--compile", entry, "-o", packed)
        document = root / "資料.txt"
        document.write_text("private test document")
        dropped = root / "drop 桜.txt"
        dropped.write_text("dropped through the composer")
        tiff = (repo / "tests/compat/Picker/samples/image.tif").read_bytes()
        image = {"type": "public.tiff", "data": base64.b64encode(tiff).decode("ascii")}
        for mode, source in [("--tsx", entry), ("--bytecode", packed)]:
            data = root / mode[2:]
            shutil.copytree(root / "sqlite", data)
            print(f"== Sakura workspace {mode} ==", flush=True)
            run(*flags, "--headless", mode, source, "--data-dir", data, "--home-dir", root,
                "--plugin-dir", root, "--viewport", "1180x780", "--await-native", "5000",
                "--expect-window-title", "Sakura", "--expect-text", "blossom さくら",
                "--select-text", 'text:"blossom さくら" 8 さくら',
                "--fill-id", "sidebar-search blossom", "--advance-ms", "350", "--await-native", "5000",
                "--expect-text", "Message matches (FTS5)", "--press-id", "fts-hit-m1",
                "--press-id", "sidebar-new-chat", "--fill-id", "chat-input Hello ",
                "--editor", 'chat-input {"mark":"sakura"}', "--editor", 'chat-input {"return":true}',
                "--editor", 'chat-input {"marked":"sakura"}', "--editor", 'chat-input {"insert":"桜"}',
                "--expect-input", "chat-input Hello 桜",
                "--desktop-event", '{"event":"trayMenu","path":["Toggle Desktop Pet"]}',
                "--expect-desktop", '{"window":"pet","title":"Sakura Companion"}',
                "--desktop-event", '{"event":"trayClick"}', "--expect-desktop", '{"windows":2}',
                "--expect-desktop", '{"window":"quick-ask","title":"Sakura Quick Ask","width":640,"height":420}',
                "--expect-text", "Sakura Quick Ask", "--fill-id", 'label:"Quick Ask prompt" 一時メモ 桜',
                "--expect-input", 'label:"Quick Ask prompt" 一時メモ 桜',
                "--click-id", "label:Close Quick Ask", "--expect-desktop", '{"windows":1}',
                "--expect-desktop", '{"window":"pet","title":"Sakura Companion"}',
                "--desktop-event", '{"event":"trayMenu","path":["Toggle Desktop Pet"]}',
                "--expect-desktop", '{"windows":0}',
                "--expect-absent", "Sakura Quick Ask", "--expect-input", "chat-input Hello 桜",
                "--desktop-event", '{"event":"shortcut","key":"mod+shift+space"}',
                "--expect-desktop", '{"window":"quick-ask","shown":true}',
                "--expect-input", 'label:"Quick Ask prompt"',
                "--desktop-event", '{"window":"quick-ask","event":"escape"}',
                "--expect-desktop", '{"windows":0}', "--expect-input", "chat-input Hello 桜",
                "--press-id", "sidebar-collapse", "--advance-ms", "300",
                "--press-id", "header-show-sidebar", "--advance-ms", "300", "--expect-input", "chat-input Hello 桜",
                "--press-id", "header-chat-search", "--fill-id", "chat-search-input sample", "--press-id", "chat-search-close",
                "--press-id", "toggle-appearance", "--advance-ms", "350", "--pick-file", document,
                "--press-id", "pick-files", "--await-native", "5000", "--expect-text", document.name,
                "--file-drag", "chat-input " + json.dumps({"phase":"drop","items":[{"file":dropped.as_uri()}]}),
                "--await-native", "5000", "--expect-text", dropped.name, "--expect-input", "chat-input Hello 桜",
                "--editor", "chat-input " + json.dumps({"paste": {"items": [image]}}),
                "--await-native", "5000", "--expect-input", "chat-input Hello 桜",
                "--press-id", "open-settings", "--advance-ms", "350", "--expect-text", "Settings",
                "--expect-dialog", '{"role":"dialog"}', "--fill-id", "settings-temperature 3", "--press", "Save",
                "--expect-text", "Enter a number between 0 and 2.",
                "--expect-accessibility", 'settings-temperature {"invalid":true,"description":"Enter a number between 0 and 2."}',
                "--press", "Cancel",
                "--advance-ms", "350", "--expect-dialog", '{"role":"none"}', "--expect-input", "chat-input Hello 桜")
            # Sakura stages picked files, while Finder drops keep their original localPath.
            attachments = [p.read_bytes() for p in (data / "attachments").iterdir()]
            assert len(attachments) == 2 and document.read_bytes() in attachments
            assert any(b.startswith(b"\x89PNG\r\n\x1a\n") for b in attachments)
            assert dropped.read_text() == "dropped through the composer"

        # Exercise the original voice diagnostics component and store with
        # local settings changes. No voice session, microphone or model.
        project = root / "timeline"
        # Match the sibling dependency path in Sakura's original manifest.
        dependency = root / "livliv-nsh/ext/livliv-nsh-native"
        dependency.parent.mkdir(parents=True)
        dependency.symlink_to((args.livliv / "ext/livliv-nsh-native").resolve(), target_is_directory=True)
        shutil.copytree(args.sakura / "src", project / "src")
        for name in ("nsh.json", "theme.json"):
            shutil.copyfile(args.sakura / name, project / name)
        entry = project / "App.tsx"
        # Keep Sakura's lightbox, store and dialog intact. Zoom through the
        # real image's accessibility label without patching the Scroll.
        shutil.copyfile(repo / "tests/native/SakuraLightbox.tsx", entry)
        lightbox = root / "lightbox.nshbc"
        run(*flags, "--compile", entry, "-o", lightbox)
        for mode, source in [("--tsx", entry), ("--bytecode", lightbox)]:
            print(f"== Sakura image lightbox {mode} ==", flush=True)
            run(*flags, "--headless", mode, source, "--data-dir", root / ("lightbox-" + mode[2:]),
                "--home-dir", root, "--plugin-dir", root, "--viewport", "1100x780",
                "--press-id", "show", "--advance-ms", "350", "--expect-dialog", '{"role":"dialog"}',
                "--expect-text", "zoom.png", "--expect-layer", "image:label:zoom.png imageWidth 48",
                "--expect-layer", "parent:parent:image:label:zoom.png zoomScale 1",
                "--zoom-id", "ancestor:image:label:zoom.png 8 90 80", "--expect-layer", "parent:parent:image:label:zoom.png zoomScale 4",
                "--zoom-id", "ancestor:image:label:zoom.png pan 5000 5000", "--expect-offset", "ancestor:image:label:zoom.png end",
                "--zoom-id", "ancestor:image:label:zoom.png 0.1 90 80", "--expect-layer", "parent:parent:image:label:zoom.png zoomScale 1",
                "--expect-offset", "ancestor:image:label:zoom.png 0", "--key", "escape", "--advance-ms", "350",
                "--expect-dialog", '{"role":"none"}')
        shutil.copyfile(repo / "tests/native/VoiceTimeline.tsx", entry)
        packed = root / "timeline.nshbc"
        run(*flags, "--compile", entry, "-o", packed)
        for mode, source in [("--tsx", entry), ("--bytecode", packed)]:
            if mode == "--bytecode":
                shutil.rmtree(project)
            print(f"== Sakura voice timeline {mode} ==", flush=True)
            run(*flags, "--headless", mode, source, "--data-dir", root / ("voice-" + mode[2:]),
                "--home-dir", root, "--plugin-dir", root, "--viewport", "1100x780",
                "--expect-text", "Events 24", "--expect-offset", "voice-event-list end",
                "--press-id", "append-events", "--expect-text", "Events 32",
                # Measure the first rows before choosing a point inside the second one.
                "--expect-offset", "voice-event-list end", "--scroll-id", "voice-event-list 0",
                "--scroll-id", "voice-event-list 41", "--expect-offset", "voice-event-list 41",
                "--press-id", "append-events", "--expect-text", "Events 40",
                "--expect-offset", "voice-event-list 41", "--press-id", "voice-trace-freeze",
                "--press-id", "append-events", "--expect-text", "Events 48",
                "--expect-offset", "voice-event-list 41", "--press-id", "voice-trace-freeze",
                "--expect-offset", "voice-event-list 41", "--press-id", "voice-trace-asr",
                "--expect-text", "此通道尚无事件", "--press-id", "voice-trace-local",
                "--expect-offset", "voice-event-list end", "--press-id", "voice-trace-clear",
                "--expect-text", "Events 0", "--expect-text", "此通道尚无事件")
