"""Check callback lifetimes with a trusted NSH probe built by build_native.py."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path)
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
app = [args.bin.resolve(), "--native", args.plugin.resolve(strict=True)]


def run(*steps):
    subprocess.run([*app, *steps], check=True, timeout=30)


def check_reads(root):
    """A native model loader needs both the app declaration and the host grant."""
    home = root / "home"
    models = home / "models"
    models.mkdir(parents=True)
    model = models / "桜.livliv"
    sibling = home / "private.txt"
    outside = root / "outside"
    for file in (model, sibling, outside):
        file.write_text("test")
    link = models / "link"
    link.symlink_to(outside)
    entry = root / "App.ts"
    archive = root / "read.nshbc"
    for grants, expected in [([], False), (["${homeDir}/models", str(outside)], True)]:
        (root / "nsh.json").write_text(json.dumps({"capabilities": {"fs": {"read": grants}}}))
        checks = [f"Calls.readable({json.dumps(str(path))})" for path in (model, sibling, outside, link)]
        entry.write_text('import { createText, insert } from "nsh";\n'
                         'import { Calls } from "callback-probe";\n'
                         'insert(1, createText([' + ", ".join(checks) + '].join(",")));\n')
        run("--compile", entry, "-o", archive)
        for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
            run("--headless", mode, source, "--home-dir", home, "--expect-text",
                ("true" if expected else "false") + ",false,false,false")
            run("--headless", mode, source, "--expect-text", "false,false,false,false")


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    check_reads(root / "grants")
    project = root / "src"
    project.mkdir()
    entry = project / "App.ts"
    archive = root / "callbacks.nshbc"
    shutil.copy(repo / "tests/native/callbacks/App.ts", entry)
    ops = project / "ModuleOps.ts"
    shutil.copy(repo / "tests/native/callbacks/ModuleOps.ts", ops)
    # Only the menu/tray probe needs application control. Keep the paired
    # VM test unprivileged so closing its own window exercises that boundary.
    dialogs = project / "menus" / "Dialogs.tsx"
    dialogs.parent.mkdir()
    (dialogs.parent / "nsh.json").write_text(
        '{"capabilities":{"application":true,"windows":{"kinds":["panel"]}}}')
    dialog_archive = root / "dialogs.nshbc"
    shutil.copy(repo / "tests/native/callbacks/Dialogs.tsx", dialogs)
    shutil.copy(args.plugin.with_suffix(".d.ts"), project)
    subprocess.run([app[0], "check", project, "--", "--skipLibCheck", "false"], check=True, timeout=30)
    window = json.dumps(dict(module="callback-probe", name="Panel", channel="settings", flag="child"))
    allowed = root / "ops.nshbc"
    denied = root / "denied.nshbc"
    manifest = project / "nsh.json"
    flags = ["--headless", "--home-dir", root, "--data-dir", root]
    manifest.write_text('{"capabilities":{"clipboard":false}}')
    run("--compile", ops, "-o", denied)
    run(*flags, "--tsx", ops, "--host-params", '{"denied":true}', "--await-native", "5000", "--expect-text", "denied")
    run(*flags, "--tsx", ops, "--host-params", '{"writes":true,"denied":true}',
        "--await-text", "3000 Failed Failed denied")
    manifest.write_text('{"capabilities":{"clipboard":true,"windows":{"kinds":["panel"]}}}')
    run("--compile", ops, "-o", allowed)
    run("--compile", dialogs, "-o", dialog_archive)
    run("--compile", entry, "-o", archive)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        run("--headless", mode, source, "--home-dir", root, "--data-dir", root,
            "--await-native", "5000", "--expect-text", "callbacks passed")
        module_source = ops if mode == "--tsx" else allowed
        run(*flags, mode, module_source, "--await-native", "5000", "--expect-text", "module ops passed")
        for params, expected in [
            ({"writes": True}, "Written Written two"),
            ({"writes": True, "quota": True}, "Written Failed one"),
        ]:
            run(*flags, mode, module_source, "--host-params", json.dumps(params),
                "--await-text", "3000 " + expected)
        run(*flags, mode, module_source, "--host-params", '{"deferred":true}',
            "--await-text", "3000 deferred Ok(true) Ok(true)")
        run(*flags, mode, module_source, "--app-window", window, "--host-params", '{"threaded":true}',
            "--await-child-close", "5000")
        run(*flags, mode, dialogs if mode == "--tsx" else dialog_archive,
            "--click-id", "open", "--click-id", "side-ask", "--click-id", "main-ask",
            "--await-alert", "id:side 1000 side", "--await-alert", "1000 main",
            "--answer-alert", '{"title":"main","key":"return","expectDisabled":true}',
            "--answer-alert", '{"title":"main","key":"return","value":"桜"}',
            "--await-text", "2000 ready main=1/桜",
            "--answer-alert", 'id:side {"title":"side","key":"escape"}',
            "--await-text", "2000 ready main=1/桜 side=0/",
            "--answer-alert", '{"title":"mainSheet","action":"1"}',
            "--await-text", "2000 ready main=1/桜 side=0/ mainSheet=1/-",
            "--answer-alert", '{"title":"JS","key":"return"}',
            "--answer-alert", 'id:side {"title":"sideSheet","key":"escape"}',
            "--await-text", "2000 ready main=1/桜 side=0/ mainSheet=1/- JS=ok sideSheet=0/-",
            "--click-id", "side-ask", "--click-id", "close",
            "--await-text", "2000 ready main=1/桜 side=0/ mainSheet=1/- JS=ok sideSheet=0/- side=-1/- sideSheet=-1/-",
            "--click-id", "open", "--click-id", "side-ask", "--await-alert", "id:side 1000 side",
            "--click-id", "retract", "--await-alert", "1000 keep",
            "--await-text", "2000 active=-1/- queued=-1/- end",
            "--answer-alert", '{"title":"keep","action":"1"}',
            "--await-alert", "1000 last", "--answer-alert", '{"title":"last","key":"escape"}',
            "--await-text", "2000 active=-1/- queued=-1/- keep=1/- last=0/- end",
            "--await-alert", "id:side 1000 side",
            "--click-id", "dark", "--await-text", "2000 settings true zh-Hans-CN",
            "--expect-text", "dark zh-Hans-CN", "--expect-desktop", '{"appearance":"dark"}',
            "--expect-desktop", '{"window":"side","appearance":"dark"}',
            "--expect-menu", '{"path":["编辑","撤销"],"role":"undo","key":"z","mods":8}',
            "--expect-menu", '{"path":["窗口","关闭"],"role":"close"}',
            "--expect-menu", '{"path":["Probe","显示全部"],"role":"showAll"}',
            "--expect-menu", '{"path":["Probe","Custom hide"],"role":"hide"}',
            "--expect-desktop", '{"tray":true,"path":["粘贴"],"role":"paste"}',
            "--click-id", "light", "--await-text", "2000 settings false zh-Hans-CN",
            "--expect-text", "light zh-Hans-CN", "--click-id", "japanese",
            "--await-text", "2000 settings false ja-JP", "--expect-menu", '{"path":["編集","やり直す"],"role":"redo"}',
            "--expect-desktop", '{"tray":true,"path":["ペースト"],"role":"paste"}',
            "--click-id", "traditional", "--await-text", "2000 settings false zh-TW",
            "--expect-menu", '{"path":["視窗","關閉"],"role":"close"}',
            "--click-id", "fallback", "--await-text", "2000 settings false fi-FI",
            "--expect-menu", '{"path":["Edit","Copy"],"role":"copy"}',
            "--choose-menu", '{"path":["Probe","Choose"]}', "--expect-text", "settings chosen",
            "--click-id", "reset",
            "--await-text", "2000 settings reset", "--expect-text", "initial locale", "--expect-desktop", '{"appearance":"system"}',
            "--click-id", "dark", "--await-text", "2000 settings true zh-Hans-CN",
            "--system-scheme", "light", "--system-locale", "fr_FR", "--expect-text", "dark zh-Hans-CN",
            "--expect-menu", '{"path":["编辑","撤销"],"role":"undo"}',
            "--click-id", "reset", "--await-text", "2000 settings reset", "--expect-text", "light fr-FR",
            "--expect-menu", '{"path":["Édition","Copier"],"role":"copy"}')
        if mode == "--tsx":
            shutil.rmtree(project)
    run(*flags, "--bytecode", denied, "--host-params", '{"writes":true,"denied":true}',
        "--await-text", "3000 Failed Failed denied")
    run(*flags, "--bytecode", denied, "--host-params", '{"denied":true}',
        "--await-native", "5000", "--expect-text", "denied")
