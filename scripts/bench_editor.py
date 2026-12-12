"""Measure the macOS editor's offscreen layout and repeated fold commands."""
import argparse
from pathlib import Path
import re
import shutil
import statistics
import tempfile
import subprocess

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--bin", type=Path, default=root / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--baseline", type=Path)
parser.add_argument("--mymd", type=Path, help="measure decorated Markdown with the original mymd provider")
parser.add_argument("--runs", type=int, default=7)
args = parser.parse_args()
if args.runs < 1:
    parser.error("--runs must be positive")


def measure_markdown(binary):
    with tempfile.TemporaryDirectory() as tmp:
        ui = Path(tmp) / "src/ui"
        ui.mkdir(parents=True)
        for source in ["markdownDecorations.ts", "documentAppearance.ts", "theme.ts", "prefs.ts"]:
            shutil.copyfile(args.mymd / "src/ui" / source, ui / source)
        entry = Path(tmp) / "App.tsx"
        shutil.copyfile(root / "tests/native/EditorMarkdown.tsx", entry)
        result = subprocess.run([
            binary.resolve(), "--headless", "--trace", "--tsx", entry, "--viewport", "560x380",
            "--editor", 'md {"span":{"at":3,"bold":true}}',
            "--editor", 'md {"select":[0,0],"insert":"#"}', "--press-id", "refresh",
            "--editor", 'md {"span":{"at":3,"bold":true}}', "--press-id", "mono",
            "--press-id", "theme",
            "--editor", 'md {"select":[3,3],"insert":"new"}', "--press-id", "refresh",
            "--editor", 'md {"span":{"at":3,"bold":false}}',
        ], cwd=root, capture_output=True, text=True, timeout=30)
    log = result.stderr
    mounts = dict(re.findall(r"mount=(\d+) backend=offscreen .*?mount_us=(\d+)", log))
    presses = re.findall(r"commit=(\d+) .*?trigger=press .*?dispatch_us=(\d+)", log)
    if result.returncode or "steps=9 passed" not in log or len(presses) != 4:
        raise RuntimeError(log)
    values = {"initial mount ms": int(mounts["1"]) / 1000}
    for label, (index, dispatch) in zip(("heading", "palette", "theme", "remove"), presses):
        values[label + " dispatch ms"] = int(dispatch) / 1000
        values[label + " mount ms"] = int(mounts[index]) / 1000
    return values


def measure(binary):
    if args.mymd:
        return measure_markdown(binary)
    result = subprocess.run([
        "/usr/bin/time", "-l", binary.resolve(), "--headless", "--trace",
        "--tsx", "tests/compat/EditorLarge.tsx", "--viewport", "480x300",
        "--press-id", "all", "--expect-text", "4096/81900",
        "--editor", 'editor {"lines":[1,5,6,10,11,15,16,20,21,25]}',
        "--press-id", "all", "--press-id", "clear", "--press-id", "end",
        "--editor", 'editor {"selection":[90112,90112]}',
    ], cwd=root, capture_output=True, text=True, timeout=30)
    log = result.stderr
    rss = re.search(r"(\d+)\s+maximum resident set size", log)
    mounts = dict(re.findall(r"mount=(\d+) backend=offscreen .*?mount_us=(\d+)", log))
    presses = re.findall(r"commit=(\d+) .*?trigger=press .*?dispatch_us=(\d+)", log)
    if result.returncode or not rss or "steps=7 passed" not in log or len(presses) != 4:
        raise RuntimeError(log)
    values = {"peak MiB": int(rss[1]) / 1024**2, "initial mount ms": int(mounts["1"]) / 1000}
    for label, (index, dispatch) in zip(("fold all", "repeat", "expand", "jump"), presses):
        values[label + " dispatch ms"] = int(dispatch) / 1000
        values[label + " mount ms"] = int(mounts[index]) / 1000
    return values


binaries = [args.bin] if not args.baseline else [args.baseline, args.bin]
samples = {binary: [] for binary in binaries}
for binary in binaries:
    measure(binary)
for i in range(args.runs):
    for binary in binaries[::1 if i % 2 == 0 else -1]:
        samples[binary].append(measure(binary))
for binary, rows in samples.items():
    print(f"{binary} ({len(rows)} runs, median)")
    for k in rows[0]:
        print(f"  {k:24} {statistics.median(r[k] for r in rows):9.3f}")
