"""Link a standalone AppKit client and run it in a temporary, nonactivating host."""
import argparse
import os
from pathlib import Path
import re
import shutil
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
args = parser.parse_args()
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
    env = dict(os.environ, HOME=str(home))
    verify = macos_diagnostics.configure(env, args.tsan) if args.tsan or args.checker else None
    result = subprocess.run([home / "host"], cwd=home, env=env, timeout=60, capture_output=True, text=True)
    if result.returncode or result.stderr.count("Error: intentional embedding reload failure") != 2:
        raise RuntimeError(f"host exit {result.returncode}\n{result.stdout}{result.stderr}")
    if verify:
        print(verify(result.stderr), "passed")
    print(result.stdout.strip())
