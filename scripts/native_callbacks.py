"""Check callback lifetimes with a trusted NSH probe built by build_native.py."""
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


def run(*steps):
    subprocess.run([*app, *steps], check=True, timeout=30)


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    project = root / "src"
    project.mkdir()
    entry = project / "App.ts"
    archive = root / "callbacks.nshbc"
    shutil.copy(repo / "tests/native/callbacks/App.ts", entry)
    shutil.copy(args.plugin.with_suffix(".d.ts"), project)
    subprocess.run([app[0], "check", project, "--", "--skipLibCheck", "false"], check=True, timeout=30)
    run("--compile", entry, "-o", archive)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        run("--headless", mode, source, "--home-dir", root, "--data-dir", root,
            "--await-native", "5000", "--expect-text", "callbacks passed")
        if mode == "--tsx":
            shutil.rmtree(project)
