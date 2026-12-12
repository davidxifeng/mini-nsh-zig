"""Verify mymd quit requests against a private vault and the real native adapter."""
import argparse
import errno
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path)
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--mymd", type=Path, default=repo.parent / "mymd")
parser.add_argument("--with-fix", action="store_true", help="apply the proposed change in the temporary copy only")
routes = ["quitRequest", "closePress", "system"]
parser.add_argument("--event", choices=routes, help="exercise only one route")
args = parser.parse_args()
app = [args.bin.resolve(), "--native", args.plugin.resolve(strict=True)]


def exercise(root, mode, source, event, case):
    vault = root / "vault"
    data = root / "data"
    vault.mkdir(parents=True)
    data.mkdir()
    note = vault / "note.md"
    note.write_text("# Note\n")
    (data / "storage.json").write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en"}))
    flags = [*app, "--headless", mode, source, "--home-dir", root, "--data-dir", data,
             "--viewport", "1120x760", "--await-native", "5000", "--expect-window-title", "StoatMD — vault"]
    draft = "# Note\n晚安"
    steps = ["--editor", r'document-editor {"select":[7,7],"insert":"晚安","expect":"# Note\n晚安"}']
    if case == "busy":
        draft += " 🍎"
        steps.extend(["--advance-ms", "700", "--expect-text", "Saving…",
                      "--editor", r'document-editor {"insert":" 🍎","expect":"# Note\n晚安 🍎"}'])
    else:
        steps.extend(["--advance-ms", "200"])
    request = {"event": "quitRequest", "system": True} if event == "system" else {"event": event}
    quit_event = ["--desktop-event", json.dumps(request)]
    failed = case == "failed"
    steps.extend([*quit_event, "--await-native", "5000", "--advance-ms", "20", "--await-native", "5000"])
    if failed:
        steps.extend(["--expect-desktop", '{"quit":false,"hidden":false,"pendingQuit":"none"}', "--expect-text-contains", f"os error {errno.EACCES}",
                      "--editor", r'document-editor {"expect":"# Note\n晚安"}'])
    else:
        # Explicit app quit leaves the panel in place, closing the last
        # window hides it and triggers the default last-window quit.
        state = {"quit": True, "hidden": event == "closePress", "pendingQuit": "none"}
        if args.with_fix:
            state["approvedSystemQuit"] = event == "system"
        steps.extend(["--expect-desktop", json.dumps(state)])
    if failed:
        vault.chmod(0o500)
    try:
        subprocess.run([*flags, *steps], timeout=30, check=True)
    finally:
        if failed:
            vault.chmod(0o700)
    expected = "# Note\n" if failed else draft
    if note.read_text() != expected:
        raise AssertionError(f"{mode} {event} {case}: disk has {note.read_text()!r}, expected {expected!r}")
    assert not list(vault.glob(".stoatmd-write-*"))
    subprocess.run([*flags, "--editor", "document-editor " + json.dumps({"expect": expected})],
                   timeout=30, check=True)
    print(mode, event, case, "passed", flush=True)


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp).resolve()
    project = root / "project"
    project.mkdir()
    for name in ("App.tsx", "nsh.json", "theme.json"):
        shutil.copyfile(args.mymd / name, project / name)
    for name in ("src", "locales", "assets"):
        shutil.copytree(args.mymd / name, project / name)
    if args.with_fix:
        subprocess.run(["git", "apply", "--no-index", repo / "docs/patches/mymd-quit-save.patch"],
                       cwd=project, check=True)
    entry = project / "App.tsx"
    archive = root / "notes.nshbc"
    subprocess.run([*app, "--compile", entry, "-o", archive], timeout=30, check=True)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        if mode == "--bytecode":
            shutil.rmtree(project)
        for event in ([args.event] if args.event else routes):
            for case in ("pending", "busy", "failed"):
                exercise(root / mode / event / case, mode, source, event, case)
