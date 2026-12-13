"""Read-only probes against the three macOS applications in sibling checkouts.

Use --entries for an additional strict check of the real App.tsx graphs.
Only the isolated fixtures run, never application startup or external services.
"""
import argparse
import hashlib
import json
import re
import sys
import traceback
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import wave

from archive_checks import verify_archive

repo = Path(__file__).resolve().parents[1]
projects = ("sakura", "livliv-nsh", "mymd")
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--project", choices=projects)
parser.add_argument("--no-workflows", action="store_true", help="only run the explicitly selected static checks")
parser.add_argument("--types", type=Path, nargs=4, metavar=("MYMD", "BRIDGE", "SAKURA", "LIVLIV"),
                    help="check strict types and use these adapters for entries unless --native overrides them")
parser.add_argument("--json", type=Path, help="write all project results, including failures")
parser.add_argument("--apps", type=Path, default=repo.parent)
parser.add_argument("--syntax", action="store_true", help="check emitted JS of each application source with Node")
parser.add_argument("--entries", action="store_true")
parser.add_argument("--imports", action="store_true", help="require all named imports to link")
parser.add_argument("--native", type=Path, action="append", default=[], help="trusted entry plugin, repeatable")
parser.add_argument("--dependency-root", type=Path, action="append", default=[], help="entry package grant, repeatable")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
if (args.native or args.dependency_root) and not (args.entries or args.imports):
    parser.error("entry dependencies require --entries or --imports")
if args.no_workflows and not (args.syntax or args.entries or args.imports or args.types):
    parser.error("--no-workflows requires a static check")
apps = args.apps.resolve()
app = args.bin.resolve()


def run(*argv):
    subprocess.run([app, *argv], check=True, timeout=45)


def copy(root, project, *patterns):
    base = apps / project
    for pattern in patterns:
        matches = list(base.glob(pattern))
        assert matches, (project, pattern)
        for src in matches:
            out = root / src.relative_to(base)
            out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, out)


def probe(directory, name, source, steps, setup, verify=None):
    root = directory / name
    root.mkdir()
    setup(root)
    entry = root / "App.tsx"
    entry.write_text(source)
    archive = directory / f"{name}.nshbc"
    print(f"== {name} ==", flush=True)
    run("--headless", "--tsx", entry, *steps)
    run("--compile", entry, "-o", archive)
    verify_archive(root, archive.read_bytes())
    shutil.rmtree(root)
    run("--headless", "--bytecode", archive, *steps)
    if verify:
        verify(archive)


def preview_fixture(root):
    for name in ("previewModel", "articleModel", "previewImages"):
        copy(root, "mymd", f"src/ui/{name}.ts", f"src/ui/{name}.test.tsx")
        tests = root / f"src/ui/{name}.test.tsx"
        # Only redirect the test runner import. No changes to production code or assertions.
        tests.write_text(tests.read_text().replace('"nsh/test"', '"./probe"'))
    (root / "src/ui/probe.js").write_text("""
export let passed = 0;
export function test(name, run) {
  try { run(); ++passed; } catch (e) { throw Error(name + " " + e); }
}
export function expect(x) {
  return {
    toBe(y) { if (!Object.is(x,y)) throw Error(x + " expected " + y); },
    not: { toBe(y) { if (Object.is(x,y)) throw Error("unexpected " + y); } },
    toBeNull() { if (x !== null) throw Error("expected null, got " + x); },
    toEqual(y) { if (JSON.stringify(x) !== JSON.stringify(y)) throw Error(x + " expected " + y); },
    toBeGreaterThan(y) { if (!(x > y)) throw Error(x + " <= " + y); },
    toContain(y) { if (!x.includes(y)) throw Error(x + " missing " + y); }
  };
}
""")


def preview_scroll(archive):
    trace = subprocess.run([app, "--headless", "--trace", "--bytecode", archive,
                            "--viewport", "360x240", "--scroll-id", "preview 52000",
                            "--scroll-id", "preview 0"], check=True, text=True,
                           stderr=subprocess.PIPE, timeout=45).stderr
    events = [dict(field.split("=", 1) for field in line.split() if "=" in field)
              for line in trace.splitlines() if "trigger=scroll " in line]
    assert len(events) == 2, trace
    for e in events:
        assert e["outer_layout"] == "false" and e["binds"] == "3", e
        assert e["creates"] == e["deletes"] == e["markdown_bytes"] == "0", e
    print("mymd preview scroll replayed three cells each way without re-parsing", flush=True)


def resources(root):
    copy(root, "sakura", "theme.json")
    copy(root, "mymd", "src/ui/Icon.tsx", "assets/icons/*.svg", "assets/app-logos/thread.png")
    copy(root, "livliv-nsh", "src/kujiraPerformances.ts", "assets/voices/kujira_*.wav")


def pixels(archive):
    from PIL import Image
    shot = archive.with_suffix(".png")
    for toggle in (False, True):
        steps = ["--press-id", "toggle"] if toggle else []
        run("--headless", "--bytecode", archive, "--viewport", "260x180", *steps, "--screenshot", shot)
        with Image.open(shot) as png:
            image = png.convert("RGB")
            scale = image.width // 260
            r, g, b = image.getpixel((24 * scale, 24 * scale))
            assert (b > 180 and r < 90) if toggle else (r > 180 and b < 90), (r, g, b)
            logo = image.crop((0, 48 * scale, 64 * scale, 112 * scale))
            assert len(logo.getcolors(1000000)) > 40, "missing raster logo"


def markdown_pixels(archive):
    from PIL import Image
    shot = archive.with_suffix(".png")
    run("--headless", "--bytecode", archive, "--viewport", "120x100", "--screenshot", shot)
    with Image.open(shot) as png:
        scale = png.width // 120
        logo = png.convert("RGB").crop((0, 0, 64 * scale, 64 * scale))
        assert len(logo.getcolors(1000000)) > 40, "missing Markdown image"


def slider_pixels(archive):
    from PIL import Image
    shot = archive.with_suffix(".png")
    for fraction in (0.25, 0.75):
        run("--smoke-test", "--bytecode", archive, "--viewport", "260x100",
            "--slide", f"gain track {fraction} release", "--screenshot", shot)
        with Image.open(shot) as png:
            image = png.convert("RGBA")
            scale = image.width // 260
            x = int(200 * fraction)
            def sample(px, py):
                return image.getpixel((px * scale, py * scale))
            # The 14pt thumb extends beyond its rounded 6pt rail.
            assert sample(x, 7)[3] > 200 and sample(x, 16)[3] > 200
            assert sample(x - 12, 7)[3] == 0 and sample(x, 21)[3] == 0
            assert sample(20, 12) != sample(180, 12)


def icon_pixels(archive):
    from PIL import Image
    shot = archive.with_suffix(".png")
    for dark in (False, True):
        steps = ["--press-id", "dark"] if dark else []
        run("--headless", "--bytecode", archive, "--viewport", "260x180", *steps, "--screenshot", shot)
        with Image.open(shot) as png:
            side = 15 * (png.width // 260)
            icon = png.convert("RGB").crop((0, 0, side, side))
            low, high = icon.getextrema()[0]
            assert (high > 200 if dark else low < 65), (dark, low, high)


def stage_package(directory):
    # The extension's TSX exports have real imports of Shader and gpuView.
    # Verify the graph without substituting mock runtime implementations.
    root = directory / "stage"
    root.mkdir()
    copy(root, "livliv-nsh", "nsh.json", "theme.json", "ext/livliv-nsh-native/nsh.json",
         "ext/livliv-nsh-native/tsx/**/*.ts", "ext/livliv-nsh-native/tsx/**/*.tsx")
    entry = root / "App.tsx"
    entry.write_text('import "livliv-nsh-native/stage"; import "livliv-nsh-native/views";')
    archive = directory / "stage.nshbc"
    run("--compile", entry, "-o", archive)
    data = archive.read_bytes()
    assert data.startswith(b"NSHB\x03")
    end = 12 + struct.unpack_from("<I", data, 8)[0]
    modules = set()
    at = 12
    while at < end:
        n, size = struct.unpack_from("<II", data, at)
        at += 8
        modules.add(data[at:at+n].decode())
        at += n + size
    assert at == end
    for file in ("views.tsx", "stage.tsx", "stage/particles.wgsl.ts", "stage/director.ts",
                 "stage/glyphs.ts", "stage/overlay.tsx"):
        assert f"ext/livliv-nsh-native/tsx/{file}" in modules, file
    print("LivLiv stage and views packaged (compile only)", flush=True)


def syntax(name):
    # Parse only. No application module or native dependency is executed.
    # Keep the check separate from the full entry graph to show all failures.
    def check(path):
        lower = subprocess.run([app, "--tsx", path, "--dump-js"], capture_output=True, timeout=30)
        if lower.returncode:
            return lower.stderr
        parse = subprocess.run(["node", "--input-type=module", "--check"], input=lower.stderr,
                               capture_output=True, timeout=30)
        return parse.stderr if parse.returncode else None

    base = apps / name
    paths = [base / "App.tsx", *sorted(p for p in (base / "src").rglob("*")
             if p.suffix in (".ts", ".tsx") and not p.name.endswith((".test.ts", ".test.tsx", ".d.ts")))]
    failures = {}
    with ThreadPoolExecutor(max_workers=4) as pool:
        for path, error in zip(paths, pool.map(check, paths)):
            if error is not None:
                failures[str(path.relative_to(base))] = error.decode(errors="replace")[:800]
    print(f"{name} syntax {len(paths)-len(failures)}/{len(paths)}", flush=True)
    if failures:
        raise AssertionError(failures)
    return {"files": len(paths)}


def entry_check(name, directory, imports):
    command = [app]
    plugins = args.native
    if not plugins and args.types:
        plugins = args.types[:1] if name == "mymd" else args.types[1:]
    for plugin in plugins:
        command.extend(["--native", plugin.resolve(strict=True)])
    for root in args.dependency_root:
        command.extend(["--dependency-root", root.resolve(strict=True)])
    entry = apps / name / "App.tsx"
    if imports:
        result = subprocess.run([*command, "--check-imports", entry], capture_output=True, text=True, timeout=120)
        print(result.stderr, end="", flush=True)
        match = re.search(r"(\d+) modules?, 0 binding errors\b", result.stderr)
        if result.returncode or not match:
            raise AssertionError(result.stderr[:2000])
        return {"modules": int(match[1])}
    archive = directory / (name + ".nshbc")
    subprocess.run([*command, "--compile", entry, "-o", archive], check=True, timeout=120)
    return {"bytes": archive.stat().st_size}


def strict_types(name):
    result = subprocess.run([sys.executable, repo / "scripts/app_types.py", *args.types,
                             "--bin", app, "--apps", apps, "--project", name, "--details"],
                            stdout=subprocess.PIPE, text=True, timeout=120)
    print(result.stdout, end="", flush=True)
    if result.returncode:
        raise AssertionError(result.stdout[:2000] or f"type checker exited {result.returncode}")
    return {"summary": result.stdout.splitlines()[0]}


def sakura_workflows(directory):
    # The original duplex logger should flush only after its 250 ms debounce.
    # Its advertised home and data roots both point inside the temporary tree.
    logger = directory / "logger"
    logger.mkdir()
    copy(logger, "sakura", "src/services/duplexDebugLog.ts", "nsh.json", "theme.json")
    entry = logger / "App.tsx"
    entry.write_text("""
import { Text, mount } from "nsh";
import { logDuplexDebug, getDuplexDebugLogPath } from "./src/services/duplexDebugLog";
logDuplexDebug("TEST", "さくら", { count: 3 });
mount(() => <Text>{getDuplexDebugLogPath() ? "scheduled" : "memory"}</Text>);
""")
    run("--headless", "--tsx", entry, "--expect-text", "memory", "--advance-ms", "250", "--await-native", "5000")
    archive = directory / "logger.nshbc"
    run("--compile", entry, "-o", archive)
    for option, source in [("--tsx", entry), ("--bytecode", archive)]:
        home = directory / option[2:]
        home.mkdir()
        run("--headless", option, source, "--data-dir", home / "data", "--home-dir", home,
            "--expect-text", "scheduled", "--advance-ms", "250", "--await-native", "5000")
        assert "[TEST] さくら count=3" in (home / "Library/Logs/sakura-duplex.log").read_text()
        if source == entry:
            shutil.rmtree(logger)
    print("Sakura duplex log source and archive OK", flush=True)
    # Check the public editor types independently of the rest of Sakura's imports.
    script_types = directory / "script-types"
    copy(script_types, "sakura", "src/ui/ScriptEditor.tsx")
    run("check", script_types)
    probe(directory, "sakura-script-editor", r"""
import { mount, signal, Text, View } from "nsh";
import { ScriptEditor, type EditorRef } from "./src/ui/ScriptEditor";
import { getInlineCompletionItems } from "./src/services/voxloom/irodoriTags";
const script = signal("🍎\n"), enabled = signal(true), mode = signal(""), selected = signal("");
let editor!: EditorRef;
mount(() => <View>
  <ScriptEditor value={script()} testID="script" onChange={s => script.set(s)} editorRef={r => editor = r}
    supportsScopedTags={enabled()} supportsEventTags={enabled()} completionItems={[]}
    onSelectionTextChange={s => selected.set(s.text)}
    onQueryCompletions={q => {
      mode.set(q.mode + "/" + q.query);
      return getInlineCompletionItems(q.query,q.mode,enabled(),enabled());
    }}/>
  <Text>mode {mode()}</Text>
  <Text>selection {selected()}</Text>
  <View testID="switch" onPress={() => enabled.set(!enabled())}/>
  <View testID="undo" onPress={() => editor.run("undo")}/>
</View>);
""", [
      '--viewport', '410x360',
      '--editor', 'script {"select":[3,3]}',
      '--editor', 'script {"insert":"/"}',
      '--expect-text', 'mode slash/',
      '--editor', 'script {"insert":"breath"}',
      '--expect-text', 'mode slash/breath',
      '--editor', 'script {"key":"tab"}',
      '--editor', 'script {"expect":"🍎\\n[breath]"}',
      '--editor', 'script {"insert":"<"}',
      '--editor', 'script {"insert":"wh"}',
      '--expect-text', 'mode scoped/wh',
      '--editor', 'script {"rows":["<whisper>…</whisper>"],"key":"enter"}',
      '--editor', 'script {"expect":"🍎\\n[breath]<whisper></whisper>","select":[20,20]}',
      '--editor', 'script {"insert":"你好"}',
      '--editor', 'script {"select":[0,0]}',
      '--editor', 'script {"labels":["[breath]","耳语","·"],"diagnostics":[]}',
      '--press-id', 'switch',
      '--editor', 'script {"labels":[],"diagnostics":["warning","warning"],"messages":["VoxLoom · 当前引擎不支持 [breath] 气口标签，提交时将被直接念出","VoxLoom · 当前引擎不支持 <whisper> 作用域标签，提交时可能被直接念出"]}',
      '--press-id', 'switch',
      '--editor', 'script {"labels":["[breath]","耳语","·"],"diagnostics":[]}',
      '--editor', 'script {"select":[20,22]}',
      '--expect-text', 'selection 你好',
      '--editor', 'script {"labels":["[breath]"]}',
      '--editor', 'script {"select":[32,32]}',
      '--editor', 'script {"insert":"["}',
      '--editor', 'script {"insert":"breath"}',
      '--expect-text', 'mode bracket/breath',
      '--editor', 'script {"insert":","}',
      '--editor', 'script {"insert":"pause"}',
      '--expect-text', 'mode comma/pause',
      '--editor', 'script {"key":"tab"}',
      '--editor', 'script {"expect":"🍎\\n[breath]<whisper>你好</whisper>[breath,pause]"}',
      '--press-id', 'undo',
      '--editor', 'script {"expect":"🍎\\n[breath]<whisper>你好</whisper>[breath,pause"}'],
          lambda root: copy(root, "sakura", "src/ui/ScriptEditor.tsx", "src/services/voxloom/irodoriTags.ts",
                            "src/services/voxloom/engineCatalog.ts", "src/data/irodoriTagsData.ts", "nsh.json", "theme.json"))
    probe(directory, "sakura-code-stream", r"""
import { mount, signal, View } from "nsh";
import { MarkdownView } from "./src/ui/MarkdownView";
const done = signal(false);
mount(() => <View testID="answer" onPress={() => done.set(true)}>
  <MarkdownView streaming={!done()} markdown={"~~~ts\nconst a = 1;\nlet b = " + (done() ? "2;\n// answer\n~~~" : "")}/>
</View>);
""", ["--viewport", "420x220", "--editor", 'answer {"parsed":2,"span":{"at":0,"token":"keyword"}}',
      "--select-text", "answer 6 a", "--press-id", "answer", "--advance-ms", "140",
      "--editor", 'answer {"parsed":4,"selection":[6,7],"span":{"at":21,"token":"number"}}',
      "--editor", 'answer {"span":{"at":26,"token":"comment"}}', "--expect-text", "copy"],
          lambda root: copy(root, "sakura", "src/ui/MarkdownView.tsx", "src/ui/Primitives.tsx",
                            "src/ui/motion.ts", "nsh.json", "theme.json"))
    probe(directory, "sakura-markdown", r"""
import { mount, signal, View } from "nsh";
import { MarkdownView } from "./src/ui/MarkdownView";
const done = signal(false);
mount(() => <View testID="finish" onPress={() => done.set(true)}>
  <MarkdownView streaming={!done()} markdown={"# Sakura\n\n返答 **" + (done() ? "完了**\n\n~~~zig\nconst a = 1;\n~~~" : "途中**")}/>
</View>);
""", ["--viewport", "360x280", "--expect-text", "Sakura", "--expect-text", "返答 途中",
      "--advance-ms", "140", "--press-id", "finish", "--expect-text", "返答 完了",
      "--expect-text", "const a = 1;", "--expect-text", "copy", "--advance-ms", "820"],
          lambda root: copy(root, "sakura", "src/ui/MarkdownView.tsx", "src/ui/Primitives.tsx",
                            "src/ui/motion.ts", "nsh.json", "theme.json"))
    probe(directory, "sakura-slider", """
import { mount, signal, Text, View } from "nsh";
import { Slider } from "./src/ui/Slider";
const value = signal(3), saved = signal(0);
mount(() => <View style={{width:200}}>
  <Slider value={value()} min={1} max={11} step={0.5} onChange={v => value.set(v)} onChangeEnd={v => saved.set(v)}
    testID="gain" accessibilityLabel="Gain"/>
  <Text>Gain {value()} saved {saved()}</Text>
</View>);
""", ["--expect-label", "gain Gain", "--slide", "gain track 0.75", "--expect-text", "Gain 8.5 saved 0",
      "--slide", "gain release", "--expect-text", "Gain 8.5 saved 8.5", "--expect-frame", "end:gain 143 -4 14 14"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/Slider.tsx"), slider_pixels)
    probe(directory, "sakura-segments", """
import { mount, signal, Text, View } from "nsh";
import { SegmentedControl } from "./src/ui/SegmentedControl";
const mode = signal("text");
const options = [{value: "text", label: "Text", testID: "text"}, {value: "audio", label: "Audio", testID: "audio"}];
mount(() => <View>
  <SegmentedControl options={options} value={mode()} onChange={v => mode.set(v)} noWindowDrag/>
  <Text>Mode {mode()}</Text>
</View>);
""", ["--expect-text", "Mode text", "--expect-label", "audio Audio", "--press-id", "audio", "--expect-text", "Mode audio",
      "--reduce-motion", "on", "--press-id", "text", "--expect-text", "Mode text"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/SegmentedControl.tsx", "src/ui/Icon.tsx"))
    probe(directory, "sakura-button", """
import { mount, signal, Text, View } from "nsh";
import { Button } from "./src/ui/Button";
import { Progress } from "./src/ui/Progress";
const saved = signal(false);
mount(() => <View>
  <Button label={saved() ? "Saved" : "Save"} selected={saved()} testID="save" onPress={() => saved.set(true)}/>
  <Progress value={saved() ? 100 : 0} accessibilityLabel="progress"/>
</View>);
""", ["--expect-text", "Save", "--press-id", "save", "--expect-text", "Saved", "--expect-absent", "Save"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/Button.tsx", "src/ui/Icon.tsx", "src/ui/Progress.tsx"))
    probe(directory, "sakura-desktop", """
import { mount, signal, Text, View } from "nsh";
import { Application } from "nsh/desktop";
import { setupDesktopShell, updateDesktopShortcut, setTrayEnabled, teardownDesktopShell, focusMainWindow } from "./src/services/desktopWindows";
const log = signal("app");
const note = name => log.update(s => s+" "+name);
const callbacks = {
  onOpenMain() { focusMainWindow(); note("main"); },
  onCaptureAndAsk() { note("capture"); }, onQuickAsk() { note("quick"); },
  onTogglePet() { note("pet"); }, onNewChat() { note("chat"); }, onQuit() { Application.quit(); }
};
Application.on("quit",() => { teardownDesktopShell(); note("quit"); });
setupDesktopShell({trayEnabled:true,shortcut:"mod+shift+k",callbacks});
mount(() => <View>
  <Text>{log()}</Text>
  <Text onPress={() => updateDesktopShortcut("mod+alt+space",() => note("new"))}>Rebind</Text>
  <Text onPress={() => setTrayEnabled(false,callbacks)}>Hide tray</Text>
  <Text onPress={() => setTrayEnabled(true,callbacks)}>Restore tray</Text>
</View>);
""", ["--await-native", "500", "--expect-desktop", '{"tray":true,"title":"Sakura","tooltip":"Sakura AI Assistant","template":true}',
      "--expect-desktop", '{"shortcuts":1,"quitMode":"explicit"}', "--desktop-event", '{"event":"trayClick"}',
      "--desktop-event", '{"event":"trayMenu","path":["Toggle Desktop Pet"]}',
      "--desktop-event", '{"event":"shortcut","key":"mod+shift+k"}', "--expect-text", "app quick pet quick",
      "--desktop-event", '{"event":"closePress","reason":"closeButton"}', "--expect-desktop", '{"hidden":true,"quit":false,"shortcuts":1}',
      "--desktop-event", '{"event":"reopen"}', "--expect-desktop", '{"hidden":false}', "--expect-text", "app quick pet quick main",
      "--press", "Rebind", "--await-native", "500", "--desktop-event", '{"event":"shortcut","key":"mod+shift+k","absent":true}',
      "--desktop-event", '{"event":"shortcut","key":"mod+alt+space"}', "--expect-text", "app quick pet quick main new",
      "--press", "Hide tray", "--expect-desktop", '{"tray":false}', "--expect-desktop", '{"quitMode":"platform"}',
      "--desktop-event", '{"event":"closePress","reason":"shortcut"}', "--expect-desktop", '{"hidden":true,"quit":false}',
      "--desktop-event", '{"event":"reopen"}', "--expect-desktop", '{"hidden":false}', "--expect-text", "app quick pet quick main new main",
      "--press", "Restore tray", "--desktop-event", '{"event":"trayMenu","path":["Quit Sakura"]}',
      "--expect-text", "app quick pet quick main new main quit", "--expect-desktop", '{"quit":true,"shortcuts":0}',
      "--expect-desktop", '{"tray":false}'],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/services/desktopWindows.ts"))
    probe(directory, "sakura-sheet", """
import { mount, signal, Text, View } from "nsh";
import { Sheet } from "./src/ui/Sheet";
import { IconButton } from "./src/ui/IconButton";
const shown = signal(false);
mount(() => <View style={{width:700,height:420}}>
  <IconButton accessibilityLabel="Details" testID="tip" tooltip="Show details" icon="x" onPress={() => shown.set(true)}/>
  <Sheet title="History" description="Recent activity" open={shown()} onOpenChange={shown.set} footer={<Text>Done</Text>}>
    <Text>Previous message</Text>
  </Sheet>
</View>);
""", ["--viewport", "700x420", "--expect-label", "tip Details", "--hover", "tip enter",
      "--advance-ms", "499", "--expect-absent", "Show details", "--advance-ms", "151", "--expect-text", "Show details",
      "--press-id", "tip", "--advance-ms", "300", "--expect-absent", "Show details",
      "--expect-dialog", '{"role":"dialog","label":"History"}', "--expect-text", "Recent activity",
      "--expect-text", "Previous message", "--expect-text", "Done", "--key", "escape", "--advance-ms", "210",
      "--expect-dialog", '{"role":"none"}', "--expect-absent", "Done"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/Sheet.tsx", "src/ui/Icon.tsx",
                            "src/ui/IconButton.tsx", "src/ui/motion.ts"))
    # Keep both tracks outside the packaged project. This forces fs grants
    # and asynchronous reads even when the compiled archive runs by itself.
    audio_dir = directory / "voxloom"
    audio_dir.mkdir()
    for name, seconds in (("a.wav", 2), ("b.wav", 3), ("long.wav", 2200)):
        with wave.open(str(audio_dir / name), "wb") as wav:
            wav.setparams((1, 2, 8000, 0, "NONE", ""))
            for _ in range(seconds):
                wav.writeframesraw(bytes(16000))
    probe(directory, "sakura-voxloom", """
import { mount, Text, View } from "nsh";
import process from "process";
import * as t from "./src/store/voxloom/transport";
function track(id: string) {
  return {id, generationId:"g", title:id, versionLabel:id, engineId:"e", peaks:[],
    filePath:process.dataDir+"/"+id+".wav", durationSec:9};
}
mount(() => <View>
  <Text>{t.transportActiveSlot()} {t.transportState()} {t.transportCurrentTime()}/{t.transportDuration()}</Text>
  <Text>{t.transportError() || "ok"}</Text>
  <View testID="long" onPress={() => t.playVoxLoomTrack(track("long"))}/>
  <View testID="start" onPress={() => t.playVoxLoomTrack(track("a"),track("b"))}/>
  <View testID="pause" onPress={t.toggleVoxLoomPlayPause}/>
  <View testID="seek" onPress={() => t.seekVoxLoomRatio(0.5)}/>
  <View testID="compare" onPress={() => t.switchTransportAB("B")}/>
  <View testID="rate" onPress={() => {t.setVoxLoomVolume(0.5); t.setVoxLoomPlaybackRate(2);}}/>
  <View testID="stop" onPress={t.stopVoxLoomPlayback}/>
</View>);
""", ["--test-audio", "--data-dir", audio_dir, "--press-id", "start", "--await-native", "3000",
      "--expect-text", "A playing 0/2", "--advance-ms", "250", "--expect-text", "A playing 0.25/2",
      "--press-id", "pause", "--advance-ms", "500", "--expect-text", "A paused 0.25/2",
      "--press-id", "seek", "--expect-text", "A paused 1/2", "--press-id", "pause", "--press-id", "compare",
      "--await-native", "3000", "--expect-text", "B playing 1/3", "--press-id", "rate",
      "--advance-ms", "500", "--expect-text", "B playing 2/3", "--advance-ms", "500",
      "--expect-text", "B ended 3/3", "--press-id", "stop", "--expect-text", "B idle 0/3",
      "--press-id", "long", "--await-native", "3000", "--expect-text", "A playing 0/2200",
      "--press-id", "stop", "--expect-text", "ok"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/store/voxloom/transport.ts"))
    probe(directory, "sakura-select", """
import { mount, signal, Text, View } from "nsh";
import { Select } from "./src/ui/Select";
const model = signal<string | null>("fast");
mount(() => <View style={{width:360}}>
  <Select value={model()} items={[{value:"fast",title:"Fast"},{value:"locked",title:"Beta",disabled:true},
    {value:"hd",title:"Studio HD"}]} onChange={model.set} testID="model" accessibilityLabel="Model"/>
  <Text>Model {model()}</Text>
</View>);
""", ["--viewport", "420x360", "--expect-label", "model Model", "--expect-text", "Model fast",
      "--press-id", "model", "--advance-ms", "250", "--expect-text", "Studio HD", "--key", "down", "--key", "enter",
      "--advance-ms", "250", "--expect-text", "Model hd", "--expect-absent", "Beta",
      "--press-id", "model", "--advance-ms", "250", "--press", "Fast", "--advance-ms", "250",
      "--expect-text", "Model fast", "--expect-absent", "Studio HD"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/Select.tsx", "src/ui/Icon.tsx", "src/ui/motion.ts"))
    probe(directory, "sakura-command", """
import { mount, signal, Text, View } from "nsh";
import { CommandPalette } from "./src/ui/CommandPalette";
const open = signal(true), result = signal("none");
mount(() => <View>
  <CommandPalette open={open()} title="Actions" onOpenChange={open.set} onSelect={result.set}
    items={[{id:"first",label:"New session",group:"Chat",shortcut:"mod+n",checked:true},
            {id:"paused",label:"Disabled",disabled:true},
            {id:"voice",label:"语音",keywords:["speech"],group:"Studio"}]}/>
  <Text>Result {result()}</Text>
</View>);
""", ["--viewport", "800x600", "--advance-ms", "300", "--expect-dialog", '{"role":"dialog","label":"Actions"}',
      "--expect-text", "New session", "--expect-text", "语音", "--focus-id", "label:Actions",
      "--fill-id", "label:Actions SPEECH", "--expect-absent", "New session",
      "--expect-text", "语音", "--key", "enter", "--expect-text", "Result voice", "--expect-absent", "语音"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/CommandPalette.tsx", "src/ui/Dialog.tsx", "src/ui/Icon.tsx"))
    probe(directory, "sakura-menu", """
import { mount, signal, Text, View } from "nsh";
import { Menu, MenuActionItem, MenuDivider, MenuIconTrigger } from "./src/ui/Menu";
const action = signal("initial");
mount(() => <View style={{width:400,height:300}}>
  <Menu align="start" trigger={<MenuIconTrigger testID="open" accessibilityLabel="Actions"/>}>
    <MenuActionItem label="Copy" icon="x" onSelect={() => action.set("copy")}/>
    <MenuDivider/>
    <MenuActionItem label="Disabled" disabled onSelect={() => action.set("unexpected")}/>
    <MenuActionItem label="Remove" destructive onSelect={() => action.set("remove")}/>
  </Menu>
  <Text>Choice {action()}</Text>
</View>);
""", ["--viewport", "400x300", "--expect-label", "open Actions", "--click", "10 10",
      "--advance-ms", "150", "--expect-text", "Copy", "--key", "down", "--key", "down", "--key", "enter",
      "--expect-text", "Choice remove", "--advance-ms", "150", "--expect-absent", "Remove",
      "--press-id", "open", "--advance-ms", "150", "--press", "Copy", "--expect-text", "Choice copy",
      "--advance-ms", "150", "--expect-absent", "Copy"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/Menu.tsx", "src/ui/Icon.tsx", "src/ui/motion.ts"))
    probe(directory, "sakura-popover", """
import { mount, Text, View } from "nsh";
import { Popover } from "./src/ui/Popover";
mount(() => <View style={{width:400,height:300}}>
  <Popover placement="bottom" align="start" trigger={<View testID="tools" style={{width:120,height:30}}/>}>
    <Text>Voice tools</Text>
  </Popover>
</View>);
""", ["--viewport", "400x300", "--expect-absent", "Voice tools", "--click", "25 15",
      "--advance-ms", "150", "--expect-text", "Voice tools", "--click", "350 250",
      "--advance-ms", "149", "--expect-text", "Voice tools", "--advance-ms", "1", "--expect-absent", "Voice tools",
      "--click", "25 15", "--key", "escape", "--advance-ms", "150", "--expect-absent", "Voice tools"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/Popover.tsx", "src/ui/motion.ts"))
    probe(directory, "sakura-dialog", """
import { mount, signal, Text, View } from "nsh";
import { Dialog } from "./src/ui/Dialog";
const shown = signal(false);
mount(() => <View>
  <Text testID="open" onPress={() => shown.set(true)}>Show</Text>
  <Dialog open={shown()} onOpenChange={shown.set} title="Rename conversation" description="New title"
      footer={<Text testID="save" onPress={() => shown.set(false)}>Save</Text>}>
    <Text>Conversation</Text>
  </Dialog>
</View>);
""", ["--viewport", "800x600", "--expect-absent", "Rename conversation",
      "--press-id", "open", "--advance-ms", "300", "--expect-text", "Rename conversation",
      "--expect-dialog", '{"role":"dialog","label":"Rename conversation","description":"New title"}',
      "--expect-text", "New title", "--expect-text", "Conversation", "--expect-text", "Save",
      "--key", "escape", "--expect-absent", "Rename conversation", "--expect-absent", "Save",
      "--press-id", "open", "--advance-ms", "300", "--press-id", "save", "--expect-absent", "Conversation"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/Dialog.tsx"))
    probe(directory, "sakura-confirm", """
import { mount, signal, Text, View } from "nsh";
import { confirmDestructive } from "./src/ui/alert";
const decision = signal("Pending");
mount(() => <View>
  <Text testID="ask" onPress={async () => {
    const answer = await confirmDestructive({title:"Delete draft?",confirmLabel:"Delete"});
    decision.set(answer ? "Confirmed" : "Cancelled");
  }}>Ask</Text>
  <Text>{decision()}</Text>
</View>);
""", ["--press-id", "ask", "--expect-text", "Pending",
      "--answer-alert", '{"title":"Delete draft?","key":"escape"}', "--expect-text", "Cancelled",
      "--press-id", "ask", "--answer-alert", '{"action":"confirm"}', "--expect-text", "Confirmed"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/ui/alert.ts"))
    probe(directory, "sakura-theme", """
import { mount, setColorScheme, token, View, Text } from "nsh";
import { applyAsistHoloTheme, restoreSakuraTheme } from "./src/data/asistHoloThemes";
setColorScheme("light");
mount(() => <View>
  <Text>{token("holo-bg")} {token("foreground")}</Text>
  <View testID="pop" onPress={() => applyAsistHoloTheme("pop")}/>
  <View testID="reset" onPress={restoreSakuraTheme}/>
</View>);
""", ["--expect-text", "#05070fff #18181bff", "--press-id", "pop", "--expect-text", "#f8f0e0ff #18181bff",
      "--press-id", "reset", "--expect-text", "#05070fff #18181bff"],
          lambda root: copy(root, "sakura", "nsh.json", "theme.json", "src/data/asistHoloThemes.ts"))


def mymd_workflows(directory):
    probe(directory, "preferences", """
import { host, mount, signal, Text, Storage } from "nsh";
import { saveTheme, loadSavedTheme, saveRoot, clearRoot, loadSavedRoot } from "./src/ui/prefs";
const output = signal("initial");
mount(() => <Text>{output()}</Text>);
async function main() {
  await saveRoot("/test");
  await saveTheme(String(host.params.theme));
  if (await loadSavedRoot() !== "/test") throw Error("root");
  await clearRoot();
  output.set((await loadSavedTheme()) + ":" + (await loadSavedRoot()));
}
main();
""", ["--host-params", '{"theme":"merino-light"}', "--expect-text", "merino-light:null"],
          lambda root: copy(root, "mymd", "src/ui/prefs.ts", "nsh.json", "theme.json"))
    probe(directory, "search", """
import { mount, signal, Text, View } from "nsh";
import { librarySearch } from "./src/ui/librarySearch";
const query = signal("old"), calls = signal(0);
const vault = { async searchContent(q:string) { calls.set(calls()+1); return [q]; } };
const state = librarySearch(() => vault, query, () => 0);
mount(() => <View onPress={() => query.set("final")} testID="update">
  <Text>{calls()}:{String(state.pending())}:{state.matches().join(",")}</Text>
</View>);
""", ["--expect-text", "0:true:", "--advance-ms", "150", "--press-id", "update",
      "--advance-ms", "199", "--expect-text", "0:true:", "--advance-ms", "1", "--expect-text", "1:false:final"],
          lambda root: copy(root, "mymd", "src/ui/librarySearch.ts"))
    probe(directory, "mymd-preview", """
import { mount, Text } from "nsh";
import "./src/ui/previewModel.test.tsx";
import "./src/ui/articleModel.test.tsx";
import "./src/ui/previewImages.test.tsx";
import { bytesToDataUri } from "./src/ui/previewImages";
if (bytesToDataUri(new Uint8Array([0,128,255]), "image/png") !== "data:image/png;base64,AID/")
  throw Error("vault image encoding");
import { passed } from "./src/ui/probe";
mount(() => <Text>preview {passed}</Text>);
""", ["--expect-text", "preview 18"], preview_fixture)
    # Keep the original model, keying and one-TextView-per-cell strategy.
    # The fixture pins only the line metrics to make pointer coordinates stable.
    probe(directory, "mymd-preview-list", r"""
import { List, mount, signal, Text, View } from "nsh";
import { TextView } from "nsh/base";
import { previewModel } from "./src/ui/previewModel";
const source = Array.from({length:2000}, (_,i) => "[Page " + i + "](#page-" + i + ") **中文🍎**").join("\n\n");
const model = previewModel(source);
const height = 52;
const url = signal("");
mount(() => <View>
  <List each={model.blocks} keyExtractor={(_,i) => String(i)}
    estimatedItemSize={height} testID="preview" overscan={0} style={{height:120}}>
    {(block,index) => <View style={{height:height}}>
      <TextView testID={"block-"+index()} document={{blocks:[block()]}} selectable links="report"
        styles={{root:{fontSize:16,lineHeight:24}}} onLinkPress={e => url.set(e.url)} />
    </View>}
  </List>
  <Text>{url()}</Text>
</View>);
""", ["--viewport", "360x240", "--select-text", "block-0 7 中文🍎", "--click", "15 12",
      "--expect-text", "#page-0", "--expect-absent", "Page 1000 中文🍎",
      "--scroll-id", "preview 52000", "--expect-absent", "Page 0 中文🍎",
      "--select-text", "block-1000 10 中文🍎", "--click", "15 12", "--expect-text", "#page-1000",
      "--scroll-id", "preview 0", "--click", "15 12", "--expect-text", "#page-0"],
          lambda root: copy(root, "mymd", "src/ui/previewModel.ts"), preview_scroll)
    probe(directory, "mymd-theme", """
import { mount, colorScheme, setColorScheme, token, View, Text } from "nsh";
mount(() => <View testID="dark" onPress={() => setColorScheme("dark")}>
  <Text>{colorScheme()} {token("foreground")} {token("radius")}</Text>
</View>);
""", ["--expect-text", "light #1a1a1aff 8", "--press-id", "dark", "--expect-text", "dark #e5e9f0ff 8"],
          lambda root: copy(root, "mymd", "nsh.json", "theme.json"))
    probe(directory, "mymd-markdown-image", """
import { mount } from "nsh";
import { TextView } from "nsh/base";
import logo from "./assets/app-logos/thread.png";
mount(() => <TextView markdown={"![Thread](" + logo.url + ")"} styles={{image:{width:64}}}/>);
""", ["--viewport", "120x100", "--expect-frame", "label:Thread 0 0 64 64"],
          lambda root: copy(root, "mymd", "assets/app-logos/thread.png"), markdown_pixels)
    probe(directory, "mymd-markdown-decorations", r"""
import { mount, signal, View } from "nsh";
import { Editor } from "nsh/base";
import { markdownDecorations } from "./src/ui/markdownDecorations";
import { themePreset } from "./src/ui/theme";
const palette = themePreset("merino-light").palette;
const mode = signal("color");
const text = signal("🍎 **bold** *em* `code` [link](x)\n~~~\n**raw**\n~~~");
mount(() => <View>
  <Editor testID="md" style={{height:180,color:palette.ink}} value={text()} onChange={e => text.set(e.value)}
    language="markdown" highlighting={mode() === "color"}
    decorations={markdownDecorations(text(),palette,mode())}/>
  <View testID="mono" onPress={() => mode.set("monochrome")}/>
</View>);
""", ["--viewport", "420x240",
      "--editor", 'md {"parsed":4,"span":{"at":3,"color":"#878A8E","bold":false}}',
      "--editor", 'md {"span":{"at":5,"bold":true}}',
      "--editor", 'md {"span":{"at":13,"italic":true}}',
      "--editor", 'md {"span":{"at":18,"backgroundColor":"#F1F3F5"}}',
      "--editor", 'md {"span":{"at":25,"color":"#0969DA"}}',
      "--editor", 'md {"span":{"at":40,"bold":false}}',
      "--press-id", "mono", "--editor", 'md {"parsed":0,"span":{"at":25,"color":"#1F2328","token":""}}',
      "--editor", 'md {"select":[3,5]}', "--editor", 'md {"insert":" "}',
      "--editor", 'md {"span":{"at":4,"bold":false}}', "--editor", 'md {"span":{"at":12,"italic":true}}'],
          lambda root: copy(root, "mymd", "src/ui/markdownDecorations.ts", "src/ui/documentAppearance.ts",
                            "src/ui/theme.ts", "src/ui/prefs.ts"))
    probe(directory, "mymd-editor-refresh", (repo / "tests/native/EditorMarkdown.tsx").read_text(), [
        "--viewport", "560x380",
        "--editor", 'md {"refreshedRuns":3150,"span":{"at":3,"bold":true}}',
        "--editor", 'md {"select":[0,0],"insert":"#"}', "--press-id", "refresh",
        "--editor", 'md {"refreshedRuns":1,"span":{"at":3,"bold":true}}',
        "--editor", 'md {"span":{"at":16,"bold":true}}',
        "--editor", 'md {"span":{"at":29,"color":"#696D71","backgroundColor":"#F1F3F5"}}',
        "--editor", 'md {"select":[11,13]}', "--press-id", "mono",
        "--editor", 'md {"selection":[11,13],"refreshedRuns":0,"span":{"at":36,"color":"#1F2328"}}',
        "--press-id", "theme",
        "--editor", 'md {"selection":[11,13],"refreshedRuns":0,"span":{"at":11,"color":"#E6EDF3"}}',
        "--editor", 'md {"span":{"at":29,"color":"#E6EDF3","backgroundColor":"#1E2329"}}',
        "--press-id", "theme",
        "--editor", 'md {"refreshedRuns":0,"span":{"at":29,"color":"#1F2328","backgroundColor":"#F1F3F5"}}',
        "--editor", 'md {"select":[3,3],"insert":"new"}', "--press-id", "refresh",
        "--editor", 'md {"refreshedRuns":0,"span":{"at":3,"bold":false}}',
        "--editor", 'md {"span":{"at":19,"bold":true}}',
        "--editor", 'md {"span":{"at":39,"color":"#1F2328"}}',
    ], lambda root: copy(root, "mymd", "src/ui/markdownDecorations.ts", "src/ui/documentAppearance.ts",
                        "src/ui/theme.ts", "src/ui/prefs.ts"))


def shared_resources(directory):
    probe(directory, "resources", """
import { mount, signal, View, Text, Image } from "nsh";
import { Icon } from "./src/ui/Icon";
import { KUJIRA_VOICES } from "./src/kujiraPerformances";
import theme from "./theme.json";
import logo from "./assets/app-logos/thread.png";
const blue = signal(false);
mount(() => <View testID="toggle" onPress={() => blue.set(true)} style={{backgroundColor:"#ffffff",width:260,height:180}}>
  <Icon name="star" size={48} color={blue() ? "#1629de" : "#e01b24"} />
  <Image src={logo} testID="logo" style={{width:64}}/>
  <Text>{KUJIRA_VOICES[0].url}</Text>
  <Text>{theme.cssVars.theme.radius} {logo.size.width}</Text>
</View>);
""", ["--viewport", "260x180", "--expect-frame", "logo 0 48 64 64",
      "--expect-text", "asset:/assets/voices/kujira_greeting.wav", "--expect-text", "8px 1024"], resources, pixels)


def livliv_workflows(directory):
    probe(directory, "livliv-controls", """
import { mount, signal, Text, View } from "nsh";
import { SliderRow, SegmentedControl } from "./src/ui/Controls";
const gain = signal(0.2), mode = signal("a");
const options = [{value:"a", label:"A", testID:"a"}, {value:"b", label:"B", testID:"b"}];
mount(() => <View>
  <SliderRow label="Gain" min={0} max={1} value={gain()} testID="row" onChange={v => gain.set(v)}/>
  <SegmentedControl options={options} value={mode()} onChange={v => mode.set(v)}/>
  <Text>Mode {mode()}</Text>
</View>);
""", ["--expect-text", "0.20", "--focus-id", "row", "--key", "right", "--expect-text", "0.21",
      "--slide", "row track 0.62 release", "--expect-text", "0.62", "--press-id", "b", "--expect-text", "Mode b"],
          lambda root: copy(root, "livliv-nsh", "nsh.json", "theme.json", "src/ui/Controls.tsx", "src/ui/Icon.tsx"))
    probe(directory, "livliv-icon", """
import { mount, setColorScheme, token, View, Text } from "nsh";
import { Icon } from "./src/ui/Icon";
setColorScheme("light");
mount(() => <View style={{backgroundColor:"#808080"}} onPress={() => setColorScheme("dark")} testID="dark">
  <Icon name="play"/>
  <Text>{token("foreground")}</Text>
</View>);
""", ["--expect-text", "#16181fff", "--press-id", "dark", "--expect-text", "#eef1f8ff"],
          lambda root: copy(root, "livliv-nsh", "nsh.json", "theme.json", "src/ui/Icon.tsx"), icon_pixels)
    stage_package(directory)
    probe(directory, "livliv-director", """
import { mount, View, Text } from "nsh";
import { StageDirector } from "./ext/livliv-nsh-native/tsx/stage/director";
const director = new StageDirector();
director.setEffect("snow", 2);
mount(() => <View>
  <View testID="react" onPress={() => director.popReaction({label:"Hello", durationMs:250})}>
    <Text>{director.effect()} {director.effectIntensity()} {director.reactions().length}</Text>
  </View>
  <View testID="subtitle" onPress={() => director.showSubtitle("🌸Zig", {durationMs:900, holdMs:150})}>
    <Text>Line {director.subtitleText()} {director.subtitleProgressPct()}</Text>
  </View>
  <Each of={director.reactions()} key={r => r.id}>
    {r => <Text>{r().label} {r().anchor}</Text>}
  </Each>
</View>);
""", ["--expect-text", "snow 1.5 0", "--press-id", "react", "--expect-text", "Hello top-left",
      "--advance-ms", "150", "--press-id", "react", "--expect-text", "snow 1.5 2",
      "--advance-ms", "100", "--expect-absent", "Hello top-left", "--expect-text", "Hello top-right",
      "--advance-ms", "150", "--expect-text", "snow 1.5 0",
      "--press-id", "subtitle", "--expect-text", "Line 🌸 4",
      "--advance-ms", "450", "--expect-text", "Line 🌸Zi 50",
      "--advance-ms", "450", "--expect-text", "Line 🌸Zig 100",
      "--advance-ms", "149", "--expect-text", "Line 🌸Zig 100",
      "--advance-ms", "1", "--expect-text", "Line  0"],
          lambda root: copy(root, "livliv-nsh", "ext/livliv-nsh-native/tsx/stage/director.ts"))


def revision(path):
    p = subprocess.run(["git", "-C", path, "rev-parse", "HEAD"], capture_output=True, text=True)
    return p.stdout.strip() if p.returncode == 0 else None


def digest(path):
    if not path.is_file():
        return None
    with path.open("rb") as f:
        h = hashlib.sha256()
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
        return h.hexdigest()


def main():
    workflows = {"sakura": sakura_workflows, "mymd": mymd_workflows, "livliv-nsh": livliv_workflows}
    selected = [args.project] if args.project else projects
    rows = []

    def collect(project, check, fn, *params):
        print(f"== {project} / {check} ==", flush=True)
        row = {"project": project, "check": check}
        try:
            row.update(fn(*params) or {})
            row["status"] = "pass"
        except Exception as error:
            # Isolate the failure to this project and check. Retain the full
            # traceback in the human log and keep the summary machine-readable.
            traceback.print_exc()
            row.update(status="fail", error=f"{type(error).__name__}: {error}")
        rows.append(row)

    for name in selected:
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp).resolve()
            if args.syntax:
                collect(name, "syntax", syntax, name)
            if args.entries:
                collect(name, "entries", entry_check, name, directory, False)
            if args.imports:
                collect(name, "imports", entry_check, name, directory, True)
            if args.types:
                collect(name, "types", strict_types, name)
            if not args.no_workflows:
                collect(name, "workflows", workflows[name], directory)
    if not args.project and not args.no_workflows:
        with tempfile.TemporaryDirectory() as tmp:
            collect("shared", "resources", shared_resources, Path(tmp).resolve())

    if args.json:
        plugins = dict.fromkeys([*args.native, *(args.types or [])])
        report = dict(version=1, revision=revision(repo), binary_sha256=digest(app),
                      projects={name: revision(apps / name) for name in selected},
                      adapters={str(p): digest(p) for p in plugins}, command=sys.argv, results=rows)
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    for row in rows:
        print(f"{row['project']:12} {row['check']:12} {row['status']}")
    return int(any(r["status"] != "pass" for r in rows))


if __name__ == "__main__":
    raise SystemExit(main())
