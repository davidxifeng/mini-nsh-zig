"""Exercise threaded rich text layout, failed reload, replacement and shutdown offscreen."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time

import macos_diagnostics

repo = Path(__file__).resolve().parents[1]


def exercise(binary, env, tmp):
    source = (repo / "tests/compat/RichText.tsx").read_text()
    entry = tmp / "App.tsx"
    entry.write_text(source)
    steps = [{"showing": "Ready"}, {"showing": "Ready", "overlay": True}]
    edits = [source + "\nexport const broken = ;"]
    for i in range(1, 6):
        label = f"Replacement {i}"
        steps.append({"showing": label, "replaced": True})
        # Change both the measured content and a native observation point.
        edits.append(source.replace("中🍎", "日本語🍎" * i).replace("Ready", label))
    log = tmp / "monitor.log"
    cmd = [binary.resolve(strict=True), "--headless", "--home-dir", tmp, "--data-dir", tmp / "data",
           "--tsx", entry, "--watch", "--watch-editor", json.dumps(steps)]
    with log.open("w") as stream, subprocess.Popen(cmd, cwd=tmp, stdout=stream, stderr=stream, env=env) as proc:
        try:
            for index, edit in enumerate(edits, 1):
                deadline = time.monotonic() + 20
                while f"[offscreen] watch_editor={index} " not in log.read_text():
                    if proc.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError(log.read_text())
                    time.sleep(0.02)
                staged = tmp / "next"
                staged.write_text(edit)
                staged.replace(entry)
            if proc.wait(timeout=20):
                raise RuntimeError(log.read_text())
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    trace = log.read_text()
    marks = re.findall(r"watch_editor=\d+ generation=(\d+) overlay=(\w+)", trace)
    if len(marks) != len(steps) or marks[0][0] != marks[1][0] or len(set(g for g, _ in marks)) != len(steps) - 1:
        raise RuntimeError(trace)
    return trace, marks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
    parser.add_argument("--tsan", action="store_true", help="check a -Dtsan binary instead of injecting Xcode's checker")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as home:
        env = dict(os.environ, HOME=home)
        verify = macos_diagnostics.configure(env, args.tsan)
        trace, marks = exercise(args.bin, env, Path(home).resolve())
        print(verify(trace), "passed, generations and overlay", marks)


if __name__ == "__main__":
    main()
