"""Compare macOS peak RSS during headless TSX branch and keyed row replacement."""
import argparse
import re
import statistics
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--bin", type=Path, default=root / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--baseline", type=Path)
parser.add_argument("--runs", type=int, default=5)
args = parser.parse_args()
if args.runs < 1:
    parser.error("--runs must be positive")


def measure(binary, case, live, presses):
    # Each press makes 256 replacements, then notifies the live readers.
    # If also writes once through the newly bound setter.
    drops = 256 * presses
    mounts = live + drops
    reads = mounts + presses * (2 if live == 1 else live)
    result = subprocess.run([
        "/usr/bin/time", "-l", binary, "--headless", "--trace", "--tsx",
        root / "tests/compat" / case, *(["--press-id", "cycle"] * presses),
        "--expect-text", f"{mounts}/{drops}/{reads}",
    ], capture_output=True, text=True, timeout=30)
    if result.returncode:
        raise RuntimeError(result.stderr)
    peak = re.search(r"(\d+)\s+maximum resident set size", result.stderr)
    if not peak:
        raise RuntimeError("expected macOS time -l output")
    slots = re.search(r"reactive effect_slots=(\d+) signal_capacity=(\d+)", result.stderr)
    return int(peak[1]), slots.groups() if slots else None


bins = {"current": args.bin.resolve()}
if args.baseline:
    bins["baseline"] = args.baseline.resolve()
for case, live in (("ReactiveReuse.tsx", 1), ("EachReuse.tsx", 3)):
    expected = measure(bins["current"], case, live, 1)[1]
    if not expected:
        raise RuntimeError("missing reactive trace")
    if "baseline" in bins:
        measure(bins["baseline"], case, live, 1)
    print(f"{case} effect_slots={expected[0]} signal_capacity={expected[1]}")
    for presses in (1, 4, 16, 64):
        samples = {name: [] for name in bins}
        for i in range(args.runs):
            for name in (bins if i % 2 else reversed(bins)):
                peak, slots = measure(bins[name], case, live, presses)
                if name == "current" and slots != expected:
                    raise RuntimeError(f"{case} bridge grew from {expected} to {slots}")
                samples[name].append(peak)
        print(f"cycles={presses * 256}", *(f"{name}_peak_mib={statistics.median(peaks) / 2**20:.3f}"
                                           for name, peaks in samples.items()))
