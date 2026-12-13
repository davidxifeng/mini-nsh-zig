"""Check GPU adapter traffic on steady frames, changes, unmount and surface shutdown."""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile

import shader_probe

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--bin", type=Path, default=root / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
fixtures = root / "tests/native"
with tempfile.TemporaryDirectory() as temp:
    plugin = Path(temp) / "Probe.dylib"
    # A component provider supplies the plugin entry alongside the GPU API.
    subprocess.run(["clang", "-dynamiclib", "-fobjc-arc", "-framework", "AppKit",
                    fixtures / "components/Badge.m", fixtures / "gpu_mount.c", "-o", plugin], check=True)
    source = fixtures / "GpuMount.tsx"
    archive = Path(temp) / "mount.nshbc"
    app = [args.bin, "--native", plugin]
    subprocess.run([*app, "--compile", source, "-o", archive], check=True, timeout=30)
    for mode, entry in [("--tsx", source), ("--bytecode", archive)]:
        steps = ["--next-frame"] * 100
        for action in ("swap", "resize", "hide", "resize", "toggle", "toggle"):
            steps += ["--press-id", action, "--next-frame", "--next-frame"]
        result = subprocess.run([*app, "--headless", "--smoke-test", mode, entry, *steps],
                                timeout=30, text=True, stderr=subprocess.PIPE)
        match = re.findall(r"mounts=(\d+) props=(\d+) removes=(\d+) resizes=(\d+) hidden=(\d+) ticks=(\d+)", result.stderr)
        assert result.returncode == 0 and len(match) == 1, result.stderr
        counts = tuple(map(int, match[0]))
        print(mode, counts, flush=True)
        assert counts[:5] == (2, 3, 2, 5, 1) and counts[5] >= 110, counts

    app = [args.bin, "--native", shader_probe.build(temp)]
    source = fixtures / "ShaderRefusal.tsx"
    archive = Path(temp) / "shader.nshbc"
    subprocess.run([*app, "--compile", source, "-o", archive], check=True, timeout=30)
    for mode, entry in [("--tsx", source), ("--bytecode", archive)]:
        status = "idle / Shader pipeline refused"
        subprocess.run([*app, "--headless", "--smoke-test", mode, entry, "--next-frame",
                        "--expect-text", status, "--press-id", "change", "--next-frame", "--expect-text", status,
                        "--press-id", "replace", "--next-frame", "--expect-text", status + " / ready",
                        "--press-id", "change", "--next-frame", "--expect-text", status + " / ready",
                        "--expect-absent", "ready / ready", "--expect-absent", "refused / Shader"],
                       check=True, timeout=30)
