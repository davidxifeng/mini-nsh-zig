"""Exercise the installed CLI outside the checkout. Never show a window."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

bin = Path(os.environ.get("MINI_NSH_BIN", "zig-out/bin/mini-nsh-zig")).resolve()


def cli(*args, cwd=None, fail=False, env=None):
    run = subprocess.run([bin, *args], cwd=cwd, capture_output=True, text=True, timeout=90, env=env)
    assert (run.returncode != 0) == fail, (args, run.stdout, run.stderr)
    return run


with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp).resolve()
    root = base / "Project 桜"
    cli("init", root, "--name", "Hello 桜")
    config = root / "nsh.json"
    manifest = json.loads(config.read_text())
    assert manifest["id"] == "com.example.hello"
    src = root / "App.tsx"
    original = src.read_text()
    src.write_text("// app\n" + original)
    cli("init", "--name", "Keep my files", cwd=root)
    assert src.read_text().startswith("// app") and json.loads(config.read_text()) == manifest
    cli("check", cwd=root)
    assert (root / ".nsh/tsc.tsbuildinfo").is_file()
    nested = root / "src" / "Main.tsx"
    nested.parent.mkdir()
    src.rename(nested)
    manifest["entry"] = "src/Main.tsx"
    config.write_text("\ufeff" + json.dumps(manifest))
    report = json.loads(cli("check", nested, "--format", "json").stdout)
    assert report["ok"] and Path(report["root"]) == root
    assert not (nested.parent / ".nsh").exists()
    config.write_text(json.dumps(dict(manifest, entry="../escape.tsx")))
    assert "InvalidProjectPath" in cli("check", root, fail=True).stderr
    config.write_text(json.dumps(manifest))
