"""Median wall-clock costs of the installed CLI. Run from the repository root."""
import argparse
import json
import os
from pathlib import Path
from statistics import median
import shutil
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser()
parser.add_argument("--bin", type=Path, default=Path("zig-out/bin/mini-nsh-zig"))
parser.add_argument("--root", type=Path, default=Path(os.environ.get("NSH_ROOT", "../native-shell")))
parser.add_argument("--reference", help="optional installed nsh binary")
parser.add_argument("--tsc", type=Path, help="use the same tsc for both CLIs")
parser.add_argument("--runs", type=int, default=9)
args = parser.parse_args()
if args.runs < 1:
    parser.error("--runs must be positive")
binary = args.bin.resolve(strict=True)
env = os.environ.copy()
if args.tsc:
    env["NSH_TSC"] = str(args.tsc.resolve(strict=True))


def invoke(*argv):
    start = time.perf_counter_ns()
    proc = subprocess.run(argv, capture_output=True, text=True, timeout=120, env=env)
    elapsed = (time.perf_counter_ns() - start) / 1e6
    if proc.returncode:
        raise RuntimeError((argv, proc.stdout, proc.stderr))
    return elapsed, proc.stderr


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    source = args.root / "examples/keyboard-capture"
    app, extension = root / "app", root / "native"
    shutil.copytree(source, app, ignore=shutil.ignore_patterns(".nsh", ".git"))
    entry = app / "App.tsx"
    build = (binary, "build", app)
    run = ("--headless", "--expect-text", "Keyboard capture")
    cold, _ = invoke(binary, "init", extension, "--template", "zig")
    native = (binary, "run", extension, "--headless", "--press", "Tap", "--expect-text", "1")
    assert "[zig] hit" in invoke(*native, "--trace")[1]
    check = (binary, "check", app)
    cases = {
        "low_level_source": [(binary, "--tsx", entry, *run)],
        "project_source": [(binary, "run", app, *run)],
        "two_pass_build": [(binary, "--check-imports", entry),
                           (binary, "--compile", entry, "-o", root / "old.nshbc")],
        "build": [build],
        "incremental_check": [check],
        "check_then_build": [check, build],
        "native_cached_run": [native],
    }
    if args.reference:
        ref = root / "nsh"
        shutil.copytree(source, ref, ignore=shutil.ignore_patterns(".nsh", ".git"))
        cases.update({
            "nsh_build": [(args.reference, "build", ref, "-o", root / "ref-out")],
            "nsh_incremental_check": [(args.reference, "check", ref)],
        })
    times = {k: [] for k in cases}
    for i in range(args.runs + 1):
        for name in (cases if i % 2 else reversed(cases)):
            elapsed = sum(invoke(*argv)[0] for argv in cases[name])
            if i:
                times[name].append(elapsed)
    assert (app / ".nsh/out/App.nshbc").read_bytes() == (root / "old.nshbc").read_bytes()
    print(json.dumps({"runs": args.runs, "zig_init_ms": round(cold, 2),
                      "median_ms": {k: round(median(v), 2) for k, v in times.items()}}, indent=2))
