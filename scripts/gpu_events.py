"""Exercise real NSH render-thread events without showing a window."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path)
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
app = [args.bin.resolve(), "--native", args.plugin.resolve(strict=True)]

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    project = root / "src"
    project.mkdir()
    entry = project / "App.tsx"
    archive = root / "events.nshbc"
    shutil.copy(repo / "tests/native/gpu-events/App.tsx", entry)
    shutil.copy(args.plugin.with_suffix(".d.ts"), project)
    subprocess.run([app[0], "check", project, "--", "--skipLibCheck", "false"], check=True, timeout=30)
    subprocess.run([*app, "--compile", entry, "-o", archive], check=True, timeout=30)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        run = [*app, "--headless", "--smoke-test", mode, source]
        subprocess.run([*run, "--next-frame", "--expect-text", "Events 桜1/1",
                        "--next-frame", "--expect-text", "Events 桜1/1",
                        "--press-id", "change", "--next-frame", "--expect-absent", "Layer",
                        "--expect-text", "Events 桜1/1桜2/2", "--press-id", "restore",
                        "--next-frame", "--expect-text", "Events 桜1/1桜2/2桜3/3"],
                       check=True, timeout=30)
        failed = subprocess.run([*run, "--host-params", '{"fail":true}', "--next-frame"],
                                capture_output=True, text=True, timeout=30)
        if failed.returncode <= 0 or "meter callback failed" not in failed.stderr or "JsCallbackFailed" not in failed.stderr:
            raise RuntimeError(failed.stderr)
        if mode == "--tsx":
            shutil.rmtree(project)
