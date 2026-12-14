"""Exercise the installed CLI outside the checkout. Never show a window."""
import json
import os
import plistlib
import re
import shutil
from pathlib import Path
import subprocess
import tempfile

bin = Path(os.environ.get("MINI_NSH_BIN", "zig-out/bin/nz")).resolve()


def minimum(path):
    commands = subprocess.check_output(["/usr/bin/otool", "-l", path], text=True)
    return re.search(r"\bminos\s+([0-9.]+)", commands)[1]


def cli(*args, cwd=None, fail=False, env=None):
    run = subprocess.run([bin, *args], cwd=cwd, capture_output=True, text=True, timeout=90, env=env)
    assert (run.returncode != 0) == fail, (args, run.stdout, run.stderr)
    return run


with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp).resolve()
    version = re.search(r'\.version = "([^"]+)"', (Path(__file__).resolve().parents[1] / "build.zig.zon").read_text())[1]
    for flag in ("--version", "-V"):
        result = cli(flag, cwd=base)
        assert result.stdout == f"nz {version}\n" and not result.stderr
    for cmd in ("", "init", "dev", "run", "check", "types", "build", "package"):
        help_text = cli(*([cmd] if cmd else []), "--help", cwd=base).stderr
        assert help_text.startswith("nz ") and "mini-nsh-zig" not in help_text, help_text
    assert not list(base.iterdir())

    root = base / "Project 桜"
    cli("init", root, "--name", "Hello 桜")
    config = root / "nsh.json"
    manifest = json.loads(config.read_text())
    assert manifest["id"] == "com.example.hello"
    src = root / "App.tsx"
    original = src.read_text()
    src.write_text("// app\n" + original)
    cli("init", "--name", "Keep my files", cwd=root)
    assert src.read_text().startswith("// app") and json.loads(config.read_text()) == manifest
    cli("check", cwd=root)
    assert (root / ".nsh/tsc.tsbuildinfo").is_file()
    nested = root / "src" / "Main.tsx"
    nested.parent.mkdir()
    src.rename(nested)
    manifest["entry"] = "src/Main.tsx"
    manifest["fileTypes"] = [
        {"name": "Notes", "extensions": ["MD", "md", "note"], "role": "editor", "mimeTypes": ["text/plain"]},
        {"name": "Movie", "contentTypes": ["public.movie"]},
        {"name": "Invalid", "extensions": [".bad"]},
        {"name": "Invalid", "extensions": ["txt"], "role": "other"},
        {"name": "Missing", "mimeTypes": ["text/plain"]},
    ]
    config.write_text("\ufeff" + json.dumps(manifest))
    report = json.loads(cli("check", nested, "--format", "json").stdout)
    assert report["ok"] and Path(report["root"]) == root
    assert not (nested.parent / ".nsh").exists()
    config.write_text(json.dumps(dict(manifest, entry="../escape.tsx")))
    assert "InvalidProjectPath" in cli("check", root, fail=True).stderr
    config.write_text(json.dumps(manifest))

    cli("run", "--target", "macos", "--headless", root, "--press", "Tap", "--expect-text", "1")
    cli("dev", nested, "--headless", "--expect-text", "0")
    cli("run", "--headless", "--target", "ios", cwd=root, fail=True)
    value = root / "value.ts"
    value.write_text('export const label = "old";')
    nested.write_text('''import {mount, appInfo, Text} from "nsh";
import {label} from "../value";
mount(() => <Text>{label + ":" + appInfo().name + ":" + appInfo().development}</Text>);''')
    cli("run", "--headless", "--release", "--expect-text", "old:Hello 桜:false", cwd=root)
    # Drive an actual threaded watch through failure and recovery.
    steps = [{"showing": "old:Hello 桜:true"}, {"showing": "old:Hello 桜:true", "overlay": True},
             {"showing": "new:Hello 桜:true", "replaced": True}]
    with subprocess.Popen([bin, "dev", "--headless", nested, "--watch-editor", json.dumps(steps)],
                          stderr=subprocess.PIPE, text=True) as child:
        log = []
        for line in child.stderr:
            log.append(line)
            if "watch_editor=1 " in line:
                value.write_text("export const label = ;")
            if "watch_editor=2 " in line:
                value.write_text('export const label = "new";')
        assert child.wait(timeout=15) == 0 and "watch_editor=3 generation=1" in "".join(log), log

    cli("build", "--release", nested, "--trace")
    archive = root / ".nsh/out/App.nshbc"
    previous = archive.read_bytes()
    assert previous.startswith(b"NSHB")
    value.write_text("export const other = 3;")
    assert "InvalidImports" in cli("build", root, fail=True).stderr
    assert archive.read_bytes() == previous
    cli("run", archive, "--headless", "--expect-text", "new:Hello 桜:false")
    value.write_text('export const label = "new";')
    cli("build", "--out", base / "alt.nshbc", cwd=root)
    cli("run", base / "alt.nshbc", "--headless", "--expect-text", "new:Hello 桜:true")

    cli("package", "--target", "macos", "--name", "Demo 桜", "--id", "com.example.demo",
        "--app-version", "1.2.3", "--build", "4", "-o", base / "out", root)
    bundle = base / "out/Demo 桜.app"
    assert "PathAlreadyExists" in cli("package", root, "-o", bundle, fail=True).stderr
    moved = bundle.rename(base / "moved.app")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", moved], check=True)
    info = plistlib.loads((moved / "Contents/Info.plist").read_bytes())
    assert info["LSMinimumSystemVersion"] == minimum(moved / "Contents/MacOS/mini-nsh-app") == "14.0"
    for invalid in ("13.6", "14.-1", "14..1", "14.1.0.0", "14.256"):
        config.write_text(json.dumps(dict(manifest, macos={"infoPlist": {"LSMinimumSystemVersion": invalid}})))
        assert "InvalidMacOSMinimum" in cli("package", root, "-o", bundle, fail=True).stderr
        assert not bundle.exists() and not list(bundle.parent.glob(".mini-*.app"))
    assert info["CFBundleDocumentTypes"] == [
        {"CFBundleTypeName": "Notes", "CFBundleTypeRole": "Editor", "CFBundleTypeExtensions": ["md", "note"],
         "CFBundleTypeMIMETypes": ["text/plain"], "LSHandlerRank": "Alternate"},
        {"CFBundleTypeName": "Movie", "CFBundleTypeRole": "Viewer", "LSItemContentTypes": ["public.movie"],
         "LSHandlerRank": "Alternate"},
    ]
    assert (info["CFBundleIdentifier"], info["CFBundleVersion"], info["CFBundleShortVersionString"]) == (
        "com.example.demo", "4", "1.2.3")
    shutil.rmtree(root)
    subprocess.run([moved / "Contents/MacOS/mini-nsh-app", "--headless", "--expect-text", "new:Demo 桜:false"],
                   check=True, timeout=15, cwd=base)

# Keep the reference checkout read-only, including its generated editor files.
if "NSH_ROOT" in os.environ:
    source = Path(os.environ["NSH_ROOT"]).resolve() / "examples/keyboard-capture"
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        project = base / "project"
        shutil.copytree(source, project, ignore=shutil.ignore_patterns(".nsh", ".git"))
        cli("check", project)
        cli("run", project, "--headless", "--press", "Count: 0", "--expect-text", "Count: 1")
        cli("dev", "--headless", "--expect-text", "Keyboard capture", cwd=project)
        cli("build", project, "--release")
        cli("run", project / ".nsh/out/App.nshbc", "--headless", "--expect-text", "Count: 0")
        cli("package", project, "--target", "macos")
        moved = (project / ".nsh/out/Keyboard Capture.app").rename(base / "Moved.app")
        shutil.rmtree(project)
        subprocess.run([moved / "Contents/MacOS/mini-nsh-app", "--headless", "--expect-text", "Keyboard capture"],
                       check=True, timeout=15, cwd=base)

with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp).resolve()
    root = base / "Zig 桜"
    cli("init", "--template", "zig", root)
    cli("init", "--template", "zig", root, fail=True)
    native = root / "native.zig"
    ts = root / ".nsh/types/nsh/native.d.ts"
    assert "increment(arg0: number): number" in ts.read_text()
    stamp = ts.stat().st_mtime_ns
    # A plain init must preserve existing signatures without executing Zig.
    cli("init", root, env={**os.environ, "NSH_ZIG": "/usr/bin/false"})
    assert "increment(arg0: number): number" in ts.read_text()
    cli("check", root)
    assert stamp == ts.stat().st_mtime_ns
    assert "[zig] hit" in cli("run", root, "--trace", "--headless", "--press", "Tap", "--expect-text", "1").stderr
    original = native.read_text()
    native.write_text(original.replace("value + 1", "value + 2"))
    assert "[zig] built" in cli("dev", root, "--trace", "--headless", "--press", "Tap", "--expect-text", "2").stderr
    app = root / "App.tsx"
    starter = app.read_text()
    app.write_text('import {increment} from "app/native"; import {Text,mount} from "nsh";\n'
                   'mount(() => <Text>{"step " + increment(0)}</Text>);')
    # Recovery must prepare a new image without unloading the live dylib.
    with subprocess.Popen([bin, "dev", root, "--headless", "--watch-editor", '[{"showing":"step 1"}]'],
                          stderr=subprocess.PIPE, text=True) as child:
        log = []
        failed = False
        for line in child.stderr:
            log.append(line)
            if "[dev] watching" in line and not failed:
                native.write_text("invalid zig")
            if "Keeping the current UI" in line:
                failed = True
                native.write_text(original)
        assert child.wait(timeout=15) == 0 and failed, log
        assert "".join(log).count("[dev] restarting") == 1, log
        assert not list((root / ".nsh").glob("dev-*.nshbc"))
    app.write_text(starter.replace("update(increment)", 'set(increment("bad"))'))
    result = cli("check", root, "--format", "json", fail=True)
    assert "TS2345" in result.stdout, result.stdout
    native.write_text(original.replace("pub fn increment", """
        pub fn echo(input: []const u8) []const u8 { return input; }
        pub fn negate(input: bool) bool { return !input; }
        pub fn nothing() void {}
        pub fn increment"""))
    app.write_text('''import {mount, Text} from "nsh";
import {echo, negate, nothing, increment} from "app/native";
nothing();
mount(() => <Text>{echo("Zig 桜") + ":" + negate(false) + ":" + increment(41)}</Text>);''')
    cli("check", root)
    cli("run", root, "--headless", "--expect-text", "Zig 桜:true:42")
    cli("build", root, "--release")
    detached = (root / ".nsh/out").rename(base / "relocated")
    config = root / "nsh.json"
    manifest = json.loads(config.read_text())
    manifest["macos"] = {"infoPlist": {"LSMinimumSystemVersion": "14.2.1"}}
    config.write_text(json.dumps(manifest))
    packaged = base / "Zig.app"
    assert "[zig] built" in cli("package", root, "--trace", "-o", packaged).stderr
    adapter = packaged / "Contents/Frameworks/adapter-0.dylib"
    assert minimum(adapter) == plistlib.loads((packaged / "Contents/Info.plist").read_bytes())["LSMinimumSystemVersion"] == "14.2.1"
    # Prebuilt modules cannot be retargeted. Reject a conflicting promise,
    # otherwise derive the effective minimum from the actual staged code.
    shutil.copyfile(adapter, root / "prebuilt.dylib")
    manifest["zig"] = "prebuilt.dylib"
    manifest["macos"]["infoPlist"]["LSMinimumSystemVersion"] = "14.0"
    config.write_text(json.dumps(manifest))
    output = base / "Prebuilt.app"
    assert "MacOSMinimumTooLow" in cli("package", root, "-o", output, fail=True).stderr
    del manifest["macos"]
    config.write_text(json.dumps(manifest))
    cli("package", root, "-o", output)
    assert plistlib.loads((output / "Contents/Info.plist").read_bytes())["LSMinimumSystemVersion"] == "14.2.1"
    manifest["zig"] = "native.zig"
    config.write_text(json.dumps(manifest))
    native.write_text("not valid zig")
    assert "ZigExtensionBuildFailed" in cli("build", root, fail=True).stderr
    config.write_text('{"zig":"../escape.zig"}')
    assert "InvalidProjectPath" in cli("run", root, "--headless", fail=True).stderr
    shutil.rmtree(root)
    cli("run", detached / "App.nshbc", "--headless", "--expect-text", "Zig 桜:true:42")
    cli("--bytecode", detached / "App.nshbc", "--headless", fail=True)
    lib, = (detached / ".nsh-libs").glob("*.dylib")
    lib.write_bytes(b"wrong library")
    assert "NativeLibraryChanged" in cli("run", detached / "App.nshbc", "--headless", fail=True).stderr
    moved = (base / "Zig.app").rename(base / "Zig moved.app")
    assert (moved / "Contents/Frameworks/adapter-0.dylib").is_file()
    subprocess.run([moved / "Contents/MacOS/mini-nsh-app", "--headless", "--expect-text", "Zig 桜:true:42"],
                   check=True, timeout=15, cwd=base)

# Path-form build.zig projects use the same SDK and their own build graph.
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve() / "workspace"
    cli("init", root, "--template", "zig")
    shutil.copyfile(Path(__file__).resolve().parents[1] / "tests/native/zig/build.zig", root / "build.zig")
    (root / "nsh.json").write_text(json.dumps({"zig": [{"path": ".", "library": "libsample.dylib"}]}))
    cli("run", root, "--headless", "--press", "Tap", "--expect-text", "1")
    (root / "nsh.json").write_text('{"zig":"."}')
    cli("check", root)

# Existing NSH adapters export module bodies. A bridge is loaded by the
# adapter and supplies no JS module or independent declaration of its own.
if os.environ.get("NSH_ZIG_PLUGIN") and (os.environ.get("SAKURA_LIBRARY") or os.environ.get("SAKURA_PLUGIN")):
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp).resolve()
        root = base / "Bridge"
        root.mkdir()
        shutil.copyfile(os.environ["NSH_ZIG_PLUGIN"], root / "adapter.dylib")
        shutil.copyfile(os.getenv("SAKURA_LIBRARY", "../sakura/native-zig/zig-out/lib/libsakura_native.dylib"),
                        root / "module.dylib")
        (root / "nsh.json").write_text(json.dumps({
            "name": "Bridge", "id": "com.example.isolated-bridge",
            "zig": ["adapter.dylib", {"path": "module.dylib", "kind": "bridge"}],
        }))
        (root / "App.tsx").write_text('''import { Zig } from "nsh-zig";
import { mount, Text } from "nsh";
const info = Zig.load();
Zig.unload();
mount(() => <Text>{info.mode + ":" + info.loaded + ":" + info.abiVersion + ":" + info.path?.split("/").at(-2)}</Text>);
''')
        cli("check", root)
        opts = ("--headless", "--data-dir", tmp, "--expect-text")
        cli("run", root, *opts, "dynamic:true:1:Bridge")
        cli("build", root, "--release", "-o", base / "detached")
        cli("package", root, "-o", base / "Bridge.app")
        shutil.rmtree(root)
        cli("run", base / "detached/App.nshbc", *opts, "dynamic:true:1:.nsh-libs")
        subprocess.run([base / "Bridge.app/Contents/MacOS/mini-nsh-app", *opts, "dynamic:true:1:Frameworks"],
                       check=True, timeout=15, cwd=base)
