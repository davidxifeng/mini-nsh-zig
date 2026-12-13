"""Run the mymd acceptance matrix without using a user's vault or ordering windows."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from mymd_notebook import (Target, WINDOW, composition, external_change, failed_save, interrupted_save,
                           paired_settings, switch_during_save)
from upstream_cases import revision, sha256

REPO = Path(__file__).resolve().parents[1]
CHECKS = (composition, external_change, failed_save, interrupted_save, switch_during_save, paired_settings)


def stage(source, project):
    project.mkdir()
    for name in ("App.tsx", "nsh.json", "theme.json"):
        shutil.copyfile(source / name, project / name)
    for name in ("src", "locales", "assets"):
        shutil.copytree(source / name, project / name)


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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("plugin", type=Path)
    parser.add_argument("--mymd", type=Path, default=REPO.parent / "mymd")
    parser.add_argument("--bin", type=Path, default=REPO / "zig-out/bin/mini-nsh-zig")
    parser.add_argument("--case", choices=[f.__name__ for f in CHECKS])
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    binary, plugin = args.bin.resolve(strict=True), args.plugin.resolve(strict=True)
    results = []
    report = dict(version=1, revision=revision(REPO), mymd=revision(args.mymd),
                  binary_sha256=sha256(binary), adapter_sha256=sha256(plugin),
                  entry_sha256=sha256(args.mymd / "App.tsx"), results=results)
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        project = root / "project"
        stage(args.mymd, project)
        for target in targets(root, project, binary, plugin):
            for check in CHECKS:
                if args.case and args.case != check.__name__:
                    continue
                row = dict(mode=target.name, case=check.__name__, status="pass")
                print(f"== {target.name} / {check.__name__} ==", flush=True)
                try:
                    check(root / target.name / check.__name__, target)
                except (AssertionError, OSError, RuntimeError, subprocess.SubprocessError) as err:
                    row.update(status="fail", reason=str(err) or type(err).__name__)
                    print("FAIL", row["reason"], flush=True)
                results.append(row)
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    passed = sum(row["status"] == "pass" for row in results)
    print(f"mymd {passed}/{len(results)} passed")
    return int(passed != len(results))


if __name__ == "__main__":
    raise SystemExit(main())
