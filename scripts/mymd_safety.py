"""Run the mymd acceptance matrix without using a user's vault or ordering windows."""
import argparse
import json
from functools import partial
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from mymd_notebook import (Target, WINDOW, composition, external_change, failed_save, interrupted_save,
                           paired_settings, recent_external_write, save_boundary, switch_during_save)
from mymd_reload import reload_source
from upstream_cases import revision, sha256

REPO = Path(__file__).resolve().parents[1]
CHECKS = (composition, external_change, failed_save, interrupted_save, switch_during_save, paired_settings,
          recent_external_write)

PATCH = REPO / "docs/patches/mymd-quit-save.patch"
ROUTES = ("quitRequest", "closePress", "system")


def stage(source, project, with_fix=False):
    project.mkdir()
    for name in ("App.tsx", "nsh.json", "theme.json"):
        shutil.copyfile(source / name, project / name)
    for name in ("src", "locales", "assets"):
        shutil.copytree(source / name, project / name)
    if with_fix:
        subprocess.run(["git", "apply", "--no-index", PATCH], cwd=project, check=True)


def targets(root, project, binary, plugin):
    """Package while sources exist. Never pass a source or adapter path to the moved app."""
    entry = project / "App.tsx"
    cli = (binary, "--native", plugin, "--app-window", WINDOW)
    yield Target("tsx", (*cli, "--tsx", entry))
    original = root / "build/Notes.app"
    subprocess.run([sys.executable, REPO / "scripts/package_macos.py", entry, "--bin", binary,
                    "--native", plugin, "--app-window", WINDOW, "-o", original], check=True, timeout=90)
    archive = root / "detached.nshbc"
    shutil.copyfile(original / "Contents/Resources/App.nshbc", archive)
    moved = root / "移動 先/Notes.app"
    moved.parent.mkdir()
    original.rename(moved)
    shutil.rmtree(project)
    yield Target("bytecode", (*cli, "--bytecode", archive))
    archive.unlink()
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", moved], check=True)
    yield Target("bundle", (moved / "Contents/MacOS/mini-nsh-app",))


def main(quit_only=False):
    checks = {} if quit_only else {f.__name__: f for f in CHECKS}
    if not quit_only:
        checks["switch_failed"] = partial(save_boundary, route="switch", case="failed")
    for route in ROUTES:
        for case in ("pending", "busy", "failed"):
            checks[route + "_" + case] = partial(save_boundary, route=route, case=case)
    if not quit_only:
        checks["reload_source"] = reload_source
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("plugin", type=Path)
    parser.add_argument("--mymd", type=Path, default=REPO.parent / "mymd")
    parser.add_argument("--bin", type=Path, default=REPO / "zig-out/bin/mini-nsh-zig")
    select = parser.add_mutually_exclusive_group()
    if not quit_only:
        select.add_argument("--notebook", action="store_true", help="run the notebook workflows and source reload")
    select.add_argument("--case", choices=checks)
    select.add_argument("--event", choices=ROUTES)
    parser.add_argument("--with-fix", action="store_true", help="patch the temporary application copy only")
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    if not quit_only and args.notebook:
        checks = {name: f for name, f in checks.items() if f in (*CHECKS, reload_source)}
    binary, plugin = args.bin.resolve(strict=True), args.plugin.resolve(strict=True)
    results = []
    report = dict(version=2, patch_sha256=sha256(PATCH) if args.with_fix else None,
                  revision=revision(REPO), mymd=revision(args.mymd),
                  binary_sha256=sha256(binary), adapter_sha256=sha256(plugin),
                  entry_sha256=sha256(args.mymd / "App.tsx"), results=results)
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        project = root / "project"
        stage(args.mymd, project, args.with_fix)
        for target in targets(root, project, binary, plugin):
            for name, check in checks.items():
                if check is reload_source and target.name != "tsx":
                    continue
                if (args.case and args.case != name) or (args.event and not name.startswith(args.event + "_")):
                    continue
                row = dict(mode=target.name, case=name, status="pass")
                print(f"== {target.name} / {name} ==", flush=True)
                try:
                    if check is reload_source:
                        check(root / target.name / name, target, project)
                    elif name.startswith(ROUTES):
                        check(root / target.name / name, target, guarded=args.with_fix)
                    else:
                        check(root / target.name / name, target)
                except (AssertionError, OSError, RuntimeError, subprocess.SubprocessError) as err:
                    reason = f"headless check exited {err.returncode}" if isinstance(err, subprocess.CalledProcessError) else str(err)
                    row.update(status="fail", reason=reason or type(err).__name__)
                    case_root = root / target.name / name
                    if (case_root / "vault/note.md").is_file():
                        row["note_hex"] = (case_root / "vault/note.md").read_bytes().hex()
                        row["selected"] = json.loads((case_root / "data/storage.json").read_text()).get(
                            "vault.lastNote:" + str(case_root / "vault"))
                    print("FAIL", row["reason"], flush=True)
                results.append(row)
            if args.case == "reload_source":
                break
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    passed = sum(row["status"] == "pass" for row in results)
    print(f"mymd {passed}/{len(results)} passed")
    return int(passed != len(results))


if __name__ == "__main__":
    raise SystemExit(main())
