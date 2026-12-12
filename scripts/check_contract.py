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
check("tests/compat", "--", "--skipLibCheck", "false", "--lib", "ES2022,ESNext.Disposable")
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

# A new standalone app has neither repository declarations nor node_modules.
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / "App.tsx").write_text("""
import { Text, View, mount } from "nsh";
import type { JSX } from "nsh/jsx-runtime";
const page: JSX.Element = <View><Text>hello</Text></View>;
console.log(page);
mount(() => page);
// @ts-expect-error no browser DOM in a native project
document.title = "native";
// @ts-expect-error JSX tag properties are checked against the native component
const wrong = <View onChange={() => {}} />;
""")
    (root / "Types.test.tsx").write_bytes(Path("tests/compat/Types.test.tsx").read_bytes())
    check(root)
    config = root / "tsconfig.json"
    base = root / ".nsh/tsconfig.json"
    assert "ESNext.Disposable" in json.loads(base.read_text())["compilerOptions"]["lib"]
    module = root / ".nsh/types/nsh/index.d.ts"
    assert json.loads(config.read_text())["extends"] == "./.nsh/tsconfig.json"
    assert json.loads(base.read_text())["compilerOptions"]["jsxImportSource"] == "nsh"
    declared = Path("types/nsh.d.ts").read_bytes()
    assert module.read_bytes() == declared
    files = [config, base, *module.parent.glob("*.d.ts")]
    times = [f.stat().st_mtime_ns for f in files]
    subprocess.run([app, "types"], cwd=root, check=True,
                   env=dict(os.environ, NSH_TSC="/missing"))
    assert times == [f.stat().st_mtime_ns for f in files]
    custom = "// user's settings\n" + config.read_text()
    config.write_text(custom)
    module.write_text("stale")
    check(root)
    assert config.read_text() == custom and module.read_bytes() == declared

# Explicit opt-in because this test downloads two fresh platform packages.
if os.environ.get("MINI_NSH_TEST_INSTALL") == "1":
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "App.tsx").write_text('import { Text } from "nsh"; const page = <Text>ok</Text>;')
        cache = root / "cache"
        env = dict(os.environ, MINI_NSH_CACHE=str(cache))
        env.pop("NSH_TSC", None)
        argv = [app, "check", root, "--format", "json"]
        jobs = [subprocess.Popen(argv, env=env, stdout=subprocess.PIPE) for _ in range(2)]
        reports = [json.loads(job.communicate(timeout=150)[0]) for job in jobs]
        assert all(r["ok"] for r in reports), [r["diagnostics"][:1] for r in reports]
        assert all(job.returncode == 0 for job in jobs)
        packages = list((cache / ".mini-nsh-zig").iterdir())
        assert len(packages) == 1 and (packages[0] / "lib/tsc").is_file()
        # Force a failing proxy for curl. A cached check must not need the network.
        check(root, env=dict(env, https_proxy="http://127.0.0.1:1", no_proxy="", NO_PROXY=""))
