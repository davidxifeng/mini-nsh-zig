"""Exercise macOS GPU delivery with a trusted LivLiv adapter, entirely offscreen."""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile

from PIL import Image

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path)
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--studio", type=Path, help="also check the real LivLiv Studio project")
parser.add_argument("--output", type=Path, help="retain Studio screenshots here")
args = parser.parse_args()
plugin = args.plugin.resolve(strict=True)
app = [args.bin.resolve(), "--native", plugin]


def run(*options):
    subprocess.run([*app, *options], timeout=45, check=True)


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    probe = root / "adapter"
    subprocess.run(["clang", repo / "tests/native/gpu.c", "-o", probe], check=True)
    subprocess.run([probe, plugin], timeout=35, check=True)
    # The real player reports dimensions and bound renderers. Switching
    # handles and replacing the branch must retire the previous binding.
    lifetime = repo / "tests/native/GpuLifetime.tsx"
    run("--smoke-test", "--tsx", lifetime, *(["--next-frame", "--press-id", "check"] * 4),
        "--expect-text", "Step 4")
    # The sample counts the renderer's alpha, independent of AppKit's background.
    sample = [*app, "--headless", "--tsx", repo / "tests/native/GpuSample.tsx"]
    check = subprocess.run([*sample, "--sample-gpu", "left a", "--press-id", "paint",
                            "--sample-gpu", "left painted idle", "--sample-gpu", "right b"],
                           text=True, stderr=subprocess.PIPE, timeout=35)
    assert check.returncode == 0, check.stderr
    pairs = re.findall(r"sample=([ab]) node=\d+ coverage=(\d+) center_x=(\d+) center_y=(\d+)", check.stderr)
    assert [p[0] for p in pairs] == ["a", "b"], check.stderr
    for key, area, x, y in pairs:
        assert abs(int(area) - 5000) <= 350 and abs(int(y) - 5000) <= 400, pairs
        assert abs(int(x) - (2500 if key == "a" else 7500)) <= 400, pairs
    diff = re.search(r"sample=painted .*rgb=255,0,0 changed=(\d+) change_x=(\d+) change_y=(\d+)", check.stderr)
    assert diff and all(abs(int(n) - want) < 400 for n, want in zip(diff.groups(), (5000, 2500, 5000))), check.stderr
    assert re.search(r"sample=b .*changed=-1 ", check.stderr), check.stderr
    for target, error in (("pair sample", "AmbiguousGpuTarget"), ("empty sample", "MissingGpuFrame"),
                          ("left invalid idle 1", "InvalidGpuSample"),
                          ("left invalid live 1", "InvalidGpuSample"), ("left invalid live 61", "InvalidGpuSample")):
        failed = subprocess.run([*sample, "--sample-gpu", target],
                                text=True, stderr=subprocess.PIPE, timeout=35)
        assert failed.returncode and error in failed.stderr, failed.stderr
    ready = repo / "tests/native/ShaderReady.tsx"
    ready_bc = root / "ready.nshbc"
    run("--compile", ready, "-o", ready_bc)
    for mode, entry in [("--tsx", ready), ("--bytecode", ready_bc)]:
        run("--headless", "--smoke-test", mode, entry, "--expect-text", "Ready 0",
            "--next-frame", "--expect-text", "Ready 1", "--press-id", "change",
            "--next-frame", "--next-frame", "--expect-text", "Ready 1",
            "--press-id", "source", "--next-frame", "--expect-text", "Ready 2",
            "--press-id", "source", "--next-frame", "--expect-text", "Ready 3",
            "--expect-absent", "Layer")
    scaled = repo / "tests/native/ShaderScale.tsx"
    scale_bc = root / "scale.nshbc"
    run("--compile", scaled, "-o", scale_bc)
    for mode, entry in [("--tsx", scaled), ("--bytecode", scale_bc)]:
        probe = subprocess.run([*app, "--headless", "--trace", mode, entry, "--viewport", "100x80",
                                "--sample-gpu", "gradient full", "--press-id", "gradient",
                                "--sample-gpu", "gradient half", "--expect-frame", "gradient 0 0 80 40",
                                "--press-id", "gradient", "--sample-gpu", "gradient capped"],
                               timeout=35, text=True, stderr=subprocess.PIPE)
        sizes = [(int(w),int(h)) for w,h in re.findall(r"gpu_first_frame=\d+ width=(\d+) height=(\d+)", probe.stderr)]
        red = [int(v) for v in re.findall(r"sample=\w+ node=\d+ .*rgb=(\d+),", probe.stderr)]
        assert probe.returncode == 0 and len(red)==3 and len(sizes)==3, probe.stderr
        assert red[0] == red[2] and red[1] > 0 and abs(red[0]-2*red[1]) <= 1, red
        assert sizes[0] == sizes[2] == tuple(2*n for n in sizes[1]), sizes
        assert len(re.findall(r"gpu_set=\d+ kind=1 ", probe.stderr)) == 1, probe.stderr
    effects = repo / "tests/native/ShaderEffect.tsx"
    effect_bc = root / "effect.nshbc"
    run("--compile", effects, "-o", effect_bc)
    for mode, entry in [("--tsx", effects), ("--bytecode", effect_bc)]:
        shot = root / "restored.png"
        sequence = subprocess.run([*app, "--headless", "--trace", mode, entry, "--viewport", "80x40",
                                   "--sample-gpu", "effect first idle", "--advance-ms", "100",
                                   "--sample-gpu", "effect middle idle", "--expect-hit", "child 10 10",
                                   "--click", "10 10", "--sample-gpu", "effect changed idle",
                                   "--click", "10 10", "--sample-gpu", "screen all idle",
                                   "--click", "10 10", "--expect-hit", "child 10 10", "--screenshot", shot],
                                  timeout=35, text=True, stderr=subprocess.PIPE)
        rgb = re.findall(r"coverage=10000 .*rgb=(\d+,\d+,\d+)", sequence.stderr)
        assert sequence.returncode == 0 and rgb == ["0,255,0", "128,255,0", "128,0,255", "64,0,255"], sequence.stderr
        # Initial child, changed child, then the whole screen. A native
        # progress sample alone must leave the input texture in place.
        assert sequence.stderr.count("gpu_picture=") == 3, sequence.stderr
        with Image.open(shot) as image:
            # AppKit encodes the PNG using the current display profile.
            r,g,b = image.convert("RGB").getpixel((20, 20))
            assert g > 215 and g > max(r,b) + 90, (r,g,b)
    transitions = repo / "tests/native/ShaderTransition.tsx"
    transition_bc = root / "transition.nshbc"
    run("--compile", transitions, "-o", transition_bc)
    for mode, entry in [("--tsx", transitions), ("--bytecode", transition_bc)]:
        sequence = subprocess.run([*app, "--headless", "--trace", mode, entry, "--viewport", "80x40",
                                   "--expect-frame", "child 0 0 80 40", "--click", "10 10",
                                   "--sample-gpu", "swap first live", "--click", "10 10",
                                   "--sample-gpu", "swap again live", "--click", "10 10",
                                   "--click", "10 10", "--sample-gpu", "root screen live"],
                                  timeout=35, text=True, stderr=subprocess.PIPE)
        rgb = re.findall(r"coverage=10000 .*rgb=(\d+),(\d+),(\d+)", sequence.stderr)
        assert sequence.returncode == 0 and len(rgb) == 3, sequence.stderr
        first, again, screen = [tuple(map(int, row)) for row in rgb]
        # From red + to green. Interruption keeps the displayed red
        # channel even though the previous child's own red was zero.
        assert first[:2] == (255,255) and again[:2] == (255,0), rgb
        assert screen[0]+screen[1] in range(254,257) and screen[2] == 0, rgb
        assert sequence.stderr.count("gpu_transition=") == 3, sequence.stderr
        assert sequence.stderr.count("gpu_picture=") == 5, sequence.stderr
    navigation = repo / "tests/native/NavigationShader.tsx"
    nav_bc = root / "navigation.nshbc"
    run("--compile", navigation, "-o", nav_bc)
    for mode, entry in [("--tsx", navigation), ("--bytecode", nav_bc)]:
        for target, push, pop in [("stack","red","green"), ("marker","marker","close")]:
            sequence = subprocess.run([*app, "--headless", "--reduce-motion", "off", "--trace",
                                       mode, entry, "--viewport", "100x60",
                                       "--press-id", push, "--sample-gpu", target+" entering live",
                                       "--press-id", pop, "--sample-gpu", target+" leaving live"],
                                      timeout=35, text=True, stderr=subprocess.PIPE)
            progress = re.findall(r"coverage=10000 .*rgb=255,255,(\d+)", sequence.stderr)
            assert sequence.returncode == 0 and len(progress) == 2, sequence.stderr
            assert int(progress[0]) < 128 < int(progress[1]), progress
            assert sequence.stderr.count("kind=1 ") == 1 and "[warn]" not in sequence.stderr, sequence.stderr
    animated = repo / "tests/native/AnimatedShader.tsx"
    animated_bc = root / "animated.nshbc"
    run("--compile", animated, "-o", animated_bc)
    for mode, entry in [("--tsx", animated), ("--bytecode", animated_bc)]:
        # Keep one shader alive across the entire sequence. A fresh VM for
        # each color cannot detect a sample that returned the preceding frame.
        sequence = subprocess.run([*app, "--headless", mode, entry, "--viewport", "80x80",
                                   "--sample-gpu", "sample start", "--sample-gpu", "sample still",
                                   "--advance-ms", "100", "--sample-gpu", "sample middle",
                                   "--press-id", "sample", "--sample-gpu", "sample blue",
                                   "--press-id", "sample", "--advance-ms", "100", "--sample-gpu", "sample end"],
                                  timeout=35, text=True, stderr=subprocess.PIPE)
        rows = re.findall(r"sample=(\w+) node=(\d+) .*rgb=(\d+),(\d+),(\d+) changed=(-?\d+)", sequence.stderr)
        assert sequence.returncode == 0 and len(rows) == 5 and len({r[1] for r in rows}) == 1, sequence.stderr
        for row, rgb, change in zip(rows, [(32,32,64), (32,32,64), (128,32,64), (0,0,255), (223,32,64)],
                                    [-1, 0, 10000, 10000, 10000]):
            assert all(abs(int(n) - want) <= 1 for n, want in zip(row[2:5], rgb)), rows
            assert int(row[5]) == change, rows
        for ms, presses, expected in [(0, 0, (32, 32, 64)), (100, 0, (128, 32, 64)),
                                      (200, 1, (0, 0, 255)), (200, 2, (223, 32, 64))]:
            shot = root / "animated.png"
            run("--headless", mode, entry, "--viewport", "80x80", "--advance-ms", str(ms),
                *(["--press-id", "sample"] * presses), "--screenshot", shot)
            with Image.open(shot) as png:
                rgb = png.convert("RGB").getpixel((20, 20))
                assert max(abs(a - b) for a, b in zip(rgb, expected)) < 36, (mode, ms, presses, rgb)
    source = repo / "tests/native/Shader.tsx"
    archive = root / "shader.nshbc"
    shot = root / "shader.png"
    run("--compile", source, "-o", archive)
    for mode, entry, red in [("--tsx", source, 0), ("--bytecode", archive, 255)]:
        steps = ["--press-id", "gradient"] if red else []
        run("--headless", mode, entry, "--viewport", "180x100", *steps, "--screenshot", shot)
        with Image.open(shot) as png:
            image = png.convert("RGB")
            scale = image.width // 180
            # AppKit converts sRGB into the screen profile (often Display P3).
            r, g, b = image.getpixel((10 * scale, 10 * scale))
            assert r > 200 and max(g, b) < 90, (r, g, b)
            r, g, b = image.getpixel((110 * scale, 10 * scale))
            assert g > 200 and max(r, b) < 150, (r, g, b)
            for y in (10, 70):
                r, g, b = image.getpixel((50 * scale, y * scale))
                assert (r > 200 if red else r < 140) and abs(g - y * 255 / 80) < 45 and b > 215, (r, g, b)


def check_stage(path, action):
    # Sample only the stage, excluding the entire inspector and its badges.
    with Image.open(path) as png:
        scale = png.width / 1180
        assert png.height == round(760 * scale)
        box = tuple(round(x * scale) for x in (30, 110, 760, 660))
        stage = png.crop(box).convert("RGB").resize((256, 192))
        pixels = [stage.getpixel((x, y)) for y in range(stage.height) for x in range(stage.width)]
    cool = sum(b > 150 and b - r > 35 for r, g, b in pixels)
    warm = sum(r - b > 35 for r, g, b in pixels)
    dark = sum(max(p) < 100 for p in pixels)
    pink = sum(r > 220 and r - g > 20 and b - g > 4 and g > 120 for r, g, b in pixels)
    visible = {
        "puppet": cool > 1500 and dark > 1000 and pink < 20,
        "effect-sakura": cool > 1500 and dark > 1000 and pink > 40,
        "mode-vrm": dark > 5000 and warm > 500,
        "mode-pet": warm > 1500 and dark > 1000,
        "mode-scene": cool > 5000 and warm > 5000,
        "mode-nedo": cool > 8000,
    }
    assert visible[action], (action, cool, warm, dark, pink)


def studio(root):
    entry = args.studio.resolve() / "App.tsx"
    output = args.output or root
    output.mkdir(exist_ok=True, parents=True)
    archive = root / "studio.nshbc"
    run("--check-imports", entry)
    run("--compile", entry, "-o", archive)
    loaded = "Kujira · 1024×1536 · 42 layers · 2 soft parts"
    # Use the independent desktop pet panel. The main stage must keep its
    # renderer through both open/close cycles, even when the pet id is reused.
    for mode, source in [("--tsx",entry), ("--bytecode",archive)]:
        data = root / ("pet-" + mode[2:])
        data.mkdir()
        opened = ["--expect-accessibility", 'pet {"role":"AXButton","label":"Desktop Pet","selected":false}',
                  "--press-id", "pet", "--expect-desktop",
                  '{"window":"pet","width":340,"height":460,"pointerEvents":"box-none"}',
                  "--expect-frame", "pet-root 0 0 340 460", "--next-frame",
                  "--expect-accessibility", 'pet {"role":"AXButton","label":"Close Pet","selected":true}']
        closed = ["--press-id", "pet", "--expect-desktop", '{"windows":0}', "--next-frame"]
        motion = [
            "--advance-ms", "350", "--sample-gpu", "pet-root playing live",
            "--sample-gpu", "pet-root running live 8", "--press-id", "play",
            # Drain the last submitted frames before comparing paused snapshots.
            "--await-native", "5000", "--expect-text", "Play", "--sample-gpu", "pet-root stopped idle",
            "--advance-ms", "500", "--next-frame", "--sample-gpu", "pet-root still idle",
            "--press-id", "play", "--sample-gpu", "pet-root resume live 12",
            "--press-id", "tab-expressions", "--press-id", "idle-switch", "--expect-accessibility",
            'idle-switch {"value":0,"role":"AXCheckBox","subrole":"AXSwitch","label":"Automatic Idle Motion"}',
            "--sample-gpu", "pet-root baseline live 8",
            "--touch", "start id:pet-part-cheek_L 25 31", "--touch", "move 5 33",
            "--advance-ms", "300", "--expect-text-contains", "Cheek held",
            "--sample-gpu", "pet-root held live 10", "--touch", "move 42 33",
            "--sample-gpu", "pet-root pushed live 8", "--touch", "cancel",
            "--advance-ms", "300", "--expect-text-contains", "Touch reaction",
            "--sample-gpu", "pet-root released live 8",
            "--touch", "start id:pet-part-cheek_R 25 36", "--touch", "move 48 33",
            "--advance-ms", "300", "--expect-text-contains", "Cheek held",
            "--sample-gpu", "pet-root right live 8", "--touch", "end",
            "--advance-ms", "300", "--expect-text-contains", "Touch reaction",
            "--sample-gpu", "pet-root end live 8",
            "--press-id", "tab-rig", "--press-id", "pet-click-through",
            "--expect-accessibility", 'pet-click-through {"value":1}',
            "--expect-desktop", '{"window":"pet","pointerEvents":"none"}', "--expect-no-id", "pet-part-cheek_L",
            "--press-id", "pet-click-through", "--expect-accessibility", 'pet-click-through {"value":0}',
            "--expect-desktop", '{"window":"pet","pointerEvents":"box-none"}', "--expect-id", "pet-part-cheek_R",
        ]
        result = subprocess.run([*app, "--headless", mode, source, "--trace", "--data-dir", data,
                                 "--viewport", "1180x760", "--await-native", "20000", "--expect-text", loaded,
                                 "--next-frame", "--expect-drag", "no 200 24", "--expect-drag", "no 1050 24",
                                 "--expect-drag", "yes 810 24", *opened, *motion, *closed, *opened, *closed, "--expect-text", loaded],
                                timeout=65, stderr=subprocess.PIPE, text=True)
        log = result.stderr
        if result.returncode:
            raise RuntimeError(f"Desktop pet failed\n{log}")
        pets = set(re.findall(r"gpu_snapshot=(\d+) size=340x460 visible=1", log))
        assert len(pets) == 2, log
        samples = re.findall(r"sample=(\w+) node=(\d+) coverage=(\d+) .*changed=(-?\d+) ", log)
        nodes = {node for _, node, _, _ in samples}
        assert len(nodes) == 1 and nodes <= pets and all(int(row[2]) > 4000 for row in samples), samples
        delta = {label: int(change) for label, _, _, change in samples}
        assert delta["playing"] == -1 and delta["still"] == 0, delta
        # Motion alone cannot distinguish deformation from the player's springs.
        # Independently require the native held/released telemetry above.
        assert all(delta[k] > 0 for k in ("running", "resume", "held", "pushed", "released", "right", "end")), delta
        for node in pets:
            assert f"gpu_first_frame={node} " in log and f"gpu_remove={node} remaining=1" in log, log
        print("LivLiv Studio desktop pet", mode, "passed", flush=True)
    for action in ("puppet", "effect-sakura", "mode-vrm", "mode-pet", "mode-scene", "mode-nedo"):
        mode = ["--tsx", entry] if action == "puppet" else ["--bytecode", archive]
        shot = output / (action + ".png")
        steps = ["--await-native", "20000", "--expect-text", loaded, "--next-frame",
                 "--advance-ms", "250", "--expect-absent", "waiting for GPU frame…"]
        if action != "puppet":
            steps.extend(["--press-id", action, "--await-native", "30000", "--next-frame", "--advance-ms", "250"])
        # Hit the real GPU child. The wrapper handles the captured drag and
        # writes the resulting camera angles back into the inspector.
        if action != "effect-sakura":
            steps.extend(["--touch", "start 300 300", "--touch", "move 302 302", "--touch", "cancel 302 302"])
            if action in ("mode-pet", "mode-scene"):
                initial = ("-32°", "8°") if action == "mode-pet" else ("-28°", "16°")
                steps.extend(["--expect-text", initial[0], "--expect-text", initial[1]])
            steps.extend(["--touch", "start 300 300", "--touch", "move 340 320",
                          "--touch", "end 340 320", "--next-frame"])
            if action in ("mode-pet", "mode-scene"):
                final = ("-52°", "15°") if action == "mode-pet" else ("-46°", "22°")
                steps.extend(["--expect-text", final[0], "--expect-text", final[1]])
        data = root / ("data-" + action)
        data.mkdir()
        result = subprocess.run([*app, "--headless", *mode, "--trace", "--data-dir", data,
                                 "--viewport", "1180x760", *steps, "--screenshot", shot],
                                timeout=65, stderr=subprocess.PIPE, text=True)
        log = result.stderr
        if result.returncode:
            raise RuntimeError(f"{action} failed\n{log}")
        assert "[offscreen]" in log and "[shader]" not in log, log
        frames = re.findall(r"gpu_first_frame=(\d+) width=[1-9]\d* height=[1-9]\d*", log)
        if action.startswith("mode-"):
            assert frames and f"gpu_remove={frames[0]} " in log, log
        assert len(set(frames)) >= (1 if action == "puppet" else 2), log
        check_stage(shot, action)
        print("LivLiv Studio", action, "passed", flush=True)


if args.studio:
    with tempfile.TemporaryDirectory() as directory:
        studio(Path(directory))
