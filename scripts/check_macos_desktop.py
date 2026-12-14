"""Opt-in Launch Services integration. No global keys or default handler changes."""
import argparse
import json
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import time
import uuid

from check_macos_live import cli, foreground_pid, root


def probe(home):
    source = root / "tests/macos/desktop"
    plugin = home / "desktop.dylib"
    bundle = home / "NSH Desktop Probe.app"
    session = "org.mini-nsh.m5.p" + uuid.uuid4().hex
    subprocess.run(["xcrun", "clang", "-mmacosx-version-min=14.0", "-fobjc-arc", "-fblocks",
                    "-dynamiclib", "-framework", "AppKit", "-framework", "QuartzCore",
                    "-I", root / "src/js", "-I", root / "vendor/quickjs",
                    source / "Live.m", "-o", plugin], check=True)
    subprocess.run([cli, "package", source, "--id", session, "--native", plugin, "-o", bundle], check=True)
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    assert info["CFBundleDocumentTypes"][0]["CFBundleTypeExtensions"] == ["nshm5probe"]
    files = [home / (stem + ".nshm5probe") for stem in ["初回 桜", "Next #2", "第三"]]
    for path in files:
        path.write_text("test")
    log = home / "stderr"
    previous = foreground_pid()
    command = ["/usr/bin/open", "-a", bundle]
    child = subprocess.Popen([*command, "-n", "-W", "--stderr", log, "--stdout", home / "stdout",
                              "--env", "NSH_TEST_ACTIVE_WINDOW=1", "--env", f"NSH_TEST_RETURN_PID={previous}",
                              "--env", f"HOME={home}", files[0]])
    sent = reopened = False
    try:
        deadline = time.monotonic() + 15
        while child.poll() is None and time.monotonic() < deadline:
            out = log.read_text() if log.exists() else ""
            warm = not sent and "[live] step=1 complete" in out
            reopen = not reopened and "[desktop] hidden" in out
            if warm or reopen:
                pid = re.search(r"\[desktop\] pid=(\d+)", out)[1]
                if foreground_pid() != pid:
                    raise RuntimeError("Test app lost foreground before open")
                subprocess.run([*command, *(files[1:] if warm else [])], check=True, timeout=4)
                if warm:
                    sent = True
                else:
                    reopened = True
            time.sleep(.03)
        child.wait(timeout=2)
    finally:
        out = log.read_text() if log.exists() else ""
        print(out, end="")
        if (home / "stdout").exists():
            out += (home / "stdout").read_text()
        if child.poll() is None:
            child.terminate()
            child.wait()
    assert sent and reopened and child.returncode == 0 and re.search(r"^\[live\] step=\d+ passed$", out, re.M), out[-400:]
    paths = [p for row in re.findall(r"M5 documents (\[.*\])", out) for p in json.loads(row)]
    assert paths == list(map(str, files)), paths
    assert foreground_pid() == previous
    print("Launch Services passed, previous foreground application restored")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--activate", action="store_true", required=True)
    parser.parse_args()
    # Launch Services can open a specific bundle under the system temporary
    # directory while excluding it from the document handler list.
    cache = root / ".cache"
    cache.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=cache, prefix="desktop-") as tmp:
        probe(Path(tmp).resolve())
