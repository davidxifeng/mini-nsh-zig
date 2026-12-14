"""Link a standalone AppKit client and run it in a temporary, nonactivating host."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
fixture = repo / "tests/macos/embed"
prefix = repo / "zig-out"

with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp).resolve()
    shutil.copyfile(prefix / "lib/libmini_nsh.dylib", home / "libmini_nsh.dylib")
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit",
                    "-I", prefix / "include", fixture / "Host.m", "-L", home, "-lmini_nsh",
                    "-Wl,-rpath,@executable_path", "-o", home / "host"], check=True)
    subprocess.run([prefix / "bin/mini-nsh-zig", "--compile", fixture / "App.tsx",
                    "-o", home / "App.nshbc"], check=True)
    subprocess.run([home / "host"], check=True, cwd=home, env=dict(os.environ, HOME=str(home)), timeout=30)
