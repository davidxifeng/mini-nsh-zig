"""Headless integration with an explicitly built, trusted NSH 0.9 mymd plugin."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path)
parser.add_argument("--mymd", type=Path, default=repo.parent / "mymd")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
app = [args.bin.resolve(), "--native", args.plugin.resolve()]


def run(*options):
    subprocess.run([*app, *options], timeout=30, check=True)


def probe(directory, case, *steps):
    root = directory / case
    root.mkdir()
    vault = root / "vault"
    entry = root / "App.ts"
    archive = root / "app.nshbc"
    shutil.copyfile(repo / "tests/native" / (case + ".ts"), entry)
    (root / "fixture.ts").write_text("export const root = " + json.dumps(str(vault)) + ";")
    run("--compile", entry, "-o", archive)
    assert not vault.exists()
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        vault.mkdir()
        run("--headless", mode, source, *steps)
        if case == "Vault":
            assert (vault / "日記.md").read_text() == "edited"
            assert (vault / "preview.png").read_bytes() == bytes([0, 128, 255])
        shutil.rmtree(vault)
        entry.unlink(missing_ok=True)
        (root / "fixture.ts").unlink(missing_ok=True)


with tempfile.TemporaryDirectory() as tmp:
    directory = Path(tmp).resolve()
    run("--compile", args.mymd / "App.tsx", "-o", directory / "mymd.nshbc")
    probe(directory, "Vault", "--expect-text", "StoatMD")
