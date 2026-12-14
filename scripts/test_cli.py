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

    cli("run", "--target", "macos", "--headless", root, "--press", "Tap", "--expect-text", "1")
    cli("dev", nested, "--headless", "--expect-text", "0")
    cli("run", "--headless", "--target", "ios", cwd=root, fail=True)
    value = root / "value.ts"
    value.write_text('export const label = "old";')
    nested.write_text('''import {mount, appInfo, Text} from "nsh";
import {label} from "../value";
mount(() => <Text>{label + ":" + appInfo().name + ":" + appInfo().development}</Text>);''')
    cli("run", "--headless", "--release", "--expect-text", "old:Hello 桜:false", cwd=root)
    # Drive an actual threaded watch through failure and recovery.
    steps = [{"showing": "old:Hello 桜:true"}, {"showing": "old:Hello 桜:true", "overlay": True},
             {"showing": "new:Hello 桜:true", "replaced": True}]
    with subprocess.Popen([bin, "dev", "--headless", nested, "--watch-editor", json.dumps(steps)],
                          stderr=subprocess.PIPE, text=True) as child:
        log = []
        for line in child.stderr:
            log.append(line)
            if "watch_editor=1 " in line:
                value.write_text("export const label = ;")
            if "watch_editor=2 " in line:
                value.write_text('export const label = "new";')
        assert child.wait(timeout=15) == 0 and "watch_editor=3 generation=1" in "".join(log), log

    cli("build", "--release", nested, "--trace")
    archive = root / ".nsh/out/App.nshbc"
    previous = archive.read_bytes()
    assert previous.startswith(b"NSHB")
    value.write_text("export const other = 3;")
    assert "InvalidImports" in cli("build", root, fail=True).stderr
    assert archive.read_bytes() == previous
    cli("run", archive, "--headless", "--expect-text", "new:Hello 桜:false")
    value.write_text('export const label = "new";')
    cli("build", "--out", base / "alt.nshbc", cwd=root)
    cli("run", base / "alt.nshbc", "--headless", "--expect-text", "new:Hello 桜:true")
