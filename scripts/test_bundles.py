"""Verify trusted local .app builds in a fresh directory with isolated data."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

from sakura_http import exercise_chat, local_gateway


def relocate(source, home):
    # The process receives no source directory, native flags or library hints.
    # Running the Mach-O directly also avoids Launch Services and activation.
    bundle = home / "Moved アプリ.app"
    shutil.copytree(source, bundle)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", bundle], check=True)
    contents = bundle / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    assert info["CFBundleExecutable"] == "mini-nsh-app"
    data = home / "data"
    env = dict(os.environ, HOME=str(home))
    env.pop("NSH_ZIG_LIB", None)
    command = [contents / "MacOS/mini-nsh-app", "--headless", "--smoke-test",
               "--home-dir", home, "--data-dir", data, "--viewport", "1180x760"]
    print(f"== {info['CFBundleName']} from relocated bundle ==", flush=True)

    def run(*steps):
        data.mkdir(exist_ok=True)
        subprocess.run([*command, *steps], env=env, cwd=home, check=True, timeout=90)

    return run


def fixture():
    repo = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        source = root / "project"
        source.mkdir()
        (source / "nsh.json").write_text(json.dumps({"name": "Counter 桜", "id": "org.example.counter"}))
        entry = source / "App.tsx"
        shutil.copyfile(repo / "examples/Counter.tsx", entry)
        shutil.copytree(repo / "examples/counter", source / "counter")
        output = root / "Counter.app"
        command = [sys.executable, repo / "scripts/package_macos.py", entry, "-o", output]
        subprocess.run(command, check=True, timeout=60)
        duplicate = subprocess.run(command, capture_output=True, text=True, timeout=30)
        assert duplicate.returncode and "new .app path" in duplicate.stderr
        shutil.rmtree(source)
        run = relocate(output, root)
        run("--expect-text", "Count: 0", "--press", "Increment (+1)", "--expect-text", "Count: 1")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apps", type=Path, nargs="?", help="directory of trusted mini-nsh development builds")
    args = parser.parse_args()
    if args.apps is None:
        fixture()
        return
    with tempfile.TemporaryDirectory() as tmp:
        run = relocate(args.apps / "Sakura.app", Path(tmp).resolve())
        run("--await-native", "5000", "--expect-window-title", "Sakura", "--expect-id", "chat-input",
            "--fill-id", "chat-input Hello 桜", "--press-id", "open-settings", "--advance-ms", "350",
            "--expect-dialog", '{"role":"dialog"}', "--press", "Cancel", "--advance-ms", "350",
            "--expect-dialog", '{"role":"none"}', "--expect-input", "chat-input Hello 桜")
    with tempfile.TemporaryDirectory() as tmp, local_gateway() as gateway:
        home = Path(tmp).resolve()
        run = relocate(args.apps / "Sakura.app", home)
        exercise_chat(gateway, home / "data", run, run)
    with tempfile.TemporaryDirectory() as tmp:
        run = relocate(args.apps / "LivLiv Studio.app", Path(tmp).resolve())
        run("--await-native", "20000", "--expect-text", "Kujira · 1024×1536 · 42 layers · 2 soft parts",
            "--next-frame", "--press-id", "pet", "--expect-frame", "pet-root 0 0 340 460",
            "--next-frame", "--press-id", "pet", "--expect-desktop", '{"windows":0}',
            "--press-id", "mode-scene", "--await-native", "30000", "--next-frame", "--advance-ms", "250",
            "--expect-absent", "waiting for GPU frame…", "--expect-text", "-28°", "--expect-text", "16°",
            "--touch", "start 300 300", "--touch", "move 340 320", "--touch", "end 340 320", "--next-frame",
            "--expect-text", "-46°", "--expect-text", "22°")
    with tempfile.TemporaryDirectory() as tmp:
        home = Path(tmp).resolve()
        vault, data = home / "vault", home / "data"
        vault.mkdir()
        data.mkdir()
        note = vault / "note.md"
        note.write_text("# Local\n")
        (vault / "other.md").write_text("# Other\n")
        prefs = data / "storage.json"
        prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en", "prefs.uiFontSize": "14"}))
        ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault", "--expect-text", "note"]
        settings = ["--choose-menu", '{"path":["StoatMD","Settings…"]}', "--switch-engine", "child",
                    "--await-native", "5000", "--expect-id", "settings-window", "--press-id", "settings-tab-font"]
        run = relocate(args.apps / "StoatMD.app", home)
        run(*ready, "--press-id", "sidebar-row-note.md", "--await-native", "5000",
            "--editor", r'document-editor {"expect":"# Local\n","select":[8,8]}',
            "--editor", r'document-editor {"insert":"桜 🍎 sample","expect":"# Local\n桜 🍎 sample"}',
            "--advance-ms", "700", "--await-native", "5000", "--press-id", "mode-split",
            "--advance-ms", "300", "--expect-text", "桜 🍎 sample",
            "--fill-id", "sidebar-search sample", "--advance-ms", "210", "--await-native", "5000",
            "--expect-absent", "other", "--expect-text", "note", "--press-id", "sidebar-search-clear",
            "--advance-ms", "210", "--await-native", "5000", "--expect-text", "other",
            *settings, "--press-id", "ui-font-size-inc", "--switch-engine", "main", "--advance-ms", "55")
        assert note.read_text() == "# Local\n桜 🍎 sample"
        (vault / "newest.md").write_text("# Newest\n")
        run(*ready, "--expect-text", "newest", "--editor", r'document-editor {"expect":"# Local\n桜 🍎 sample"}',
            *settings, "--expect-text", "15")
        assert json.loads(prefs.read_text())["prefs.uiFontSize"] == "15"


if __name__ == "__main__":
    main()
