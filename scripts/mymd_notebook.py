"""Exercise the original mymd entry with the real Rust Vault in private directories."""
from dataclasses import dataclass
import errno
import json
import os
import subprocess
import sys
import time

WINDOW = json.dumps(dict(module="stoatmd/native", name="SettingsWindow", channel="settings", flag="settingsWindow"))


@dataclass(frozen=True)
class Target:
    name: str
    args: tuple

    def command(self, root):
        return [self.args[0], "--headless", *self.args[1:], "--home-dir", root, "--data-dir", root / "data",
                "--viewport", "1120x760"]

    def options(self, root):
        env = dict(os.environ, HOME=str(root))
        env.pop("NSH_ZIG_LIB", None)
        return dict(cwd=root, env=env)

    def run(self, root, *steps):
        subprocess.run([*self.command(root), *steps], check=True, timeout=45, **self.options(root))

    def settings_trace(self, root, *steps):
        result = subprocess.run([*self.command(root), "--trace", *steps], timeout=45, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **self.options(root))
        for line in result.stdout.splitlines():
            if not line.startswith("[trace]") or "native_class=" in line or "child_disposed" in line:
                print(line)
        result.check_returncode()
        check_vaults(result.stdout, 2)
        assert result.stdout.count("[trace] child_disposed pending=0 queued=0 open=false") == 1


def check_vaults(output, count):
    handles = [line for line in output.splitlines() if "native_class=stoatmd/native.Vault " in line]
    assert len(handles) == count, handles
    for line in handles:
        counts = dict(field.split("=") for field in line.split()[2:])
        assert int(counts["created"]) > 0 and counts["created"] == counts["dropped"], line
        # One long-lived vault plus the temporary reader preference handle.
        assert 1 <= int(counts["peak"]) <= 2, line
    assert "leaked" not in output and "[QuickJS timer error]" not in output


def failed_save(root, target):
    """Force an atomic save to fail, then retry without replacing the editor."""
    print(f"== mymd failed autosave {target.name} ==", flush=True)
    vault = root / "vault"
    data = root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    note = vault / "note.md"
    note.write_text("# Local\n")
    (vault / "sync").mkdir()
    ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault", "--expect-text", "note"]
    saved = r'document-editor {"expect":"# Local\n草稿 桜"}'
    steps = [*ready, "--editor", r'document-editor {"expect":"# Local\n","select":[8,8]}',
             "--editor", r'document-editor {"insert":"草稿","expect":"# Local\n草稿"}',
             "--advance-ms", "700", "--await-native", "5000", "--expect-absent", "Saved",
             "--expect-id", "workspace-status", "--expect-text-contains", "os error 13",
             "--editor", r'document-editor {"expect":"# Local\n草稿"}', "--press-id", "sidebar-row-sync",
             "--await-text", "10000 writable", "--editor", r'document-editor {"insert":" 桜"}',
             "--advance-ms", "700", "--await-native", "5000", "--expect-text", "Saved", "--editor", saved]
    retry_write(root, target, steps, b"# Local\n")
    assert note.read_bytes() == "# Local\n草稿 桜".encode()
    assert not list(vault.glob(".stoatmd-write-*"))
    target.run(root, *ready, "--editor", saved)


def switch_during_save(root, target):
    """Type once more after the first write starts, then immediately open another note."""
    print(f"== mymd switch during autosave {target.name} ==", flush=True)
    vault = root / "vault"
    data = root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    note, other = vault / "note.md", vault / "other.md"
    note.write_text("# Local\n")
    other.write_text("# Other\n")
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault"]
    # Advance the virtual clock to the first autosave without pumping the
    # native reply. The extra edit lands before JS acknowledges the write.
    # flushSave checks again after a 10 ms timer when the writer is busy.
    edited = r'document-editor {"expect":"# Local\n初稿 🍎"}'
    target.run(root, *ready, "--press-id", "sidebar-row-note.md", "--await-native", "5000",
        "--editor", r'document-editor {"expect":"# Local\n","select":[8,8]}',
        "--editor", r'document-editor {"insert":"初稿"}', "--advance-ms", "700",
        "--expect-text", "Saving…", "--editor", r'document-editor {"insert":" 🍎"}', "--editor", edited,
        "--press-id", "sidebar-row-other.md", "--await-native", "5000",
        "--advance-ms", "20", "--await-native", "5000",
        "--editor", r'document-editor {"expect":"# Other\n"}', "--advance-ms", "900", "--await-native", "5000",
        "--editor", r'document-editor {"expect":"# Other\n"}')
    assert note.read_bytes() == "# Local\n初稿 🍎".encode() and other.read_bytes() == b"# Other\n"
    assert json.loads(prefs.read_text())["vault.lastNote:" + str(vault)] == other.name
    target.run(root, *ready, "--editor", r'document-editor {"expect":"# Other\n"}',
        "--press-id", "sidebar-row-note.md", "--await-native", "5000", "--editor", edited)


def interrupted_save(root, target):
    """Fail a native staging write inside a UTF-8 code point, then reopen."""
    print(f"== mymd interrupted write {target.name} ==", flush=True)
    vault = root / "vault"
    data = root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    (data / "storage.json").write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    note = vault / "note.md"
    original = "# Local\n" + "z" * 4087
    draft = original + "草稿 桜"
    note.write_text(original)
    startup = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault",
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
    subprocess.run([sys.executable, "-c", limited, *target.command(root), *startup, *save, "--expect-absent", "Saved",
                    "--expect-id", "workspace-status", "--expect-text-contains", f"os error {errno.EFBIG}",
                    *check], timeout=30, check=True, **target.options(root))
    assert note.read_bytes() == original.encode() and not list(vault.glob(".stoatmd-write-*"))
    # A hard stop can leave an incomplete hidden sibling. Simulate that disk
    # state separately. Neither opening nor saving should consume that file.
    orphan = vault / ".stoatmd-write-AB1234"
    partial = draft.encode()[:4096]
    orphan.write_bytes(partial)
    target.run(root, *startup, "--expect-absent", orphan.name, *save, "--expect-text", "Saved", *check)
    assert note.read_bytes() == draft.encode() and orphan.read_bytes() == partial
    assert list(vault.glob(".stoatmd-write-*")) == [orphan]


def external_change(root, target):
    """Let the original mymd watcher and conflict handler observe another writer."""
    print(f"== mymd external changes {target.name} ==", flush=True)
    vault = root / "vault"
    data = root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    note = vault / "external.md"
    note.write_text("# Original\n")
    flags = target.command(root)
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

    with subprocess.Popen(flags + steps, **target.options(root)) as proc:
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
    assert note.read_bytes() == "# Changed 桜\n".encode()
    assert (vault / "reload.md").read_bytes() == b"# Disk\n"
    assert (vault / "keep.md").read_bytes() == "草稿 # Incoming\n".encode()
    target.run(root, "--await-native", "5000", "--editor", 'document-editor {"expect":"草稿 # Incoming\\n"}')


def paired_settings(root, target):
    """Use both original App.tsx entry points with live requests and isolated storage."""
    print(f"== mymd paired engines {target.name} ==", flush=True)
    vault, data = root / "vault", root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    (vault / "test.md").write_text("# document")
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en", "prefs.uiFontSize": "14"}))
    ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault"]
    choose = ["--choose-menu", '{"path":["StoatMD","Settings…"]}']
    child = ["--switch-engine", "child", "--await-native", "5000"]
    parent = ["--switch-engine", "main", "--advance-ms", "55", "--await-native", "5000"]
    mono = ["--expect-menu", '{"path":["View","Document colors","Monochrome"],"checked":true}']
    dismiss = ["--key", "escape", *child, "--expect-no-id", "settings-window", *parent]
    cycle = [*choose, *child, "--expect-id", "settings-window", "--expect-no-id", "ui-font-size", *dismiss]
    target.settings_trace(root, *ready, *choose, *child,
        "--expect-id", "settings-window", "--expect-style", 'text:"Monochrome" fontBold false',
        "--press-id", "render-mode-monochrome", "--press-id", "settings-tab-font",
        "--press-id", "ui-font-size-inc", *parent, *mono,
        *child, "--expect-id", "ui-font-size", "--expect-text", "15",
        "--press-id", "settings-tab-appearance", "--expect-style", 'text:"Monochrome" fontBold true',
        *parent, "--choose-menu", '{"path":["View","Document colors","Color"]}',
        *child, "--expect-style", 'text:"Monochrome" fontBold false',
        "--press-id", "settings-tab-font", "--key", "escape", *child, "--expect-no-id", "settings-window",
        *parent, *choose, *child, "--expect-id", "settings-window", "--expect-no-id", "ui-font-size",
        "--press-id", "render-mode-monochrome", *parent, *mono, *child, *dismiss, *cycle, *cycle)
    saved = json.loads(prefs.read_text())
    assert saved["prefs.uiFontSize"] == "15" and saved["prefs.renderMode"] == "monochrome"
    # Also tear down with the child open. The owner's cleanup must close it.
    target.settings_trace(root, *ready, *mono, *choose, *child,
        "--expect-style", 'text:"Monochrome" fontBold true',
        "--press-id", "settings-tab-font", "--expect-id", "ui-font-size", "--expect-text", "15")


def composition(root, target):
    """Marked text stays local, committed text reaches both preview and disk."""
    vault, data = root / "vault", root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    note = vault / "日記.md"
    original = "# Diary\n\n"
    note.write_bytes(original.encode())
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    draft = original + "你好 桜 🍎 e\u0301"
    ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault"]

    def editor(**check):
        return ["--editor", "document-editor " + json.dumps(check)]

    target.run(root, *ready, *editor(expect=original, select=[9, 9]), *editor(mark="ni", marked=True),
               "--advance-ms", "800", "--await-native", "5000", "--expect-absent", "Saved",
               *editor(mark="你", marked=True), *editor(insert="你好", marked=False),
               *editor(insert=draft[len(original)+2:], expect=draft),
               "--press-id", "mode-split", "--advance-ms", "300", "--expect-text", draft[len(original):],
               "--advance-ms", "400", "--await-native", "5000", "--expect-text", "Saved")
    assert note.read_bytes() == draft.encode(), "committed UTF-8 bytes changed"
    assert not list(vault.glob(".stoatmd-write-*"))
    assert json.loads(prefs.read_text())["vault.lastNote:" + str(vault)] == note.name
    (vault / "newer.md").write_bytes(b"# Do not select\n")
    target.run(root, *ready, "--expect-text", "newer", *editor(expect=draft))

def retry_write(root, target, steps, original):
    vault = root / "vault"
    note = vault / "note.md"
    prefs = root / "data/storage.json"
    # The native vault creates its temporary file beside the original note.
    vault.chmod(0o500)
    try:
        with subprocess.Popen([*target.command(root), *steps], **target.options(root)) as proc:
            try:
                # Expanding sync persists a preference after the failure checks.
                # Only then restore writes and wake the app via its own watcher.
                end = time.monotonic() + 10
                while "vault.expandedFolders:" + str(vault) not in json.loads(prefs.read_text()):
                    if proc.poll() is not None or time.monotonic() >= end:
                        raise RuntimeError("save failure recovery did not reach retry")
                    time.sleep(0.01)
                assert note.read_bytes() == original and not list(vault.glob(".stoatmd-write-*"))
                assert json.loads(prefs.read_text())["vault.lastNote:" + str(vault)] == note.name
                vault.chmod(0o700)
                (vault / "writable.md").write_text("# Ready\n")
                if proc.wait(timeout=15):
                    raise RuntimeError("retry failed")
            finally:
                if proc.poll() is None:
                    proc.kill()
    finally:
        vault.chmod(0o700)

def save_boundary(root, target, route, case, guarded=False):
    """Require the latest bytes before allowing a destructive transition."""
    vault, data = root / "vault", root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    note, other = vault / "note.md", vault / "other.md"
    original = b"# Note\n"
    note.write_bytes(original)
    other.write_bytes(b"# Other\n")
    (vault / "sync").mkdir()
    prefs = data / "storage.json"
    key = "vault.lastNote:" + str(vault)
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en", key: note.name}))
    ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault"]
    draft = "晚安# Note\n"

    def editor(**state):
        return ["--editor", "document-editor " + json.dumps(state)]

    steps = [*ready, *editor(expect=original.decode(), select=[0, 0]), *editor(insert="晚安", expect=draft)]
    if case == "busy":
        draft = "晚安 🍎# Note\n"
        steps.extend(["--advance-ms", "700", "--expect-text", "Saving…", *editor(insert=" 🍎", expect=draft)])
    else:
        steps.extend(["--advance-ms", "200"])
    switch = route == "switch"
    if switch:
        action = ["--press-id", "sidebar-row-other.md"]
        accepted = editor(expect="# Other\n")
    else:
        request = {"event": "quitRequest", "system": True} if route == "system" else {"event": route}
        action = ["--desktop-event", json.dumps(request)]
        state = dict(quit=True, hidden=route == "closePress", pendingQuit="none")
        if guarded:
            state["approvedSystemQuit"] = route == "system"
        accepted = ["--expect-desktop", json.dumps(state)]
    action.extend(["--await-native", "5000", "--advance-ms", "20", "--await-native", "5000"])
    steps.extend(action)
    if case == "failed":
        steps.extend(["--expect-desktop", '{"quit":false,"hidden":false,"pendingQuit":"none"}',
                      *editor(expect=draft), "--expect-text-contains", f"os error {errno.EACCES}",
                      "--press-id", "sidebar-row-sync", "--await-text", "10000 writable",
                      *editor(expect=draft), *action, *accepted])
        retry_write(root, target, steps, original)
    else:
        target.run(root, *steps, *accepted)
    actual = note.read_bytes()
    assert actual == draft.encode(), f"disk has {actual!r}, expected {draft.encode()!r}"
    assert other.read_bytes() == b"# Other\n" and not list(vault.glob(".stoatmd-write-*"))
    assert json.loads(prefs.read_text())[key] == (other.name if switch else note.name)
    reopen = [*editor(expect="# Other\n"), "--press-id", "sidebar-row-note.md", "--await-native", "5000"] if switch else []
    target.run(root, *ready, *reopen, *editor(expect=draft))


def recent_external_write(root, target):
    """Race another writer inside MacShell's 4 s self-notification filter."""
    vault, data = root / "vault", root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    note = vault / "note.md"
    note.write_bytes(b"# Note\n")
    (vault / "sync").mkdir()
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault"]
    remote = "# External 桜\n"
    restored = "document-editor " + json.dumps({"expect": remote})
    steps = [*ready, "--editor", 'document-editor {"select":[0,0],"insert":"甲"}',
             "--advance-ms", "700", "--await-native", "5000", "--expect-text", "Saved",
             "--editor", r'document-editor {"insert":"乙","expect":"甲乙# Note\n"}',
             "--press-id", "sidebar-row-sync", "--await-alert", "5000 File changed on disk",
             "--editor", r'document-editor {"expect":"甲乙# Note\n"}',
             "--answer-alert", '{"title":"File changed on disk","action":"reload"}',
             "--await-native", "5000", "--editor", restored]
    with subprocess.Popen([*target.command(root), *steps], **target.options(root)) as proc:
        try:
            # Expanding the folder acknowledges both the save result (including
            # its mtime) and the second editor input before another writer races.
            end = time.monotonic() + 30
            while "vault.expandedFolders:" + str(vault) not in json.loads(prefs.read_text()):
                if proc.poll() is not None or time.monotonic() >= end:
                    raise RuntimeError("first atomic save not observed")
                time.sleep(0.01)
            assert note.read_bytes() == "甲# Note\n".encode()
            first = note.stat().st_mtime_ns
            note.write_bytes(remote.encode())
            if first // 1_000_000 == note.stat().st_mtime_ns // 1_000_000:
                os.utime(note, ns=(first, first + 1_000_000))
            if proc.wait(timeout=30):
                raise RuntimeError("external overwrite conflict was not resolved")
        finally:
            if proc.poll() is None:
                proc.kill()
    assert note.read_bytes() == remote.encode() and not list(vault.glob(".stoatmd-write-*"))
    target.run(root, *ready, "--editor", restored)
