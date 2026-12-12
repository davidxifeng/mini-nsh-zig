"""Exercise macOS children through both headless loader paths in an isolated directory."""
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1]
app = Path(os.environ.get("MINI_NSH_BIN", root / "zig-out/bin/mini-nsh-zig")).resolve()
fixture = root / "tests/compat/Process/App.tsx"
commands = ("printf", "nsh-test-echo", "/bin/cat", "/bin/sleep", "/bin/echo", "/usr/bin/false",
            "/usr/bin/env", "/bin/pwd", "/nonexistent/nsh-fixture", "/usr/bin/head")
with TemporaryDirectory() as tmp:
    work = Path(tmp).resolve()
    data = work / "data"
    (data / "allowed").mkdir(parents=True)
    (data / "allowed/link").symlink_to(work)
    echo = work / "nsh-test-echo"
    echo.write_text(f"#!{sys.executable}\n" + r"""
import os
os.write(1, b"ready\xe2")
line = os.read(0, 64)
os.write(2, b"warning")
os.write(1, b"\x82\xac" + line)
raise SystemExit(17)
""")
    echo.chmod(0o700)
    env = dict(os.environ, PATH=f"{work}:/usr/bin:/bin", MINI_NSH_TEST_ENV="allowed", MINI_NSH_HIDDEN="secret")
    archive = work / "app.nshbc"
    subprocess.run([app, "--compile", fixture, "-o", archive], check=True)
    grants = [value for command in commands for value in ("--test-process", command)]
    for mode, source in [("--tsx", fixture), ("--bytecode", archive)]:
        subprocess.run([app, "--headless", mode, source, "--data-dir", data, *grants,
                        "--press-id", "unmount", "--await-native", "10000", "--expect-text", "cancelled",
                        "--expect-text", "process passed"], env=env, check=True, timeout=20)
