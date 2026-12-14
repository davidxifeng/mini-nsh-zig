"""Measure first commit, offscreen mount and peak RSS of trusted macOS bundles."""
import argparse
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import tempfile


CHECKS = {
    "Sakura": ("--expect-id", "chat-input"),
    "LivLiv Studio": ("--expect-text", "Kujira · 1024×1536 · 42 layers · 2 soft parts"),
    "StoatMD": ("--expect-text", "note"),
}


def measure(apps, name, binary=None):
    contents = apps / (name + ".app") / "Contents"
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        env = dict(os.environ, HOME=str(root))
        env.pop("NSH_ZIG_LIB", None)
        data = root / "data"
        data.mkdir()
        if name == "StoatMD":
            vault = root / "vault"
            vault.mkdir()
            (vault / "note.md").write_text("# Local\n")
            (data / "storage.json").write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
        command = ["/usr/bin/time", "-l", binary or contents / "MacOS/mini-nsh-app", "--headless",
                   "--home-dir", root, "--data-dir", data, "--viewport", "1180x760"]
        if binary:
            # Keep the original archive and adapter binaries constant while
            # comparing two CLI runtimes without altering the signed bundles.
            config = json.loads((contents / "Resources/Runtime.json").read_text())
            for i in range(config["adapters"]):
                command.extend(["--native", contents / f"Frameworks/adapter-{i}.dylib"])
            if config["bridge"]:
                env["NSH_ZIG_LIB"] = str(contents / "Frameworks/bridge.dylib")
            if config["window"]:
                command.extend(["--app-window", json.dumps(config["window"])])
            command.extend(["--bytecode", contents / "Resources/App.nshbc", "--await-first-mount", "20000"])
        else:
            command.extend(["--smoke-test", "--trace", "--await-native", "20000", *CHECKS[name], "--next-frame"])
        result = subprocess.run(command, cwd=root, env=env, capture_output=True, text=True, timeout=60)
    log = result.stderr
    if binary:
        first = re.search(r"\[offscreen\] threaded_first_mount_us=(\d+) initial_items=(\d+)", log)
        if result.returncode or not first or int(first[2]) == 0:
            raise RuntimeError(f"{name} failed in {binary}\n{log}")
        return int(first[1]) / 1000, int(first[2])
    read = re.search(r"\[trace\] build=read duration_us=(\d+)", log)
    commit = re.search(r"\[trace\] commit=1 .*trigger=initial .*dispatch_us=(\d+) commit_us=(\d+)", log)
    mount = re.search(r"\[trace\] mount=1 backend=offscreen .*mount_us=(\d+)", log)
    rss = re.search(r"(\d+)\s+maximum resident set size", log)
    if result.returncode or "steps=3 passed" not in log or not all((read, commit, mount, rss)):
        raise RuntimeError(f"{name} failed to mount or returned an incomplete trace\n{log}")
    return (int(read[1]) / 1000, int(commit[1]) / 1000, int(commit[2]) / 1000,
            int(mount[1]) / 1000, int(rss[1]) / 1024**2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apps", type=Path)
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--compare", type=Path, nargs=2, metavar=("BEFORE", "AFTER"),
                        help="compare untraced engine startup through first offscreen mount using two CLI builds")
    parser.add_argument("--report-counts", action="store_true",
                        help="report timings separately when each build has a stable but different mount count")
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    if args.report_counts and not args.compare:
        parser.error("--report-counts requires --compare")
    apps = args.apps.resolve(strict=True)
    if args.compare:
        builds = [p.resolve(strict=True) for p in args.compare]
        print("Threaded startup medians in ms", flush=True)
        for name in CHECKS:
            times = [[], []]
            counts = [set(), set()]
            # Warm up both binaries before collecting alternating pairs.
            for trial in range(-1, args.runs):
                for index in (trial % 2, 1 - trial % 2):
                    ms, count = measure(apps, name, builds[index])
                    if trial >= 0:
                        times[index].append(ms)
                    counts[index].add(count)
            if any(len(c) != 1 for c in counts):
                raise RuntimeError(f"Inconsistent initial mount for {name}: {counts}")
            if counts[0] != counts[1] and not args.report_counts:
                raise RuntimeError(f"Different initial mounts for {name}: {counts}")
            if args.report_counts:
                for binary, values, items in zip(builds, times, counts):
                    print(f"{name:16s} {binary.name} {statistics.median(values):8.3f} ms "
                          f"[{min(values):.3f}, {max(values):.3f}] ({items.pop()} items)", flush=True)
                continue
            before, after = map(statistics.median, times)
            print(f"{name:16s} {before:8.2f} -> {after:8.2f}  ({counts[0].pop()} items)", flush=True)
        return
    samples = {name: [] for name in CHECKS}
    for _ in range(args.runs):
        for name in CHECKS:
            samples[name].append(measure(apps, name))
    print(f"Median of {args.runs} fresh processes per app")
    print("App               read_ms   eval_ms commit_ms  mount_ms  peak_MiB")
    for name, rows in samples.items():
        print(f"{name:16s}" + "".join(f"{statistics.median(column):10.2f}" for column in zip(*rows)))


if __name__ == "__main__":
    main()
