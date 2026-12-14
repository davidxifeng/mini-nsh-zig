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

# The project manifest selects the palette used for type checking.
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    manifest = root / "nsh.json"
    manifest.write_text('{"theme":"assets/custom.json"}')
    theme = root / "assets/custom.json"
    theme.parent.mkdir()
    palette = {"theme": {"gap": "1rem", "font-ui": "System", "link": "var(--accent)", 'a"b': "#fff"},
               "light": {"hint": "#f00"}, "dark": {"accent": "#ccc"}}
    theme.write_text(json.dumps({"cssVars": palette}))
    (root / "App.tsx").write_text("""
import { token } from "nsh";
const space: number = token("gap");
const color: string = token("link");
const face: string = token("font-ui");
const builtin: string = token("muted-foreground");
const quoted: string = token('a"b');
const hint: string | undefined = token("hint");
// @ts-expect-error only available in light mode
const both: string = token("hint");
// @ts-expect-error no token with this name
token("misspelled");
// @ts-expect-error rem lengths are points
const invalid: string = token("gap");
""")
    check(root)
    generated = root / ".nsh/types/nsh/tokens.d.ts"
    original = generated.read_bytes()
    palette["theme"]["gap"] = "var(--gap)"
    theme.write_text(json.dumps({"cssVars": palette}))
    assert check(root, ok=False)[0]["code"] == "nsh-error"
    assert generated.read_bytes() == original
    # Inline palettes in upstream's base/nsh.json share declarations,
    # diagnostics and the detached archive format with file palettes.
    manifest.write_text(json.dumps({"theme": {"cssVars": {"theme": {"gap": "var(--gap)"}}}}))
    assert check(root, ok=False)[0]["code"] == "nsh-error"
    assert generated.read_bytes() == original
    palette["theme"]["gap"] = "1rem"
    manifest.write_text(json.dumps({"theme": {"cssVars": palette}, "appearance": "dark"}))
    theme.unlink()
    check(root)
    assert generated.read_bytes() == original
    manifest.unlink()
    (root / "App.tsx").write_text('import { token } from "nsh"; token("gap");')
    assert check(root, ok=False)[0]["code"] == "TS2345"
    assert '"gap"' not in generated.read_text()


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    src = root / "App.tsx"
    src.write_text('import {t} from "nsh/i18n"; t("any");')
    check(root)
    folder = root / "locales"
    folder.mkdir()
    (folder / "en.json").write_text(json.dumps({"simple": "Hello", 'x"y': "Hello %{name}"}))
    (folder / "de.json").write_text(json.dumps({'x"y': "%{name} %{line-no} %{locale}"}))
    src.write_text("""import { t, TranslationKey } from "nsh/i18n";
const simple: TranslationKey = "simple";
t('x"y', { name: "Ada", "line-no": 1, locale: "es" });
// @ts-expect-error parameters are required across languages
t('x"y', { name: "Ada" });
// @ts-expect-error not a translation key
const missing: TranslationKey = "any";
""")
    check(root)
    (folder / "en.json").unlink()
    assert check(root, ok=False)[0]["code"] == "TS2322"
    (folder / "de.json").unlink()
    src.write_text('import {t} from "nsh/i18n"; t("any");')
    check(root)
    assert "interface Translations" not in (root / ".nsh/types/nsh/translations.d.ts").read_text()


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

# A local package and a separately authorized sibling share the loader's
# export names. Never make a missing package root or a wildcard into a path.
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp) / "app"
    local, sibling = root / "ext", root.parent / "other lib"
    local.mkdir(parents=True)
    sibling.mkdir()
    (root / "nsh.json").write_text(json.dumps({"dependencies": {
        "local": {"path": "ext"}, "@org/ui": {"path": "../other lib"}}}))
    (local / "nsh.json").write_text(json.dumps({"exports": {
        "local/text": "label.ts", "local/*": "label.ts", "foreign/component": "label.ts"}}))
    (local / "label.ts").write_text('export const label = "value";')
    (sibling / "nsh.json").write_text(json.dumps({"exports": {"@org/ui/card": "card.tsx"}}))
    (sibling / "card.tsx").write_text('import {Text} from "nsh"; export default (s: string) => <Text>{s}</Text>;')
    (root / "App.tsx").write_text('''
import { label } from "local/text";
import card from "@org/ui/card";
card(label);
// @ts-expect-error exact dependency signatures flow through the generated paths
card(123);
''')
    config = root / ".nsh/tsconfig.json"
    flags = ["--dependency-root", sibling]
    check(root, *flags)
    paths = json.loads(config.read_text())["compilerOptions"]["paths"]
    assert set(paths) == {"nsh", "nsh/jsx-runtime", "local/text", "@org/ui/card"}
    assert check(root, ok=False)[0]["code"] == "TS2307"
    assert "@org/ui/card" not in json.loads(config.read_text())["compilerOptions"]["paths"]
    subprocess.run([app, "types", root, *flags], check=True)
    assert json.loads(config.read_text())["compilerOptions"]["paths"] == paths
