"""Check callback lifetimes with a trusted NSH probe built by build_native.py."""
import argparse
import json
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


def check_reads(root):
    """A native model loader needs both the app declaration and the host grant."""
    home = root / "home"
    models = home / "models"
    models.mkdir(parents=True)
    model = models / "桜.livliv"
    sibling = home / "private.txt"
    outside = root / "outside"
    for file in (model, sibling, outside):
        file.write_text("test")
    link = models / "link"
    link.symlink_to(outside)
    entry = root / "App.ts"
    archive = root / "read.nshbc"
    for grants, expected in [([], False), (["${homeDir}/models", str(outside)], True)]:
        (root / "nsh.json").write_text(json.dumps({"capabilities": {"fs": {"read": grants}}}))
        checks = [f"Calls.readable({json.dumps(str(path))})" for path in (model, sibling, outside, link)]
        entry.write_text('import { createText, insert } from "nsh";\n'
                         'import { Calls } from "callback-probe";\n'
                         'insert(1, createText([' + ", ".join(checks) + '].join(",")));\n')
        run("--compile", entry, "-o", archive)
        for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
            run("--headless", mode, source, "--home-dir", home, "--expect-text",
                ("true" if expected else "false") + ",false,false,false")
            run("--headless", mode, source, "--expect-text", "false,false,false,false")


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    check_reads(root / "grants")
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
