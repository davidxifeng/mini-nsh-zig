"""Headless pixel checks for native Canvas and Sakura's original animation components."""
import argparse
from io import BytesIO
from pathlib import Path
import shutil
import subprocess
import tempfile

from PIL import Image, ImageCms

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--sakura", type=Path)
parser.add_argument("--gpu", type=Path, help="also check Sakura with a trusted GPU provider")
args = parser.parse_args()
if args.gpu and not args.sakura:
    parser.error("--gpu requires --sakura")


def run(*options):
    subprocess.run([args.bin.resolve(), *options], check=True, timeout=45)


def srgb(png):
    image = png.convert("RGB")
    profile = png.info.get("icc_profile")
    if profile:
        image = ImageCms.profileToProfile(image, BytesIO(profile), ImageCms.createProfile("sRGB"))
    return image


def pixel(image, x, y, expected, tolerance=35):
    actual = image.getpixel((x, y))
    assert max(abs(a - b) for a, b in zip(actual, expected)) < tolerance, (x, y, actual, expected)


def zoom(mode, entry, shot):
    run("--headless", mode, entry, "--viewport", "320x240", "--zoom-id", "photo 2 50 25", "--screenshot", shot)
    with Image.open(shot) as png:
        image = srgb(png).resize((320, 240))
    for point in [(32, 17), (65, 30), (50, 25)]:
        pixel(image, *point, (255, 0, 0))
    pixel(image, 74, 37, (255, 255, 255))


def gradients(mode, entry, shot):
    for stage in range(3):
        run("--headless", mode, entry, "--viewport", "200x260",
            *(["--press-id", "next"] * stage), "--screenshot", shot)
        with Image.open(shot) as png:
            image = srgb(png).resize((200, 260))
        pixel(image, 0, 0, (255, 255, 255))
        pixel(image, 100, 22, (255, 0, 0))
        pixel(image, 40, 6, (0, 0, 255) if stage == 2 else (235, 235, 255))
        pixel(image, 40, 40, (0, 0, 255) if stage == 2 else (128, 128, 255))
        pixel(image, 40, 76, (0, 0, 255))
        pixel(image, 50 if stage else 100, 95, (255, 0, 0) if stage else (0, 255, 255), 50)
        pixel(image, 1, 95, (0, 0, 0))
        # Core Animation dithers saturated gradients in the display profile.
        # Check which opaque layer wins on both sides of the hard stop.
        pixel(image, 25, 150, (255, 0, 0), 60)
        pixel(image, 175, 150, (0, 0, 255), 60)


def borders(mode, entry, shot):
    run("--headless", mode, entry, "--viewport", "220x320", "--screenshot", shot)
    with Image.open(shot) as png:
        image = srgb(png).resize((220, 320))
    for x, y, rgb in [(6, 40, (0, 0, 255)), (137, 40, (0, 255, 0)), (70, 2, (255, 0, 0)),
                      (70, 76, (255, 0, 0)), (0, 0, (255, 255, 255)), (70, 40, (238, 238, 238)),
                      (3, 98, (0, 0, 255)), (60, 128, (255, 0, 0)), (60, 81, (255, 255, 255))]:
        pixel(image, x, y, rgb)


def shadows(mode, entry, shot):
    for hidden in (False, True):
        steps = ["--press-id", "next", "--press-id", "next"] if hidden else []
        run("--headless", mode, entry, "--viewport", "300x340", *steps, "--screenshot", shot)
        with Image.open(shot) as png:
            image = srgb(png).resize((300, 340))
        pixel(image, 80, 30, (0, 0, 255))
        pixel(image, 80, 50, (255, 255, 255))
        pixel(image, 80, 14, (255, 255, 255), 12)
        pixel(image, 80, 87, (255, 255, 255) if hidden else (255, 175, 175), 40)
        pixel(image, 160, 28, (255, 255, 255))


def canvas(mode, entry, shot):
    for paint, x, color in [(False, 40, (255, 0, 0)), (True, 70, (0, 255, 0))]:
        steps = ["--press-id", "paint", "--press-id", "resize", "--advance-ms", "100"] if paint else []
        run("--headless", mode, entry, "--viewport", "180x160", "--advance-ms", "100", *steps,
            "--expect-text", "Draw 3 width 160" if paint else "Draw 1 width 140", "--screenshot", shot)
        with Image.open(shot) as png:
            image = srgb(png).resize((180, 160))
        pixel(image, x+10, 12, color)
        pixel(image, 20, 12, (255, 255, 255))
        pixel(image, 38, 60, (255, 255, 255))
        pixel(image, 38, 78, (44, 44, 255))
        pixel(image, 38, 82, (0, 0, 0))
        pixel(image, 87, 52, color)
        pixel(image, 100, 52, (255, 255, 255))
        pixel(image, 124, 44, (0, 0, 0))
        pixel(image, 134, 44, (255, 255, 255))


def offscreen(mode, entry, shot):
    run("--headless", mode, entry, "--viewport", "180x160", "--press-id", "render",
        "--await-native", "5000", "--expect-text", "PNG 30x25", "--screenshot", shot)
    with Image.open(shot) as png:
        image = srgb(png).resize((180, 160))
    pixel(image, 50, 20, (255, 0, 0))
    pixel(image, 50, 80, (0, 0, 255))
    # Destroy the context with queued renders and no promise poll.
    run("--headless", mode, entry, "--press-id", "queue", "--screenshot", shot)


def caption(mode, entry, shot):
    run("--headless", mode, entry, "--viewport", "200x130", "--expect-text", "Measured",
        "--expect-drawing", 'caption fillText "UTF-8 below the clip 日本語テスト a long string split across records" 5 120',
        "--screenshot", shot)
    with Image.open(shot) as png:
        image = srgb(png).resize((200, 130))
    red = [(x, y) for x in range(200) for y in range(90)
           if image.getpixel((x, y))[0] - image.getpixel((x, y))[1] > 90]
    blue = [(x, y) for x in range(200) for y in range(90)
            if image.getpixel((x, y))[2] - image.getpixel((x, y))[0] > 90]
    assert len(red) > 100 and all(10 <= x < 100 and 6 <= y <= 31 for x, y in red), red[:8]
    assert len(blue) > 20 and all(146 <= x <= 181 and 42 <= y <= 62 for x, y in blue), blue[:8]


def sakura(mode, entry, shot):
    for backend in ["Quartz", "Metal"] if args.gpu else ["Quartz"]:
        native = ["--native", args.gpu.resolve()] if backend == "Metal" else []
        for pressed in (False, True):
            steps = ["--press-id", "voice", "--advance-ms", "500"] if pressed else []
            run("--headless", *native, mode, entry, "--viewport", "240x210", "--expect-text", backend,
                *steps, "--screenshot", shot)
            with Image.open(shot) as png:
                image = srgb(png).resize((240, 210))
            for left in (0, 120):
                orb = image.crop((left, 0, left+120, 120))
                assert len(orb.getcolors(15000)) > 150, (backend, left, "missing gradient")
                pixels = orb.get_flattened_data() if hasattr(orb, "get_flattened_data") else orb.getdata()
                assert sum(b-r > 28 for r, g, b in pixels) > 450, (backend, left, "missing theme")
            pixel(image, 180 if pressed else 60, 140, (24, 24, 27), 60)
            pixel(image, 105, 140, (217, 75, 118) if pressed else (228, 228, 231))
            pixel(image, 6, 168, (246, 210, 221) if pressed else (217, 75, 118))
            if backend == "Quartz":
                # The animated scale changes the sphere radius while the halo stays translucent.
                red, green, blue = image.getpixel((94, 60))
                assert (red-green > 70) == pressed, (red, green, blue)


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    shot = root / "frame.png"
    for test in [zoom, gradients, borders, shadows, canvas, caption, offscreen] + ([sakura] if args.sakura else []):
        entry = repo / "tests/compat" / (test.__name__.capitalize() + ".tsx")
        if test == sakura:
            for path in ("nsh.json", "theme.json", "src/ui/motion.ts", "src/ui/Primitives.tsx",
                         "src/ui/WaveformView.tsx", "src/ui/Slider.tsx", "src/components/VoiceOrb.tsx",
                         "src/components/asist/AsistHoloOrb.tsx"):
                dest = root / path
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(args.sakura / path, dest)
            entry = root / "App.tsx"
            entry.write_text("""
import { mount, View, signal, shadersAvailable, Text } from "nsh";
import { VoiceOrb } from "./src/components/VoiceOrb";
import { AsistHoloOrb } from "./src/components/asist/AsistHoloOrb";
import { BreathingCaret } from "./src/ui/Primitives";
import { WaveformView } from "./src/ui/WaveformView";

const loud = signal(false);
mount(() => <View style={{width:240,height:210,backgroundColor:"#ffffff"}}>
  <View style={{flexDirection:"row",width:240,height:120}}>
    <VoiceOrb level={loud()?1:0} size={120} state="speech" coreToken="sakura"
       midToken="holo-orb-dot-1" haloToken="holo-orb-dot-2" testID="voice" onPress={() => loud.set(true)}/>
    <AsistHoloOrb level={0.7} size={120} phase="listen" glowStrength={0.7} testID="holo"/>
  </View>
  <WaveformView peaks={[1,0.5,0.7,0.3,0.8,0.2,0.6,0.9]} progress={loud()?0.75:0.25} height={40}/>
  <BreathingCaret/>
  <Text>{shadersAvailable()?"Metal":"Quartz"}</Text>
</View>);
""")
        test("--tsx", entry, shot)
        archive = root / "app.nshbc"
        run("--compile", entry, "-o", archive)
        if test == sakura:
            shutil.rmtree(root / "src")
            (root / "theme.json").unlink()
            (root / "nsh.json").unlink()
            entry.unlink()
        test("--bytecode", archive, shot)
