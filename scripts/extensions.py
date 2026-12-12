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

# The original SQLite service emits native events on its Tokio worker.
# A live subscription must not keep the offscreen wait loop busy.
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp).resolve()
    project = root / "source"
    project.mkdir()
    entry = project / "App.tsx"
    archive = root / "subscriptions.nshbc"
    shutil.copyfile(repo / "tests/native/Subscriptions.tsx", entry)
    shutil.copy(repo.parent / "sakura/src/services/sqlite.ts", project)
    for plugin in args.plugins[:2]:
        shutil.copy(plugin.with_suffix(".d.ts"), project)
    subprocess.run([app[0], "check", project, "--", "--skipLibCheck", "false"], timeout=30, check=True)
    run("--compile", entry, "-o", archive)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        data = root / mode
        data.mkdir()
        params = json.dumps(dict(library=str(args.library.resolve(strict=True))))
        run("--headless", mode, source, "--home-dir", root, "--data-dir", data, "--host-params", params,
            "--await-native", "5000", "--expect-text", "Ready", "--expect-text", "Watching",
            "--press-id", "write", "--await-text", "3000 Events 1!+", "--await-native", "3000",
            "--press-id", "toggle", "--expect-absent", "Watching",
            "--press-id", "write", "--await-text", "3000 Events 1!+2", "--await-native", "3000",
            "--press-id", "toggle", "--expect-text", "Watching",
            "--press-id", "write", "--await-text", "3000 Events 1!+23+", "--await-native", "3000")
        if mode == "--tsx":
            shutil.rmtree(project)

# Use the application's own staging service with no network or system picker.
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp).resolve()
    project = root / "source"
    project.mkdir()
    entry = project / "App.ts"
    archive = root / "attachments.nshbc"
    shutil.copyfile(repo / "tests/native/Attachments.ts", entry)
    for module in ("attachments", "kikyoFiles", "kikyo", "nativeMacos"):
        shutil.copy(repo.parent / "sakura/src/services" / (module + ".ts"), project)
    grants = dict(picker=True, fs=dict(read=["${dataDir}"], write=["${dataDir}"]))
    (project / "nsh.json").write_text(json.dumps(dict(capabilities=grants)))
    samples = repo / "tests/compat/Picker/samples"
    run("--check-imports", entry)
    run("--compile", entry, "-o", archive)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        data = root / mode
        data.mkdir()
        run("--headless", mode, source, "--data-dir", data, "--pick-file", samples / "資料.txt",
            "--pick-file", samples / "image.tif", "--await-native", "5000", "--expect-text", "attachments passed")
        staged = list((data / "attachments").iterdir())
        assert len(staged) == 2
        by_type = {path.suffix: path.read_bytes() for path in staged}
        assert by_type[".txt"] == (samples / "資料.txt").read_bytes()
        assert by_type[".jpg"].startswith(b"\xff\xd8") and by_type[".jpg"].endswith(b"\xff\xd9")
        if mode == "--tsx":
            shutil.rmtree(project)
