"""Exercise a real AppKit component without a visible window or OS input."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from test_bundles import relocate

repo = Path(__file__).resolve().parents[1]
app = repo / "zig-out/bin/mini-nsh-zig"
fixture = repo / "tests/native/components"
queries = [
    "--expect-native-props", 'badge {"name":"app.badge","props":{"level":2,"title":"桜","meta":{"active":true}}}',
    "--native-event", 'badge inspect "injected"', "--expect-text", "injected",
    "--native-event", 'badge ignored null', "--expect-text", "injected",
    "--press-id", "clear",
    "--expect-native-props", 'badge {"name":"app.badge","props":{"title":null,"level":2.0,"meta":{"active":true}}}',
    "--press-id", "remove",
    "--expect-native-props", 'badge {"name":"app.badge","props":{"meta":{"active":true},"level":9}}',
    "--press-id", "toggle", "--expect-native-props", "badge null",
    "--press-id", "toggle",
    "--expect-native-props", 'badge {"name":"app.badge","props":{"meta":{"active":true},"level":9}}',
]
steps = [
    "--expect-frame", "badge 0 0 84 36",
    "--press-id", "inspect", "--expect-text", "試/桜/84x36/1/2/1-0",
    "--press-id", "clear", "--press-id", "inspect", "--expect-text", "試/null/84x36/1/2/1-0",
    "--press-id", "remove", "--expect-frame", "badge 0 0 84 48",
    "--press-id", "inspect", "--expect-text", "試/missing/84x48/1/9/1-0",
    "--press-id", "toggle", "--expect-text", "試/missing/84x48/1/9/1-0",
    "--press-id", "check", "--expect-text", "released",
    "--press-id", "toggle", "--expect-text", "released",
    "--press-id", "inspect", "--expect-text", "試/missing/84x48/1/9/2-1",
    "--press-id", "worker", "--await-text", "3000 worker done",
    "--expect-frame", "badge 0 0 84 56",
]

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp).resolve()
    project = root / "src"
    project.mkdir()
    entry = project / "App.tsx"
    shutil.copyfile(fixture / "App.tsx", entry)
    (project / "nsh.json").write_text(json.dumps({"id": "org.example.badge", "name": "Badge"}))
    plugin = root / "Badge.dylib"
    archive = root / "Badge.nshbc"
    bundle = root / "Badge.app"
    subprocess.run(["clang", "-dynamiclib", "-fobjc-arc", "-framework", "AppKit",
                    fixture / "Badge.m", "-o", plugin], check=True, timeout=60)
    subprocess.run([app, "check", project, "--", "--skipLibCheck", "false"], check=True, timeout=30)
    # Pure headless runs have no registered view or AppKit surface.
    subprocess.run([app, "--headless", "--tsx", entry, *queries], check=True, timeout=30)
    for option, value, expected in [
        ("--expect-native-props", "check null", "NotNativeComponent"),
        ("--native-event", "check inspect null", "NotNativeComponent"),
        ("--native-event", "empty change null", "NoNativeListener"),
        ("--native-event", "missing change null", "TestTargetMissing"),
        ("--expect-native-props", 'badge {"name":"app.badge","props":{}}', "NativePropsMismatch"),
    ]:
        result = subprocess.run([app, "--headless", "--tsx", entry, option, value],
                                capture_output=True, text=True, timeout=30)
        if result.returncode <= 0 or expected not in result.stderr:
            raise RuntimeError(result.stderr)
    command = [app, "--native", plugin, "--headless", "--smoke-test"]
    subprocess.run([*command, "--tsx", entry, *steps], check=True, timeout=30)
    subprocess.run([app, "--native", plugin, "--compile", entry, "-o", archive], check=True, timeout=30)
    subprocess.run([sys.executable, repo / "scripts/package_macos.py", entry, "--native", plugin,
                    "-o", bundle], check=True, timeout=60)
    shutil.rmtree(project)
    subprocess.run([app, "--headless", "--bytecode", archive, *queries], check=True, timeout=30)
    subprocess.run([*command, "--bytecode", archive, *queries], check=True, timeout=30)
    subprocess.run([*command, "--bytecode", archive, *steps], check=True, timeout=30)
    if os.environ.get("NSH_ROOT"):
        entry = Path(os.environ["NSH_ROOT"]).resolve() / "examples/embedded/App.tsx"
        upstream = root / "Embedded.nshbc"
        subprocess.run([app, "--compile", entry, "-o", upstream], check=True, timeout=30)
        for mode, source in [("--tsx", entry), ("--bytecode", upstream)]:
            result = subprocess.run([
                *command, mode, source, "--host-params", '{"user":"Ada"}',
                "--host-handlers", '{"time":{"time":"09:30"}}',
                "--expect-text", "Hello, Ada", "--expect-frame", 'text:"Hello, Ada" 20 20 520 26~3',
                "--expect-text", "JS saw 1 taps",
                "--expect-host-posts", '[{"name":"tapped","data":{"count":1}}]',
                "--expect-text", "No message from the host yet",
                "--host-event", 'message {"text":"Your order filled"}', "--expect-text", "Your order filled",
                "--press", "Ask the host for the time", "--expect-text", "The host says it is 09:30",
                "--expect-host-calls", '[{"name":"time","data":null}]',
            ], capture_output=True, text=True, timeout=30)
            messages = [s for s in result.stderr.splitlines() if s.startswith("[embedded]")]
            expected = ["[embedded] " + s for s in ("text=Tap the native badge", "color=#8250df",
                                                    "pulse", "text=Tapped 1×", "color=#0969da")]
            if result.returncode or sorted(messages) != sorted(expected):
                raise RuntimeError(result.stderr)
            print("Upstream embedded badge and host channel passed", mode)
    plugin.unlink()
    relocate(bundle, root)(*steps)
