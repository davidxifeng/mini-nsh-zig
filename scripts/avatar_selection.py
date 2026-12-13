"""Exercise overlapping model loads with the framework or Sakura's store and real LivLiv renderers."""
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
group = parser.add_mutually_exclusive_group()
group.add_argument("--framework", action="store_true", help="exercise nsh.resource without the Sakura store")
group.add_argument("--with-fix", action="store_true", help="apply the proposed Sakura fix only to the temporary copy")
args = parser.parse_args()
studio = args.studio.resolve()
app = [args.bin.resolve()]
for plugin in args.plugins:
    app.extend(["--native", plugin.resolve(strict=True)])
dependency = studio / "ext/livliv-nsh-native"
app.extend(["--dependency-root", dependency])


def sakura_steps():
    steps = []
    for button, label in [("vrm", "VRM selected"), ("livliv", "LivLiv selected"),
                          ("recover", "recovered"), ("cancel", "unloaded")]:
        steps += ["--press-id", button, "--await-native", "30000", "--expect-text", label]
        if button != "cancel":
            steps += ["--next-frame", "--sample-gpu", "stage " + button]
    return steps


REPLACEMENTS = 10


def framework_steps():
    steps = ["--trace"]
    for number, (old, new) in enumerate([("livliv", "vrm"), ("vrm", "livliv")], 1):
        steps += ["--press-id", "hold-" + old, "--press-id", new, "--await-native", "30000",
                  "--expect-text", new + " ready", "--press-id", "finish",
                  "--expect-text", f"live 1 cancelled {number}", "--expect-text", new + " ready",
                  "--next-frame", "--sample-gpu", "stage " + new, "--press-id", "verify"]
    steps += [
        "--press-id", "invalid", "--await-native", "30000", "--expect-text", "livliv errored",
        "--expect-text", "live 1 cancelled 2", "--next-frame", "--sample-gpu", "stage retained", "--press-id", "verify",
    ]
    for i in range(REPLACEMENTS):
        # The two readback slots may still carry the prior animation.
        # Drain to idle for a paused model, advance past both for a live one.
        action, sample = ("livliv", "live 3") if i % 2 else ("paused", "idle")
        steps += ["--press-id", action, "--await-native", "30000", "--expect-text", "livliv ready",
                  "--expect-text", "live 2 cancelled 2", "--next-frame", "--sample-gpu", f"stage swap{i} {sample}",
                  "--press-id", "verify", "--expect-text", "live 1 cancelled 2"]
    return steps + [
        "--press-id", "hold-vrm", "--press-id", "remove", "--press-id", "finish",
        "--await-native", "30000", "--expect-text", "live 0 cancelled 3",
    ]


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    project = root / "project"
    if args.framework:
        project.mkdir()
    else:
        shutil.copytree(args.sakura / "src", project / "src")
    if args.with_fix:
        subprocess.run(["git", "apply", "--no-index", repo / "docs/patches/sakura-avatar-selection.patch"],
                       cwd=project, check=True)
    entry = project / "App.tsx"
    archive = root / "avatar.nshbc"
    fixture = "ModelResource.tsx" if args.framework else "AvatarSelection.tsx"
    shutil.copyfile(repo / "tests/native" / fixture, entry)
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
        steps = framework_steps() if args.framework else sakura_steps()
        proc = subprocess.run([*app, "--headless", mode, source, "--home-dir", home, "--data-dir", data,
                               "--storage-dir", data / "prefs", "--host-params", json.dumps(params), *steps],
                              timeout=100, stderr=subprocess.PIPE, text=True)
        if proc.returncode:
            raise RuntimeError(proc.stderr)
        frames = re.findall(r"sample=(\w+) node=(\d+) coverage=(\d+)", proc.stderr)
        samples = ["vrm", "livliv"]
        samples += ["retained", *(f"swap{i}" for i in range(REPLACEMENTS))] if args.framework else ["recover"]
        assert [s[0] for s in frames] == samples, proc.stderr
        assert all(int(s[2]) > 100 for s in frames), frames
        assert frames[0][1] != frames[1][1] == frames[2][1], frames
        if args.framework:
            node = frames[1][1]
            assert all(s[1] == node for s in frames[2:]), frames
            assert proc.stderr.count(f"gpu_set={node} kind=0 ") == 1, proc.stderr
            assert proc.stderr.count(f"gpu_remove={node} remaining=0") == 1, proc.stderr
            for kind, count in [("VrmBody", 3), ("Player", 3 + REPLACEMENTS)]:
                expected = f"native_class=livliv-nsh-native.{kind} created={count} dropped={count} peak=2"
                assert "[trace] " + expected in proc.stderr.splitlines(), proc.stderr
            footprint = re.findall(rf"gpu_sample={node} footprint_bytes=(\d+)", proc.stderr)
            if footprint:
                assert len(footprint) == 2 + REPLACEMENTS, footprint
                print(mode, "swap process footprint (MiB)", [round(int(n) / 2**20, 1) for n in footprint[2:]])
            print(mode, fixture, REPLACEMENTS, "swaps, one layer, all handles released", flush=True)
        else:
            print(mode, fixture, "selection, recovery and unload passed", frames, flush=True)
