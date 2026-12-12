"""CLI contracts. Every invocation exits before platform initialization."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

app = Path(os.environ.get("MINI_NSH_BIN", "zig-out/bin/mini-nsh-zig")).resolve()


def check(directory, *options, ok=True, env=None):
    result = subprocess.run([app, "check", directory, "--format", "json", *options],
                            text=True, stdout=subprocess.PIPE, env=env)
    report = json.loads(result.stdout)
    assert result.returncode == (0 if ok else 1), report
    assert report["version"] == 1 and report["ok"] == ok, report
    assert report["root"] == str(Path(directory).resolve()), report
    assert report["errors"] + report["warnings"] == len(report["diagnostics"])
    return report["diagnostics"]


check("examples")
check("tests/compat", "--", "--skipLibCheck", "false")
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / "tsconfig.json").write_text('{"compilerOptions":{"strict":true}}')
    src = root / "App (copy).tsx"
    src.write_text('const bad: number = "string";\n')
    error, = check(root, ok=False)
    assert (error["code"], error["file"], error["line"], error["column"]) == (
        "TS2322", src.name, 1, 7), error
    assert not src.with_suffix(".js").exists()
    # Explicit --tsc wins over NSH_TSC, and paths are relative to the caller.
    env = dict(os.environ, NSH_TSC=str(root / "missing"))
    assert check(root, env=env, ok=False)[0]["code"] == "nsh-error"
    fake = root / "mock tsc"
    fake.write_text("""#!/bin/sh
echo "file (1).tsx(2,3): error TS1234: first"
echo "  second"
echo "error TS5058: project"
exit 2
""")
    fake.chmod(0o700)
    first, second = check(root, "--tsc", os.path.relpath(fake), env=env, ok=False)
    assert first["message"] == "first\n  second" and first["file"] == "file (1).tsx"
    assert second["code"] == "TS5058" and "file" not in second
    assert check(root, env=dict(os.environ, NSH_TSC=str(fake)), ok=False) == [first, second]
    fake.write_text("#!/bin/sh\necho failed >&2\nexit 1\n")
    assert check(root, "--tsc", fake, ok=False)[0]["code"] == "tsc"
