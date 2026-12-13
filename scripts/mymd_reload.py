"""Observe the current offscreen editor across actual dependency rebuilds."""
import json
import subprocess
import time

from mymd_notebook import check_vaults


def reload_source(root, target, project):
    vault, data = root / "vault", root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    note = vault / "日記.md"
    initial = "# Original\n"
    saved = "晚安 " + initial
    changed = "# Disk 桜\n"
    final = "# Final 🍎\n"
    note.write_bytes(initial.encode())
    prefs = data / "storage.json"
    prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    # The UI thread observes mounted NSTextViews, never an engine tree owned
    # by another thread. A fresh mount must clear the actual error overlay.
    sequence = [
        dict(text=initial, edit=dict(select=[0, 0], insert="晚安 ", expect=saved)),
        dict(text=saved, overlay=True),
        dict(text=changed, overlay=True),
        dict(text=changed, replaced=True),
        dict(text=final),
        dict(text=final, replaced=True),
    ]
    flags = [*target.command(root), "--trace", "--watch", "--watch-editor", json.dumps(sequence)]
    dependency = project / "src/ui/readerWidth.ts"
    source = dependency.read_text()
    log = root / "reload.log"
    with log.open("w") as stream, subprocess.Popen(flags, stdout=stream, stderr=stream, **target.options(root)) as proc:
        def wait(marker, timeout=12):
            end = time.monotonic() + timeout
            while marker not in log.read_text():
                if proc.poll() is not None or time.monotonic() >= end:
                    raise RuntimeError(f"reload did not reach {marker}")
                time.sleep(0.01)

        def replace(value):
            staged = dependency.with_suffix(".new")
            staged.write_text(source + "\n" + value + "\n")
            staged.replace(dependency)

        try:
            wait("watch_editor=1 ", timeout=60)
            replace("export const broken = ;")
            wait("Keeping the current UI.")
            wait("watch_editor=2 ")
            # A compile error must leave the pending autosave alive.
            end = time.monotonic() + 5
            while note.read_bytes() != saved.encode():
                if time.monotonic() >= end:
                    raise RuntimeError("pending edit lost during build failure")
                time.sleep(0.01)
            # MacShell suppresses notifications for this path for 4 s after
            # its own save. Test the old watcher's delivery beyond that window.
            external_at = time.monotonic() + 4.25
            replace('throw new Error("rejected reader dependency");')
            wait("Paired reload rejected: JsEvalFailed")
            assert note.read_bytes() == saved.encode()
            time.sleep(max(0, external_at - time.monotonic()))
            note.write_bytes(changed.encode())
            wait("watch_editor=3 ")
            replace("export const revision = 2;")
            wait("watch_editor=4 ")
            note.write_bytes(final.encode())
            wait("watch_editor=5 ")
            replace("export const revision = 3;")
            assert proc.wait(timeout=10) == 0
        finally:
            if proc.poll() is None:
                proc.kill()
            proc.wait(timeout=5)
            dependency.write_text(source)
            output = log.read_text()
            for line in output.splitlines():
                if not line.startswith("[trace]") or "native_class=" in line or "build=" in line:
                    print(line[:250])
    assert "rejected reader dependency" in output and "readerWidth.ts:" in output
    assert output.count("Paired reload rejected") == 1 and output.count("Paired reload committed") == 2
    assert "watch_editor=6 " in output and "trigger=reload" in output
    check_vaults(output, 3)
    assert note.read_bytes() == final.encode() and not list(vault.glob(".stoatmd-write-*"))
    assert json.loads(prefs.read_text())["vault.lastNote:" + str(vault)] == note.name
    target.run(root, "--await-native", "5000", "--editor", "document-editor " + json.dumps(dict(expect=final)))
