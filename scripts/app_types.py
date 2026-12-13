"""Strict TypeScript diagnostics for the three macOS application snapshots.

Only stage source, imported JSON and generated declarations. The check never
writes to the original projects or runs their app or native libraries.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
PROJECTS = ("sakura", "livliv-nsh", "mymd")


def adapters_for(name, paths):
    # Match each application's declared dependencies and bundle recipe.
    mymd, bridge, sakura, livliv = paths
    return {"mymd": [mymd], "sakura": [bridge, sakura, livliv], "livliv-nsh": [livliv]}[name]


def sources(source, target):
    for path in source.rglob("*"):
        if path.suffix not in (".tsx", ".ts", ".json") or path.name.endswith((".test.ts", ".test.tsx", ".d.ts")):
            continue
        dest = target / path.relative_to(source)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(path, dest)


def stage(name, root, apps, adapters):
    app = apps / name
    shutil.copyfile(app / "App.tsx", root / "App.tsx")
    for folder in ("src", "locales"):
        sources(app / folder, root / folder)
    manifest = app / "nsh.json"
    if manifest.exists():
        shutil.copyfile(manifest, root / manifest.name)
        theme = json.loads(manifest.read_text()).get("theme")
        if theme:
            dest = root / theme
            if not dest.resolve().is_relative_to(root.resolve()) or not (app / theme).resolve().is_relative_to(app.resolve()):
                raise ValueError(f"External theme {theme}")
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(app / theme, dest)
    for adapter in adapters:
        shutil.copy(adapter.with_suffix(".d.ts"), root)
    if name == "mymd":
        return
    # TypeScript replaces the entire inherited paths table when adding a
    # package mapping. Keep the CLI's generated bindings for the JSX runtime.
    package = apps / "livliv-nsh/ext/livliv-nsh-native"
    sources(package / "tsx", root / "tsx")
    exports = json.loads((package / "nsh.json").read_text())["exports"]
    paths = {"nsh": ["./.nsh/types/nsh/index.d.ts"], "nsh/jsx-runtime": ["./.nsh/types/nsh/jsx-runtime.d.ts"]}
    for key, value in exports.items():
        if not (root / value).resolve().is_relative_to(root.resolve()):
            raise ValueError(f"External package export {key}")
        paths[key] = ["./" + value]
    config = {"extends": "./.nsh/tsconfig.json", "include": ["**/*.ts", "**/*.tsx"], "compilerOptions": {"paths": paths}}
    (root / "tsconfig.json").write_text(json.dumps(config))


def check_project(name, apps, binary, paths, details=False):
    with tempfile.TemporaryDirectory() as tmp:
        stage(name, Path(tmp), apps, adapters_for(name, paths))
        check = subprocess.run([binary.resolve(), "check", tmp, "--format", "json", "--", "--skipLibCheck", "false"],
                               stdout=subprocess.PIPE, text=True, timeout=60)
        if check.returncode not in (0, 1):
            check.check_returncode()
        report = json.loads(check.stdout)
        if report["version"] != 1 or not report["ok"] and not report["errors"]:
            raise RuntimeError(f"Unexpected type check result for {name}")
        diagnostics = report["diagnostics"]
        counts = Counter(d["code"] for d in diagnostics)
        print(f'{name}  {report["errors"]} errors  {report["warnings"]} warnings', *[f"{k}={v}" for k, v in counts.most_common()])
        if details:
            for d in diagnostics:
                print(f'{d.get("file", name)}({d.get("line", 0)},{d.get("column", 0)}) {d["code"]} {d["message"]}')
        return dict(errors=report["errors"], warnings=report["warnings"], codes=dict(counts))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mymd", type=Path, help="mymd native adapter")
    parser.add_argument("bridge", type=Path, help="nsh-zig adapter")
    parser.add_argument("sakura", type=Path, help="sakura-native adapter")
    parser.add_argument("livliv", type=Path, help="livliv-nsh-native adapter")
    parser.add_argument("--apps", type=Path, default=repo.parent)
    parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
    parser.add_argument("--project", choices=PROJECTS)
    parser.add_argument("--details", action="store_true", help="print file and source locations")
    args = parser.parse_args()
    failed = False
    for project in [args.project] if args.project else PROJECTS:
        try:
            result = check_project(project, args.apps, args.bin,
                                   [args.mymd, args.bridge, args.sakura, args.livliv], args.details)
            if result["errors"]:
                failed = True
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
            print(f"{project} type check failed: {error}")
            failed = True
    raise SystemExit(int(failed))
