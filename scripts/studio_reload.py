"""Verify active Metal layers survive a failed edit and retire on a valid reload."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("plugin", type=Path)
parser.add_argument("--studio", type=Path, default=repo.parent / "livliv-nsh")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()

with tempfile.TemporaryDirectory() as temp:
    home = Path(temp).resolve()
    root = home / "workspace"
    root.mkdir()
    for name in ("nsh.json", "theme.json", "App.tsx", "ext/livliv-nsh-native/nsh.json"):
        (root / name).parent.mkdir(exist_ok=True, parents=True)
        shutil.copyfile(args.studio / name, root / name)
    for name in ("src", "assets", "ext/livliv-nsh-native/tsx"):
        shutil.copytree(args.studio / name, root / name)
    target = root / "src/avatar/runtime.ts"
    source = target.read_bytes()
    label = "Kujira · 1024×1536 · 42 layers · 2 soft parts"
    steps = [dict(showing=label), dict(showing=label, overlay=True), dict(showing=label, replaced=True)]
    log = home / "reload.log"
    cmd = [args.bin, "--native", args.plugin.resolve(strict=True), "--headless", "--tsx", root / "App.tsx",
           "--home-dir", home, "--data-dir", home / "data", "--storage-dir", home / "preferences",
           "--viewport", "1180x760", "--trace", "--watch", "--watch-editor", json.dumps(steps)]
    with log.open("w") as out, subprocess.Popen(cmd, stderr=out, stdout=out) as proc:
        try:
            for index, suffix in enumerate([b"export const broken = ;", b"// repaired"], 1):
                deadline = time.monotonic() + 25
                while f"watch_editor={index} " not in log.read_text():
                    if proc.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError(log.read_text())
                    time.sleep(0.01)
                pending = target.with_suffix(".tmp")
                pending.write_bytes(source + b"\n" + suffix + b"\n")
                pending.replace(target)
            if proc.wait(timeout=25):
                raise RuntimeError(log.read_text())
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    trace = log.read_text()
    marks = re.findall(r"watch_editor=\d+ generation=(\d+) overlay=(\w+)", trace)
    assert len(marks) == 3 and marks[0][0] == marks[1][0] != marks[2][0], trace
    assert [flag for _, flag in marks] == ["false", "true", "false"], trace
    first, overlay, repaired, shutdown = re.split(r"\[offscreen\] watch_editor=\d+", trace)
    for segment in (first, repaired):
        assert re.search(r"gpu_first_frame=\d+ width=[1-9]\d* height=[1-9]\d*", segment), trace
    assert "gpu_remove=" not in overlay and "gpu_snapshot=" in overlay, trace
    assert "remaining=0" in repaired.split("gpu_first_frame=")[0] and "remaining=0" in shutdown, trace
    print("Studio reload passed, generations and overlay", marks)
