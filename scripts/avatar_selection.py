"""Exercise overlapping model loads with Sakura's store and real LivLiv renderers."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugins", type=Path, nargs="+")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--sakura", type=Path, default=repo.parent / "sakura")
parser.add_argument("--studio", type=Path, default=repo.parent / "livliv-nsh")
parser.add_argument("--with-fix", action="store_true", help="apply the proposed Sakura fix only to the temporary copy")
args = parser.parse_args()
studio = args.studio.resolve()
app = [args.bin.resolve()]
for plugin in args.plugins:
    app.extend(["--native", plugin.resolve(strict=True)])
dependency = studio / "ext/livliv-nsh-native"
app.extend(["--dependency-root", dependency])

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    project = root / "project"
    shutil.copytree(args.sakura / "src", project / "src")
    if args.with_fix:
        subprocess.run(["git", "apply", "--no-index", repo / "docs/patches/sakura-avatar-selection.patch"],
                       cwd=project, check=True)
    entry = project / "App.tsx"
    archive = root / "avatar.nshbc"
    shutil.copyfile(repo / "tests/native/AvatarSelection.tsx", entry)
    rules = dict(homeDir=True, fs=dict(read=["${homeDir}"]))
    dependencies = {"livliv-nsh-native": {"path": str(dependency)}}
    (project / "nsh.json").write_text(json.dumps(dict(capabilities=rules, dependencies=dependencies)))
    home = root / "home"
    home.mkdir()
    params = {}
    for kind, name in [("livliv", "p01.livliv"), ("vrm", "vrm/sendagaya_shino.vrm")]:
        params[kind] = str(home / ("桜 " + Path(name).name))
        shutil.copyfile(studio / "assets" / name, params[kind])
    subprocess.run([*app, "--compile", entry, "-o", archive], timeout=30, check=True)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        if mode == "--bytecode":
            shutil.rmtree(project)
        data = root / mode
        data.mkdir()
        steps = []
        for button, label in [("vrm", "VRM selected"), ("livliv", "LivLiv selected"),
                              ("recover", "recovered"), ("cancel", "unloaded")]:
            steps += ["--press-id", button, "--await-native", "30000", "--expect-text", label]
            if button != "cancel":
                steps += ["--next-frame", "--sample-gpu", "stage " + button]
        proc = subprocess.run([*app, "--headless", mode, source, "--home-dir", home, "--data-dir", data,
                               "--storage-dir", data / "prefs", "--host-params", json.dumps(params), *steps],
                              timeout=100, stderr=subprocess.PIPE, text=True)
        if proc.returncode:
            raise RuntimeError(proc.stderr)
        frames = re.findall(r"sample=(\w+) node=(\d+) coverage=(\d+)", proc.stderr)
        assert [s[0] for s in frames] == ["vrm", "livliv", "recover"], proc.stderr
        assert all(int(s[2]) > 100 for s in frames), frames
        assert frames[0][1] != frames[1][1] == frames[2][1], frames
        print(mode, "Sakura selection, recovery and unload passed", frames, flush=True)
