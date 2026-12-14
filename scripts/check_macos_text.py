"""Exercise threaded rich text layout, failed reload, replacement and shutdown offscreen."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time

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
    if "Main Thread Checker:" in trace or "WARNING: ThreadSanitizer" in trace:
        raise RuntimeError(trace)
    return trace, marks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
    parser.add_argument("--tsan", action="store_true", help="check a -Dtsan binary instead of injecting Xcode's checker")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as home:
        env = dict(os.environ, HOME=home)
        if args.tsan:
            name = "ThreadSanitizer"
            marker = "Running under ThreadSanitizer"
            # Zig 0.17.1's runtime misses dispatch_group_async/wait synchronization.
            # Use the GCD-aware runtime only in the instrumented child and check
            # dyld's actual choice, even if the executable has its own rpath.
            library = "libclang_rt.tsan_osx_dynamic.dylib"
            path = subprocess.check_output(["xcrun", "clang", "--print-file-name=" + library], text=True).strip()
            runtime = Path(path).resolve(strict=True)
            env.update(DYLD_LIBRARY_PATH=str(runtime.parent), DYLD_PRINT_LIBRARIES="1",
                       TSAN_OPTIONS="verbosity=1:halt_on_error=1")
        else:
            name = "Main Thread Checker"
            marker = r"Swizzled [1-9]\d* methods"
            developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
            checker = (developer / "usr/lib/libMainThreadChecker.dylib").resolve(strict=True)
            env.update(DYLD_INSERT_LIBRARIES=str(checker), MTC_VERBOSE="1")
        trace, marks = exercise(args.bin, env, Path(home).resolve())
        if args.tsan and str(runtime) not in trace:
            raise RuntimeError("Xcode's GCD-aware ThreadSanitizer runtime was not loaded")
        if not re.search(marker, trace):
            raise RuntimeError(f"Could not confirm that {name} was loaded")
        print(name, "passed, generations and overlay", marks)


if __name__ == "__main__":
    main()
