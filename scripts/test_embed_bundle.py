"""Sign and relocate a host-owned app with a nested NSHAppView dylib."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
prefix = repo / "zig-out"


def run(*args, **kwargs):
    subprocess.run(args, check=True, timeout=60, **kwargs)


with tempfile.TemporaryDirectory() as folder:
    home = Path(folder).resolve()
    bundle = home / "CounterHost.app"
    contents = bundle / "Contents"
    for directory in ("MacOS", "Resources", "Frameworks"):
        (contents / directory).mkdir(parents=True)
    (contents / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleExecutable": "Host", "CFBundleIdentifier": "dev.mini-nsh.embedded-test",
        "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
        "LSMinimumSystemVersion": "14.0", "LSBackgroundOnly": True,
    }))
    library = contents / "Frameworks/libmini_nsh.dylib"
    shutil.copy(prefix / "lib" / library.name, library)
    run(prefix / "bin/mini-nsh-zig", "--compile", repo / "examples/Counter.tsx",
        "-o", contents / "Resources/Counter.nshbc")
    run("xcrun", "clang", "-fobjc-arc", "-fblocks", "-mmacosx-version-min=14.0", "-framework", "AppKit",
        "-I", prefix / "include", repo / "tests/macos/embed/Counter.m", "-L", prefix / "lib", "-lmini_nsh",
        "-Wl,-rpath,@executable_path/../Frameworks", "-o", contents / "MacOS/Host")
    for path in (library, bundle):
        run("codesign", "--force", "--sign", "-", path)
    moved = bundle.rename(home / "移动 空間.app")
    run("codesign", "--verify", "--deep", "--strict", moved)
    run(moved / "Contents/MacOS/Host", cwd=home, env=dict(os.environ, HOME=str(home)))
