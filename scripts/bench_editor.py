"""Measure the macOS editor's offscreen layout and repeated fold commands."""
import argparse
from pathlib import Path
import re
import shutil
import statistics
import tempfile
import time
import subprocess

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--bin", type=Path, default=root / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--baseline", type=Path)
parser.add_argument("--rich", action="store_true", help="measure 512 edits in a 256-paragraph rich document")
parser.add_argument("--mymd", type=Path, help="measure decorated Markdown with the original mymd provider")
parser.add_argument("--memory", action="store_true",
                    help="include process peaks for the compiler, both loaders, first mount and minimal imports")
parser.add_argument("--runs", type=int, default=7)
args = parser.parse_args()
if args.rich and (args.mymd or args.memory):
    parser.error("--rich measures standalone rich editing and includes peak memory")
if args.memory and args.mymd:
    parser.error("--memory measures the framework EditorLarge fixture only")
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


entry = "tests/compat/EditorLarge.tsx"
steps = ["--press-id", "all", "--expect-text", "4096/81900",
         "--editor", 'editor {"lines":[1,5,6,10,11,15,16,20,21,25]}',
         "--press-id", "all", "--press-id", "clear", "--press-id", "end",
         "--editor", 'editor {"selection":[90112,90112]}']


def timed(binary, command, expected):
    result = subprocess.run(["/usr/bin/time", "-l", binary.resolve(), *command],
                            cwd=root, capture_output=True, text=True, timeout=30)
    log = result.stderr
    rss = re.search(r"(\d+)\s+maximum resident set size", log)
    if result.returncode or not rss or expected not in log:
        raise RuntimeError(log)
    return int(rss[1]) / 1024**2, log


def compile_ms(log):
    match = re.search(r"build=compile duration_us=(\d+)", log)
    if not match:
        raise RuntimeError(log)
    return int(match[1]) / 1000


def measure_imports(binary, directory, values):
    # Identical UI with and without the base module. Keep these projects
    # separate from the repository's manifest, resources and adapters.
    page = 'import {mount,Text} from "nsh";mount(()=><Text>ok</Text>);'
    source, archive = directory / "App.tsx", directory / "app.nshbc"
    for name, prefix in (("nsh", ""), ("nsh/base", 'import "nsh/base";')):
        source.write_text(prefix + page)
        values[name + " compile MiB"] = timed(binary, ["--compile", source, "-o", archive], "[compile]")[0]
        for loader, flag, file in (("TSX", "--tsx", source), ("NSHB", "--bytecode", archive)):
            command = ["--headless", "--trace", flag, file, "--expect-text", "ok"]
            start = time.perf_counter_ns()
            rss, log = timed(binary, command, "[headless]")
            # Process launch through shutdown, including /usr/bin/time, with warm OS caches.
            values[f"{name} {loader} wall ms"] = (time.perf_counter_ns() - start) / 1e6
            values[f"{name} {loader} MiB"] = rss
            if loader == "TSX":
                values[name + " compile ms"] = compile_ms(log)


def measure(binary):
    if args.rich:
        command = ["--headless", "--trace", "--tsx", root / "tests/native/RichTyping.tsx",
                   "--press-id", "type", "--expect-text", "typing complete"]
        peak, log = timed(binary, command, "steps=2 passed")
        dispatch = re.search(r"trigger=press .*?dispatch_us=(\d+)", log)
        events = re.search(r"undo_events=(\d+)", log)
        if not dispatch or not events:
            raise RuntimeError(log)
        return {"512 edits ms": int(dispatch[1]) / 1000, "peak MiB": peak, "undo events": int(events[1])}
    if args.mymd:
        return measure_markdown(binary)
    common = ["--headless", "--trace", "--viewport", "480x300"]
    source = [*common, "--tsx", entry]
    peak, log = timed(binary, [*source, *steps], "steps=7 passed")
    mounts = dict(re.findall(r"mount=(\d+) backend=offscreen .*?mount_us=(\d+)", log))
    presses = re.findall(r"commit=(\d+) .*?trigger=press .*?dispatch_us=(\d+)", log)
    if len(presses) != 4:
        raise RuntimeError(log)
    values = {"peak MiB": peak, "initial mount ms": int(mounts["1"]) / 1000}
    # Compare fresh process high-water marks. They overlap and are not additive.
    if args.memory:
        values["editor compile ms"] = compile_ms(log)
        with tempfile.TemporaryDirectory() as tmp:
            archive = Path(tmp) / "editor.nshbc"
            values["compile MiB"] = timed(binary, ["--compile", entry, "-o", archive], "[compile]")[0]
            for name, cmd in (("TSX", source), ("NSHB", [*common, "--bytecode", archive])):
                values[name + " headless MiB"] = timed(binary, [*cmd, "--expect-id", "editor"], "[headless]")[0]
                values[name + " mount MiB"] = timed(binary, [*cmd, "--editor", 'editor {"selection":[0,0]}'], "[offscreen]")[0]
            values["NSHB full MiB"] = timed(binary, [*common, "--bytecode", archive, *steps], "steps=7 passed")[0]
            measure_imports(binary, Path(tmp), values)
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
