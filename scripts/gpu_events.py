"""Exercise real NSH render-thread events without showing a window."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path)
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
app = [args.bin.resolve(), "--native", args.plugin.resolve(strict=True)]

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    project = root / "src"
    project.mkdir()
    entry = project / "App.tsx"
    archive = root / "events.nshbc"
    shutil.copy(repo / "tests/native/gpu-events/App.tsx", entry)
    animation = project / "Animated.tsx"
    animated_bc = root / "animated.nshbc"
    shutil.copy(repo / "tests/native/gpu-events/Animated.tsx", animation)
    shutil.copy(args.plugin.with_suffix(".d.ts"), project)
    subprocess.run([app[0], "check", project, "--", "--skipLibCheck", "false"], check=True, timeout=30)
    subprocess.run([*app, "--compile", entry, "-o", archive], check=True, timeout=30)
    subprocess.run([*app, "--compile", animation, "-o", animated_bc], check=True, timeout=30)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        run = [*app, "--headless", "--smoke-test", mode, source]
        subprocess.run([*run, "--next-frame", "--expect-text", "Events 桜1/1",
                        "--next-frame", "--expect-text", "Events 桜1/1",
                        "--press-id", "change", "--next-frame", "--expect-absent", "Layer",
                        "--expect-text", "Events 桜1/1桜2/2", "--press-id", "restore",
                        "--next-frame", "--expect-text", "Events 桜1/1桜2/2桜3/3"],
                       check=True, timeout=30)
        failed = subprocess.run([*run, "--host-params", '{"fail":true}', "--next-frame"],
                                capture_output=True, text=True, timeout=30)
        if failed.returncode <= 0 or "meter callback failed" not in failed.stderr or "JsCallbackFailed" not in failed.stderr:
            raise RuntimeError(failed.stderr)
        # Watch the renderer rather than reading the value back from JS.
        # The midpoint must arrive without another JSON property update.
        animated = animation if mode == "--tsx" else animated_bc
        trace = subprocess.run([*app, "--headless", "--smoke-test", mode, animated, "--trace",
                                "--next-frame", "--expect-text", "Value 17",
                                "--press-id", "play", "--advance-ms", "83", "--next-frame", "--expect-text", "Value 67",
                                "--press-id", "meter", "--next-frame", "--expect-text", "Value 10",
                                "--advance-ms", "100", "--next-frame", "--expect-text", "Value 10",
                                "--press-id", "meter", "--next-frame", "--expect-text", "Value 117"],
                               capture_output=True, text=True, timeout=30)
        updates = [s for s in trace.stderr.splitlines() if "gpu_set=" in s]
        samples = [s for s in updates if "kind=3 " in s]
        if (trace.returncode or sum("kind=4 " in s for s in updates) != 2
                or sum("kind=2 " in s for s in updates) != 1
                or len(samples) < 3 or any("bytes=8" not in s for s in samples)):
            raise RuntimeError(trace.stderr)
        if mode == "--tsx":
            shutil.rmtree(project)
