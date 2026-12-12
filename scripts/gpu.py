"""Exercise macOS GPU delivery with a trusted LivLiv adapter, entirely offscreen."""
import argparse
from pathlib import Path
import subprocess
import tempfile

from PIL import Image

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path)
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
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
