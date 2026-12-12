"""Exercise trusted Sakura and LivLiv extensions together without running either app."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugins", type=Path, nargs=3)
parser.add_argument("library", type=Path, help="Sakura's native-zig dylib")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
app = [args.bin.resolve()]


def run(*options):
    subprocess.run([*app, *options], timeout=30, check=True)


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp).resolve()
    entry = root / "App.ts"
    archive = root / "app.nshbc"
    shutil.copyfile(repo / "tests/native/Extensions.ts", entry)
    for plugin in args.plugins:
        app.extend(["--native", plugin.resolve(strict=True)])
        shutil.copy(plugin.with_suffix(".d.ts"), root)
    subprocess.run([app[0], "check", root, "--", "--skipLibCheck", "false"], timeout=30, check=True)
    run("--check-imports", entry)
    run("--compile", entry, "-o", archive)
    for file in root.glob("*.d.ts"):
        file.unlink()
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        data = root / ("データ" + mode)
        data.mkdir()
        params = dict(data=str(data), library=str(args.library.resolve(strict=True)))
        run("--headless", mode, source, "--data-dir", data, "--host-params", json.dumps(params),
            "--await-native", "3000", "--expect-text", "extensions passed")
        entry.unlink(missing_ok=True)
