"""Check Sakura's real Quit Sakura menu item with isolated data and no activation."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from test_bundles import exercise_desktop

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("plugins", type=Path, nargs="+")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--sakura", type=Path, default=repo.parent / "sakura")
parser.add_argument("--studio", type=Path, default=repo.parent / "livliv-nsh")
parser.add_argument("--with-fix", action="store_true", help="patch only the private copy of AppRoot")
args = parser.parse_args()
app = [args.bin.resolve()]
for plugin in args.plugins:
    app.extend(["--native", plugin.resolve(strict=True)])

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp).resolve()
    project = root / "project"
    shutil.copytree(args.sakura / "src", project / "src")
    for name in ("App.tsx", "theme.json"):
        shutil.copyfile(args.sakura / name, project / name)
    manifest = json.loads((args.sakura / "nsh.json").read_text())
    for name, dep in manifest["dependencies"].items():
        base = args.studio if name == "livliv-nsh-native" else args.sakura
        path = (base / "ext" / name).resolve(strict=True)
        dep["path"] = str(path)
        app.extend(["--dependency-root", path])
    (project / "nsh.json").write_text(json.dumps(manifest))
    if args.with_fix:
        subprocess.run(["git", "apply", "--no-index", repo / "docs/patches/sakura-tray-quit.patch"],
                       cwd=project, check=True)
    lib = args.sakura / "native-zig/zig-out/lib/libsakura_native.dylib"
    env = dict(os.environ, NSH_ZIG_LIB=str(lib.resolve(strict=True)), HOME=str(root))
    entry = project / "App.tsx"
    archive = root / "app.nshbc"
    subprocess.run([*app, "--compile", entry, "-o", archive], check=True, env=env, timeout=30)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        if mode == "--bytecode":
            shutil.rmtree(project)
        data = root / mode
        data.mkdir()

        def run(*steps):
            subprocess.run([*app, "--headless", mode, source, "--home-dir", root, "--data-dir", data,
                            "--plugin-dir", root, "--viewport", "1180x760", *steps], check=True, env=env, timeout=30)

        exercise_desktop(run, tray_quit=True)
        print(mode, "Sakura tray quit passed", flush=True)
