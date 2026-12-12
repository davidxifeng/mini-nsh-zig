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


def measure(apps, name):
    executable = apps / (name + ".app") / "Contents/MacOS/mini-nsh-app"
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
        command = ["/usr/bin/time", "-l", executable, "--headless", "--smoke-test", "--trace",
                   "--home-dir", root, "--data-dir", data, "--viewport", "1180x760",
                   "--await-native", "20000", *CHECKS[name], "--next-frame"]
        result = subprocess.run(command, cwd=root, env=env, capture_output=True, text=True, timeout=60)
    log = result.stderr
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
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    apps = args.apps.resolve(strict=True)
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
