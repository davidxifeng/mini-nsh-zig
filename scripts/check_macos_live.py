"""Opt-in interaction checks. Activates only the dedicated test windows."""
import argparse
import json
import os
import re
from pathlib import Path
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
source = root / "tests/macos/interaction"
cli = root / "zig-out/bin/mini-nsh-zig"


def foreground_pid():
    # No Accessibility or System Events access. Only compare the process ID.
    return subprocess.check_output(["osascript", "-l", "JavaScript", "-e",
        "ObjC.import('AppKit'); $.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier"],
        text=True, timeout=5).strip()


def run_host(args, home):
    previous = foreground_pid()
    result = subprocess.run(args, cwd=home, env=dict(os.environ, HOME=str(home), NSH_TEST_ACTIVE_WINDOW="1"),
                            text=True, capture_output=True, timeout=20)
    print(result.stderr, end="", flush=True)
    for _ in range(8):
        if foreground_pid() == previous:
            print("Previous foreground process restored", flush=True)
            break
        time.sleep(0.08)
    else:
        raise RuntimeError("Foreground changed. Leaving the selected application alone")
    if result.returncode or not re.search(r"^\[live\] step=\d+ passed$", result.stderr, re.M):
        raise RuntimeError(f"Interaction probe failed, exit {result.returncode}")


def interaction(home):
    plugin = home / "interaction.dylib"
    subprocess.run(["xcrun", "clang", "-mmacosx-version-min=14.0", "-fobjc-arc", "-fblocks",
                    "-dynamiclib", "-framework", "AppKit", "-framework", "QuartzCore",
                    "-I", root / "src/js", "-I", root / "vendor/quickjs",
                    source / "Live.m", "-o", plugin], check=True)
    data = home / "data"
    data.mkdir()
    args = [cli, "--home-dir", home, "--data-dir", data, "--tsx", source / "App.tsx"]
    run_host([cli, "--native", plugin, *args[1:]], home)
    if json.loads((data / "storage.json").read_text()) != {"submits": "2"}:
        raise RuntimeError("Unexpected storage after shutdown")
    subprocess.run([*args, "--headless", "--expect-text", "累计提交 2 次，仅保存次数",
                    "--expect-text", "主窗口提交 0 次 · 快捷键 0 次"], check=True, cwd=home,
                   env=dict(os.environ, HOME=str(home)), timeout=15)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--activate", action="store_true", required=True,
                        help="allow a brief foreground test in this session")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        interaction(Path(tmp).resolve())
