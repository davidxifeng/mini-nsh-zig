"""Headless integration with an explicitly built, trusted NSH 0.9 mymd plugin."""
import argparse
import errno
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path)
parser.add_argument("--mymd", type=Path, default=repo.parent / "mymd")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
app = [args.bin.resolve(), "--native", args.plugin.resolve()]


def run(*options):
    subprocess.run([*app, *options], timeout=30, check=True)


def probe(directory, case, *steps):
    root = directory / case
    root.mkdir()
    vault = root / "vault"
    entry = root / "App.tsx"
    if case == "Search":
        shutil.copyfile(args.mymd / "src/ui/librarySearch.ts", root / "librarySearch.ts")
    archive = root / "app.nshbc"
    shutil.copyfile(repo / "tests/native" / (case + (".tsx" if case == "Search" else ".ts")), entry)
    (root / "fixture.ts").write_text("export const root = " + json.dumps(str(vault)) + ";")
    declaration = root / "native.d.ts"
    shutil.copyfile(args.plugin.resolve().with_suffix(".d.ts"), declaration)
    subprocess.run([app[0], "check", root, "--", "--skipLibCheck", "false"], timeout=30, check=True)
    declaration.unlink()
    run("--check-imports", entry)
    run("--compile", entry, "-o", archive)
    assert not vault.exists()
    if case == "Search":
        # Pending work has not been polled. A zero deadline must abort
        # deterministically and release the promise handles on VM shutdown.
        vault.mkdir()
        result = subprocess.run([*app, "--headless", "--bytecode", archive, "--await-native", "0"],
                                timeout=10, capture_output=True)
        assert result.returncode == 1 and b"NativeTaskTimeout" in result.stderr, result.stderr
        assert b"leak" not in result.stderr.lower(), result.stderr
        shutil.rmtree(vault)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        vault.mkdir()
        run("--headless", mode, source, *steps)
        if case == "Vault":
            assert (vault / "日記.md").read_text() == "edited"
            assert (vault / "preview.png").read_bytes() == bytes([0, 128, 255])
        if case == "Search":
            assert (vault / "one.md").read_text() == "さくら"
        (root / "librarySearch.ts").unlink(missing_ok=True)
        shutil.rmtree(vault)
        entry.unlink(missing_ok=True)
        (root / "fixture.ts").unlink(missing_ok=True)


def settings_window(root, mode, source):
    """Exercise mymd's SettingsApp entry without opening its external AppKit host."""
    print(f"== mymd settings {mode} ==", flush=True)
    (root / "vault").mkdir(parents=True)
    data = root / "data"
    data.mkdir()
    prefs = data / "storage.json"
    prefs.write_text("{}")
    typography = dict(ui=14, editor=15, family="system", size=16, line=1.55, width="comfortable")
    state = dict(title="设置", vaultRoot=str(root / "vault"), tab="appearance", theme="merino-light",
                 locale="zh", logo="thread", renderMode="color", typography=typography)
    updated = dict(state, typography=dict(typography, ui=17, editor=19))
    calls = [
        dict(name="settings", data=dict(kind="preference", key="prefs.renderMode", value="monochrome")),
        dict(name="settings", data=dict(kind="preference", key="prefs.uiFontSize", value="15")),
    ]
    run("--headless", mode, source, "--home-dir", root, "--data-dir", data, "--viewport", "820x640",
        "--host-params", json.dumps(dict(settingsWindow=True, state=state)),
        "--host-handlers", '{"settings":{"ok":true,"value":null}}', "--await-native", "5000",
        "--expect-id", "settings-window", "--expect-style", 'text:"单色渲染" fontBold false',
        "--press-id", "render-mode-monochrome", "--expect-host-calls", json.dumps(calls[:1]),
        "--press-id", "settings-tab-font", "--press-id", "ui-font-size-inc",
        "--expect-host-calls", json.dumps(calls), "--host-event", "state " + json.dumps(updated),
        "--expect-id", "ui-font-size", "--expect-text", "17", "--expect-id", "editor-font-size",
        "--expect-text", "19", "--host-event", "visibility false", "--expect-no-id", "settings-window",
        "--host-event", "open " + json.dumps(updated), "--expect-id", "settings-window",
        "--expect-id", "render-mode-color", "--expect-no-id", "ui-font-size",
        "--expect-style", 'text:"单色渲染" fontBold false',
        "--host-event", "state " + json.dumps(dict(updated, renderMode="monochrome")),
        "--expect-style", 'text:"单色渲染" fontBold true', "--expect-host-calls", json.dumps(calls))
    assert json.loads(prefs.read_text()) == {}


def failed_save(root, mode, source):
    """Force an atomic save to fail, then retry without replacing the editor."""
    print(f"== mymd failed autosave {mode} ==", flush=True)
    vault = root / "vault"
    data = root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    note = vault / "note.md"
    note.write_text("# Local\n")
    (vault / "sync").mkdir()
    flags = ["--headless", "--home-dir", root, "--data-dir", data, "--viewport", "1120x760", mode, source]
    ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault", "--expect-text", "note"]
    saved = r'document-editor {"expect":"# Local\n草稿 桜"}'
    steps = [*ready, "--editor", r'document-editor {"expect":"# Local\n","select":[8,8]}',
             "--editor", r'document-editor {"insert":"草稿","expect":"# Local\n草稿"}',
             "--advance-ms", "700", "--await-native", "5000", "--expect-absent", "Saved",
             "--expect-id", "workspace-status", "--expect-text-contains", "os error 13",
             "--editor", r'document-editor {"expect":"# Local\n草稿"}', "--press-id", "sidebar-row-sync",
             "--await-text", "10000 writable", "--editor", r'document-editor {"insert":" 桜"}',
             "--advance-ms", "700", "--await-native", "5000", "--expect-text", "Saved", "--editor", saved]
    # The native vault creates its temporary file beside the original note.
    vault.chmod(0o500)
    try:
        with subprocess.Popen([*app, *flags, *steps]) as proc:
            try:
                # Expanding sync persists a preference after the failure checks.
                # Only then restore writes and wake the app via its own watcher.
                end = time.monotonic() + 10
                while "vault.expandedFolders:" + str(vault) not in json.loads(prefs.read_text()):
                    if proc.poll() is not None or time.monotonic() >= end:
                        raise RuntimeError("save failure recovery did not reach retry")
                    time.sleep(0.01)
                assert note.read_text() == "# Local\n"
                vault.chmod(0o700)
                (vault / "writable.md").write_text("# Ready\n")
                if proc.wait(timeout=15):
                    raise RuntimeError("retry failed")
            finally:
                if proc.poll() is None:
                    proc.kill()
    finally:
        vault.chmod(0o700)
    assert note.read_text() == "# Local\n草稿 桜"
    assert not list(vault.glob(".stoatmd-write-*"))
    run(*flags, *ready, "--editor", saved)


def switch_during_save(root, mode, source):
    """Type once more after the first write starts, then immediately open another note."""
    print(f"== mymd switch during autosave {mode} ==", flush=True)
    vault = root / "vault"
    data = root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    note, other = vault / "note.md", vault / "other.md"
    note.write_text("# Local\n")
    other.write_text("# Other\n")
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    flags = ["--headless", "--home-dir", root, "--data-dir", data, "--viewport", "1120x760", mode, source,
             "--await-native", "5000", "--expect-window-title", "StoatMD — vault"]
    # Advance the virtual clock to the first autosave without pumping the
    # native reply. The extra edit lands before JS acknowledges the write.
    # flushSave checks again after a 10 ms timer when the writer is busy.
    edited = r'document-editor {"expect":"# Local\n初稿 🍎"}'
    run(*flags, "--press-id", "sidebar-row-note.md", "--await-native", "5000",
        "--editor", r'document-editor {"expect":"# Local\n","select":[8,8]}',
        "--editor", r'document-editor {"insert":"初稿"}', "--advance-ms", "700",
        "--expect-text", "Saving…", "--editor", r'document-editor {"insert":" 🍎"}', "--editor", edited,
        "--press-id", "sidebar-row-other.md", "--await-native", "5000",
        "--advance-ms", "20", "--await-native", "5000",
        "--editor", r'document-editor {"expect":"# Other\n"}', "--advance-ms", "900", "--await-native", "5000",
        "--editor", r'document-editor {"expect":"# Other\n"}')
    assert note.read_text() == "# Local\n初稿 🍎" and other.read_text() == "# Other\n"
    assert json.loads(prefs.read_text())["vault.lastNote:" + str(vault)] == other.name
    run(*flags, "--editor", r'document-editor {"expect":"# Other\n"}',
        "--press-id", "sidebar-row-note.md", "--await-native", "5000", "--editor", edited)


def interrupted_save(root, mode, source):
    """Fail a native staging write inside a UTF-8 code point, then reopen."""
    print(f"== mymd interrupted write {mode} ==", flush=True)
    vault = root / "vault"
    data = root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    (data / "storage.json").write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    note = vault / "note.md"
    original = "# Local\n" + "z" * 4087
    draft = original + "草稿 桜"
    note.write_text(original)
    startup = ["--headless", "--home-dir", root, "--data-dir", data, "--viewport", "1120x760",
               mode, source, "--await-native", "5000", "--expect-window-title", "StoatMD — vault",
               "--expect-text", "note", "--editor", "document-editor " + json.dumps({"expect": original})]
    save = ["--editor", 'document-editor {"select":[4095,4095],"insert":"草稿 桜"}',
            "--advance-ms", "700", "--await-native", "5000"]
    check = ["--editor", "document-editor " + json.dumps({"expect": draft})]
    # Only the child gets a file size limit. Return EFBIG to the real Vault
    # after 4096 bytes instead of terminating the process with SIGXFSZ.
    limited = """import os, resource, signal, sys
signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
resource.setrlimit(resource.RLIMIT_FSIZE, (4096, 4096))
os.execv(sys.argv[1], sys.argv[1:])
"""
    subprocess.run([sys.executable, "-c", limited, *app, *startup, *save, "--expect-absent", "Saved",
                    "--expect-id", "workspace-status", "--expect-text-contains", f"os error {errno.EFBIG}",
                    *check], timeout=30, check=True)
    assert note.read_text() == original and not list(vault.glob(".stoatmd-write-*"))
    # A hard stop can leave an incomplete hidden sibling. Simulate that disk
    # state separately. Neither opening nor saving should consume that file.
    orphan = vault / ".stoatmd-write-AB1234"
    partial = draft.encode()[:4096]
    orphan.write_bytes(partial)
    run(*startup, "--expect-absent", orphan.name, *save, "--expect-text", "Saved", *check)
    assert note.read_text() == draft and orphan.read_bytes() == partial
    assert list(vault.glob(".stoatmd-write-*")) == [orphan]


def external_change(root, mode, source):
    """Let the original mymd watcher and conflict handler observe another writer."""
    print(f"== mymd external changes {mode} ==", flush=True)
    vault = root / "vault"
    data = root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    note = vault / "external.md"
    note.write_text("# Original\n")
    flags = ["--headless", "--home-dir", root, "--data-dir", data, "--viewport", "1120x760"]
    steps = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault",
             "--expect-text", "external", "--editor", r'document-editor {"expect":"# Original\n"}',
             "--await-text", "10000 Reloaded from disk", "--await-native", "5000",
             "--editor", r'document-editor {"expect":"# Changed 桜\n"}']
    for action, expected, status in (("reload", "# Disk\n", "Reloaded from disk"),
                                     ("keep", "草稿 # Incoming\n", "Saved")):
        steps.extend(["--await-text", "5000 " + action, "--press-id", f"sidebar-row-{action}.md",
                      "--await-native", "5000", "--editor", r'document-editor {"expect":"# Incoming\n","select":[0,0]}',
                      "--editor", r'document-editor {"insert":"草稿 ","expect":"草稿 # Incoming\n"}',
                      "--await-alert", "5000 File changed on disk",
                      "--answer-alert", json.dumps({"title": "File changed on disk", "action": action}),
                      "--await-text", "5000 " + status, "--await-native", "5000",
                      "--editor", "document-editor " + json.dumps({"expect": expected})])

    with subprocess.Popen([*app, *flags, mode, source, *steps]) as proc:
        # openNote saves this only after reading the file and capturing its mtime.
        def selected(name):
            end = time.monotonic() + 12
            while json.loads(prefs.read_text()).get("vault.lastNote:" + str(vault)) != name:
                if proc.poll() is not None or time.monotonic() >= end:
                    raise RuntimeError(f"mymd did not select {name}")
                time.sleep(0.01)

        try:
            selected(note.name)
            note.write_text("# Changed 桜\n")
            for name in ("reload.md", "keep.md"):
                (vault / name).write_text("# Incoming\n")
            for name in ("reload.md", "keep.md"):
                selected(name)
                (vault / name).write_text("# Disk\n")
            if proc.wait(timeout=15):
                raise RuntimeError("mymd external edit check failed")
        finally:
            if proc.poll() is None:
                proc.kill()
    assert note.read_text() == "# Changed 桜\n"
    assert (vault / "reload.md").read_text() == "# Disk\n"
    assert (vault / "keep.md").read_text() == "草稿 # Incoming\n"


def watched_settings(root):
    """Both old VMs must keep exchanging messages after each rejected build."""
    print("== paired project watch ==", flush=True)
    shutil.copytree(repo / "tests/native/window", root)
    data = root / "data"
    data.mkdir()
    vault = root / "vault"
    vault.mkdir()
    (vault / "watch.md").write_text("桜")
    revision = root / "revision.ts"
    prefs = data / "storage.json"
    log = root / "watch.log"
    window = dict(module="stoatmd/native", name="SettingsWindow", channel="settings", flag="settingsWindow")
    flags = ["--headless", "--tsx", root / "Reload.tsx", "--data-dir", data, "--home-dir", root,
             "--app-window", json.dumps(window), "--host-params", json.dumps(dict(pairedSmoke=True, vault=str(vault))),
             "--await-child-close", "20000", "--watch"]
    with log.open("w") as out, subprocess.Popen([*app, *flags], stdout=out, stderr=out) as proc:
        def wait_for(check):
            end = time.monotonic() + 5
            while not check():
                if proc.poll() is not None or time.monotonic() >= end:
                    raise RuntimeError(log.read_text() + "\n" + (prefs.read_text() if prefs.exists() else "no receipt"))
                time.sleep(0.02)

        def receipt():
            if not prefs.exists():
                return "", 0
            version, count = json.loads(prefs.read_text())["receipt"].split()
            return version, int(count)

        def replace(source):
            temp = revision.with_suffix(".new")
            temp.write_text(source)
            temp.replace(revision)

        try:
            wait_for(lambda: receipt()[0] == "initial")
            for source, marker in [
                ("export const revision = ;", "Keeping the current UI."),
                ('export const revision = "bad-parent";', "rejected parent revision"),
                ('export const revision = "bad-child";', "rejected child revision"),
            ]:
                replace(source)
                wait_for(lambda: marker in log.read_text())
                old = receipt()[1]
                wait_for(lambda: receipt()[1] > old + 2)
                assert receipt()[0] == "initial"
            replace('export const revision = "second";')
            wait_for(lambda: receipt()[0] == "second" and receipt()[1] >= 3)
            replace('export const revision = "finish";')
            assert proc.wait(timeout=6) == 0, log.read_text()
            assert receipt() == ("finish", 3)
            output = log.read_text()
            assert output.count("Paired reload rejected") == 2, output
            assert output.count("Paired reload committed") == 2, output
            assert "mixed application versions" not in output and "leaked" not in output, output
            assert "[QuickJS timer error]" not in output and "rejected child revision\nReload.tsx:" in output, output
        finally:
            if proc.poll() is None:
                proc.kill()


def threaded_settings(root):
    """The live engine loop with two hidden AppKit surfaces and no OS input."""
    entry = repo / "tests/native/window/App.tsx"
    root.mkdir()
    archive = root / "window.nshbc"
    run("--compile", entry, "-o", archive)
    window = dict(module="stoatmd/native", name="SettingsWindow", channel="settings", flag="settingsWindow")
    for mode, source in (("--tsx", entry), ("--bytecode", archive)):
        data = root / mode[2:]
        data.mkdir()
        run("--headless", mode, source, "--data-dir", data, "--home-dir", root,
            "--app-window", json.dumps(window), "--host-params", '{"multilineSmoke":true}',
            "--await-child-close", "5000")
        assert json.loads((data / "storage.json").read_text()) == {"key": "桜"}


def paired_settings(root, mode, source, packed):
    """Use both original App.tsx entry points with live requests and isolated storage."""
    print(f"== mymd paired engines {mode} ==", flush=True)
    vault, data = root / "vault", root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    (vault / "test.md").write_text("# document")
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en", "prefs.uiFontSize": "14"}))
    window = dict(module="stoatmd/native", name="SettingsWindow", channel="settings", flag="settingsWindow")
    flags = ["--headless", "--home-dir", root, "--data-dir", data, "--viewport", "1120x760",
             "--host-window", json.dumps(window)]
    ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault"]
    choose = ["--choose-menu", '{"path":["StoatMD","Settings…"]}']
    child = ["--switch-engine", "child", "--await-native", "5000"]
    parent = ["--switch-engine", "main", "--advance-ms", "55", "--await-native", "5000"]
    mono = ["--expect-menu", '{"path":["View","Document colors","Monochrome"],"checked":true}']
    run(*flags, mode, source, *ready, *choose, *child,
        "--expect-id", "settings-window", "--expect-style", 'text:"Monochrome" fontBold false',
        "--press-id", "render-mode-monochrome", "--press-id", "settings-tab-font",
        "--press-id", "ui-font-size-inc", *parent, *mono,
        *child, "--expect-id", "ui-font-size", "--expect-text", "15",
        "--press-id", "settings-tab-appearance", "--expect-style", 'text:"Monochrome" fontBold true',
        *parent, "--choose-menu", '{"path":["View","Document colors","Color"]}',
        *child, "--expect-style", 'text:"Monochrome" fontBold false',
        "--press-id", "settings-tab-font", "--key", "escape", *child, "--expect-no-id", "settings-window",
        *parent, *choose, *child, "--expect-id", "settings-window", "--expect-no-id", "ui-font-size",
        "--press-id", "render-mode-monochrome", *parent, *mono, *child)
    saved = json.loads(prefs.read_text())
    assert saved["prefs.uiFontSize"] == "15" and saved["prefs.renderMode"] == "monochrome"
    run(*flags, "--bytecode", packed, *ready, *mono, *choose, *child,
        "--expect-style", 'text:"Monochrome" fontBold true',
        "--press-id", "settings-tab-font", "--expect-id", "ui-font-size", "--expect-text", "15")


def full_notebook(directory):
    """Run the original app, including its menu, timers and native Rust Vault."""
    entry = args.mymd / "App.tsx"
    packed = directory / "mymd.nshbc"
    run("--compile", entry, "-o", packed)
    for mode, source in (("--tsx", entry), ("--bytecode", packed)):
        paired_settings(directory / ("pair-" + mode[2:]), mode, source, packed)
        failed_save(directory / ("retry-" + mode[2:]), mode, source)
        switch_during_save(directory / ("switch-" + mode[2:]), mode, source)
        interrupted_save(directory / ("interrupted-" + mode[2:]), mode, source)
        external_change(directory / ("watch-" + mode[2:]), mode, source)
        settings_window(directory / ("settings-" + mode[2:]), mode, source)
        print(f"== mymd notebook {mode} ==", flush=True)
        root = directory / mode[2:]
        vault = root / "vault"
        data = root / "data"
        vault.mkdir(parents=True)
        data.mkdir()
        note = vault / "note.md"
        other = vault / "other.md"
        note.write_text("# TestTitle\n")
        other.write_text("# OtherDoc\n")
        prefs = data / "storage.json"
        prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
        flags = ["--headless", "--home-dir", root, "--data-dir", data, "--viewport", "1120x760"]
        ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault"]
        persisted = r'document-editor {"expect":"# TestTitle\n桜 🍎 sample"}'
        run(*flags, mode, source, *ready, "--expect-text", "note",
            "--expect-layer", "parent:window-bar gradients 1", "--expect-layer", "parent:window-bar gradientStops 2",
            "--expect-layer", "parent:sidebar-footer borderTop 1", "--expect-layer", "parent:sidebar-footer borderLeft 0",
            "--expect-layer", "workspace-canvas shadows 3", "--expect-layer", "workspace-canvas clipped 1",
            "--expect-layer", "workspace-canvas shadowAttached 1", "--expect-layer", "workspace-canvas shadowMask 0",
            "--expect-layer", "toolbar-sidebar opacity 0.45",
            "--mouse", "move id:toolbar-heading 10 8", "--expect-layer", "toolbar-sidebar opacity 0.45",
            "--advance-ms", "75", "--expect-layer", "toolbar-sidebar opacity 0.82655",
            "--advance-ms", "75", "--expect-layer", "toolbar-sidebar opacity 1",
            "--mouse", "move id:window-bar 300 120", "--advance-ms", "150",
            "--expect-layer", "toolbar-sidebar opacity 0.45",
            "--press-id", "sidebar-row-note.md", "--await-native", "4000",
            "--editor", r'document-editor {"expect":"# TestTitle\n","select":[12,12]}',
            "--editor", r'document-editor {"insert":"桜 🍎 sample","expect":"# TestTitle\n桜 🍎 sample"}',
            "--advance-ms", "700", "--await-native", "5000",
            "--focus-id", "mode-split", "--expect-layer", "mode-split outlineWidth 2",
            "--expect-layer", "mode-split outlineX 1", "--key", "space", "--blur-id", "mode-split",
            "--expect-layer", "mode-split outlineWidth 0", "--advance-ms", "300", "--expect-text", "桜 🍎 sample",
            "--fill-id", "sidebar-search sample", "--advance-ms", "210", "--await-native", "5000",
            "--expect-absent", "other", "--expect-text", "note", "--press-id", "sidebar-search-clear",
            "--advance-ms", "210", "--await-native", "3000", "--expect-text", "other",
            "--press-id", "sidebar-row-other.md", "--await-native", "5000",
            "--editor", r'document-editor {"expect":"# OtherDoc\n"}',
            "--touch", "context id:sidebar-row-other.md 40 10",
            "--choose-menu", '{"popup":true,"path":["Rename…"]}', "--advance-ms", "300",
            "--expect-input", "rename-input other", "--fill-id", "rename-input note",
            "--press-id", "rename-confirm", "--await-native", "5000", "--expect-id", "rename-error",
            "--expect-text", "A file with that name already exists", "--expect-input", "rename-input note",
            "--fill-id", "rename-input renamed",
            "--press-id", "rename-confirm", "--advance-ms", "250", "--expect-text", "renamed",
            "--press-id", "sidebar-row-note.md", "--await-native", "3000", "--editor", persisted)
        assert note.read_text() == "# TestTitle\n桜 🍎 sample"
        assert not other.exists() and (vault / "renamed.md").read_text() == "# OtherDoc\n"
        assert json.loads(prefs.read_text())["vault.lastNote:" + str(vault)] == "note.md"
        # Make the newest note differ from the remembered selection.
        (vault / "newest.md").write_text("# This should not be selected\n")
        run(*flags, "--bytecode", packed, *ready, "--expect-text", "newest", "--editor", persisted)


with tempfile.TemporaryDirectory() as tmp:
    directory = Path(tmp).resolve()
    watched_settings(directory / "watch-pair")
    threaded_settings(directory / "threaded")
    full_notebook(directory)
    probe(directory, "Vault", "--expect-text", "StoatMD")
    probe(directory, "Search", "--expect-text", "loading", "--await-native", "3000",
          "--expect-text", "saved", "--advance-ms", "150", "--fill-id", "query さくら", "--expect-input", "query さくら",
          "--advance-ms", "199", "--expect-text", "true::", "--advance-ms", "1",
          "--await-native", "3000", "--expect-text", "false:one.md:")

    # Load the actual sidebar and its vault selector, without opening
    # a real Vault or relying on the user's preferences.
    sidebar = directory / "sidebar"
    ui = sidebar / "src/ui"
    ui.mkdir(parents=True)
    for name in ("Sidebar.tsx", "Icon.tsx", "theme.ts", "i18n.ts", "prefs.ts", "typography.ts",
                 "chrome.ts", "vaultModel.ts", "readerWidth.ts", "appMenu.ts", "documentAppearance.ts"):
        shutil.copyfile(args.mymd / "src/ui" / name, ui / name)
    for path in ("locales", "assets/icons"):
        shutil.copytree(args.mymd / path, sidebar / path)
    for path in ("nsh.json", "theme.json"):
        shutil.copyfile(args.mymd / path, sidebar / path)
    entry = sidebar / "App.tsx"
    entry.write_text("""
import { effect, mount, signal, Text, View } from "nsh";
import { Menu } from "nsh/desktop";
import { appMenu } from "./src/ui/appMenu";
import { Sidebar } from "./src/ui/Sidebar";
import { localePref } from "./src/ui/i18n";
localePref.set("en");
const action = signal("initial");
const mode = signal("split"), tree = signal(true);
effect(() => Menu.setApplicationMenu(appMenu({
  mode:mode(), sidebarVisible:tree(), inspectorOpen:false, noteOpen:false,
  theme:"paper", readerWidth:"full", renderMode:"color", searchEnabled:false,
  findKeys:{open:"mod+f",next:"mod+g",previous:"mod+shift+g"}
}, {
  openSettings:() => action.set("settings"), checkUpdates:() => {}, openFolder:() => {},
  newNote:() => action.set("created"), toggleSidebar:() => tree.set(!tree()),
  toggleInspector:() => action.set("unexpected"), setMode:mode.set, find:() => action.set("unexpected")
})));
mount(() => <View style={{width:320,height:520}}>
  <Text>{action()}</Text>
  <Sidebar folders={[]} notes={Array.from({length:200},(_,i) => ({
      id:i+".md", path:i+".md", title:"Fixture "+i, mtimeMs:0
    }))} selectedNoteId="" folderId="" collapsed={[]}
    onNoteMenu={(id,at) => Menu.popup([{label:"Open "+id,onSelect:() => action.set("opened/"+id)}],at)}
    query="" onQuery={() => {}} onSelectNote={() => {}}
    onSelectFolder={id => action.set("root/" + id)} onToggleFolder={() => {}}
    onNewNote={() => {}} onOpenVault={() => action.set("choose")} vaultRoot="/temporary/Example"/>
</View>);
""")
    steps = ["--viewport", "800x600", "--expect-text", "initial",
             "--expect-menu", '{"path":["View","Split"],"checked":true}',
             "--key", "mod+3", "--expect-menu", '{"path":["View","Reading"],"checked":true}',
             "--expect-menu", '{"path":["View","Split"],"checked":false}',
             "--choose-menu", '{"path":["View","File Tree"]}', "--expect-menu", '{"path":["View","File Tree"],"checked":false}',
             "--expect-menu", '{"path":["View","Contents Panel"],"disabled":true}',
             "--key", "mod+alt+0", "--key", "mod+f", "--expect-text", "initial",
             "--key", "mod+,", "--expect-text", "settings", "--key", "mod+n", "--expect-text", "created",
             "--touch", "context id:sidebar-row-2.md 40 10",
             "--choose-menu", '{"popup":true,"path":["Open 2.md"]}', "--expect-text", "opened/2.md",
             "--scroll-id", "ancestor:sidebar-row-2.md 99999", "--expect-absent", "Fixture 2",
             "--touch", "context id:sidebar-row-198.md 40 10",
             "--choose-menu", '{"popup":true,"path":["Open 198.md"]}', "--expect-text", "opened/198.md",
             "--scroll-id", "ancestor:sidebar-row-198.md 0", "--touch", "context id:sidebar-row-2.md 40 10",
             "--choose-menu", '{"popup":true,"path":["Open 2.md"]}', "--expect-text", "opened/2.md",
             "--show-menu-id", "sidebar-row-2.md", "--choose-menu", '{"popup":true,"path":["Open 2.md"]}',
             "--expect-text", "opened/2.md", "--hover", "sidebar-new enter",
             "--advance-ms", "500", "--expect-text", "New note", "--hover", "sidebar-new leave",
             "--expect-absent", "New note", "--press-id", "sidebar-vault-menu",
             "--expect-text", "/temporary/Example", "--key", "end", "--key", "enter",
             "--expect-text", "choose", "--expect-absent", "/temporary/Example",
             "--press-id", "sidebar-vault-menu", "--press-id", "sidebar-vault-root",
             "--expect-text", "root/", "--expect-absent", "/temporary/Example",
             "--press-id", "sidebar-vault-menu", "--key", "o", "--key", "p", "--key", "enter",
             "--expect-text", "choose", "--expect-absent", "/temporary/Example",
             "--press-id", "sidebar-vault-menu", "--click", "700 550", "--expect-absent", "/temporary/Example",
             # Give the original menu room for just the first row. The next page
             # must reveal Open Folder and move its native hit target too.
             "--press-id", "sidebar-vault-menu", "--press-id", "sidebar-vault-root", "--expect-text", "root/",
             "--resize", "400x130", "--press-id", "sidebar-vault-menu", "--expect-offset", "sidebar-open 0",
             "--key", "pagedown", "--expect-offset", "sidebar-open 0", "--key", "pagedown",
             "--expect-offset", "sidebar-open end", "--click-id", "sidebar-open", "--expect-text", "choose",
             "--expect-absent", "/temporary/Example"]
    packed = directory / "sidebar.nshbc"
    run("--check-imports", entry)
    run("--headless", "--tsx", entry, *steps)
    run("--compile", entry, "-o", packed)
    shutil.rmtree(sidebar)
    run("--headless", "--bytecode", packed, *steps)

    # Execute the application's actual feedback suppression, sizing and
    # proportional scroll logic against a one-point hidden TextKit probe.
    sync = directory / "sync"
    sync.mkdir()
    for name in ("scrollSync.ts", "typography.ts", "prefs.ts", "readerWidth.ts"):
        shutil.copyfile(args.mymd / "src/ui" / name, sync / name)
    entry = sync / "App.tsx"
    shutil.copyfile(repo / "tests/native/ScrollSync.tsx", entry)
    packed = directory / "sync.nshbc"
    steps = ["--viewport", "400x400", "--editor", 'body {"selection":[0,0]}',
             "--advance-ms", "30", "--advance-ms", "100", "--press-id", "inspect",
             "--expect-text", "600/1200/0/0/0",
             "--scroll-id", "preview 600", "--press-id", "inspect", "--expect-text", "600/1200/300/300/600",
             "--press-id", "block", "--expect-offset", "preview 450",
             "--press-id", "inspect", "--expect-text", "600/1200/225/225/450",
             "--press-id", "line", "--expect-offset", "preview 440", "--next-frame",
             "--press-id", "inspect", "--expect-text", "600/1200/220/220/440"]
    run("--headless", "--tsx", entry, *steps)
    run("--compile", entry, "-o", packed)
    shutil.rmtree(sync)
    run("--headless", "--bytecode", packed, *steps)
