"""Link a standalone AppKit client and run it in a temporary, nonactivating host."""
import argparse
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import tempfile

import macos_diagnostics

repo = Path(__file__).resolve().parents[1]
fixture = repo / "tests/macos/embed"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--prefix", type=Path, default=repo / "zig-out", help="installed library and header")
group = parser.add_mutually_exclusive_group()
group.add_argument("--tsan", action="store_true", help="use a -Dtsan library and instrument the host")
group.add_argument("--checker", action="store_true", help="inject Xcode's Main Thread Checker")
parser.add_argument("--runs", type=int, default=1, help="fresh host processes, each with isolated storage")
args = parser.parse_args()
if args.runs < 1:
    parser.error("--runs must be positive")
prefix = args.prefix.resolve(strict=True)

with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp).resolve()
    shutil.copyfile(prefix / "lib/libmini_nsh.dylib", home / "libmini_nsh.dylib")
    if not args.tsan:
        commands = subprocess.check_output(["xcrun", "vtool", "-show-build", home / "libmini_nsh.dylib"], text=True)
        if not re.search(r"minos\s+14\.0\s", commands):
            raise RuntimeError(commands)
    flags = ["-fsanitize=thread"] if args.tsan else ["-mmacosx-version-min=14.0", "-Wl,-rpath,@executable_path"]
    subprocess.run(["xcrun", "clang", *flags, "-fobjc-arc", "-fblocks", "-framework", "AppKit",
                    "-I", prefix / "include", fixture / "Host.m", "-L", home, "-lmini_nsh",
                    "-o", home / "host"], check=True)
    for name in ("App", "Broken"):
        subprocess.run([repo / "zig-out/bin/mini-nsh-zig", "--compile", fixture / f"{name}.tsx",
                        "-o", home / f"{name}.nshbc"], check=True)
    samples = []
    for index in range(args.runs):
        data = home / str(index)
        data.mkdir()
        for name in ("App.nshbc", "Broken.nshbc"):
            os.link(home / name, data / name)
        env = dict(os.environ, HOME=str(data))
        verify = macos_diagnostics.configure(env, args.tsan) if args.tsan or args.checker else None
        result = subprocess.run([home / "host"], cwd=data, env=env, timeout=60, capture_output=True, text=True)
        if result.returncode or result.stderr.count("Error: intentional embedding reload failure") != 2:
            raise RuntimeError(f"host exit {result.returncode}\\n{result.stdout}{result.stderr}")
        if verify:
            print(verify(result.stderr), "passed")
        values = dict(field.split("=") for field in result.stdout.split())
        samples.append((float(values["pair_ready_ms"]), int(values["pair_rss"]) / 2**20,
                        int(values["peak_rss"]) / 2**20))
    ready, rss, peak = map(statistics.median, zip(*samples))
    print(f"Both AppKit lifecycle orders passed ({args.runs} runs). Median pair ready {ready:.2f} ms, "
          f"RSS {rss:.2f} MiB, process peak {peak:.2f} MiB")
