"""Verify trusted local .app builds in a fresh directory with isolated data."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile


def relocate(source, home):
    # The process receives no source directory, native flags or library hints.
    # Running the Mach-O directly also avoids Launch Services and activation.
    bundle = home / "Moved アプリ.app"
    # APFS clones keep the relocation independent without duplicating
    # large signed adapters. macOS cp falls back to copying across volumes.
    subprocess.run(["/bin/cp", "-cR", source.resolve(strict=True), bundle], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", bundle], check=True)
    contents = bundle / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    assert info["CFBundleExecutable"] == "mini-nsh-app"
    data = home / "data"
    env = dict(os.environ, HOME=str(home))
    env.pop("NSH_ZIG_LIB", None)
    command = [contents / "MacOS/mini-nsh-app", "--headless", "--smoke-test",
               "--home-dir", home, "--data-dir", data, "--viewport", "1180x760"]
    print(f"== {info['CFBundleName']} from relocated bundle ==", flush=True)

    def run(*steps):
        data.mkdir(exist_ok=True)
        result = subprocess.run([*command, *steps], env=env, cwd=home, timeout=90,
                                stderr=subprocess.PIPE if "--trace" in steps else None, text=True)
        if result.returncode and result.stderr:
            print(result.stderr, file=sys.stderr)
        result.check_returncode()
        return result.stderr

    return run


def exercise_desktop(run, *, tray_quit=False):
    # Use the original AppRoot callbacks. Closing the main window keeps the
    # tray and shortcut alive, and reopening it must preserve the composer.
    request = '{"event":"trayMenu","path":["Quit Sakura"]}' if tray_quit else '{"event":"quitRequest"}'
    run("--await-native", "5000", "--expect-desktop", '{"quitMode":"explicit","shortcuts":1}',
        "--fill-id", "chat-input Draft 桜", "--desktop-event", '{"event":"closePress"}',
        "--expect-desktop", '{"hidden":true,"quit":false}', "--expect-desktop", '{"tray":true}',
        "--desktop-event", '{"event":"shortcut","key":"mod+shift+space"}',
        "--expect-desktop", '{"window":"quick-ask","shown":true}',
        "--desktop-event", '{"window":"quick-ask","event":"blur"}', "--expect-desktop", '{"windows":0,"hidden":true}',
        "--desktop-event", '{"event":"trayMenu","path":["Open Sakura"]}', "--expect-desktop", '{"hidden":false}',
        "--expect-input", "chat-input Draft 桜", "--desktop-event", '{"event":"closePress","reason":"shortcut"}',
        "--expect-desktop", '{"hidden":true}', "--desktop-event", request,
        "--expect-desktop", '{"tray":false}', "--expect-desktop", '{"shortcuts":0,"windows":0,"quit":true}')


def exercise_avatar(run, home, source):
    # Model selection belongs to the user. Exercise loadFile under the granted
    # test home, without a source checkout or a dependency search path at runtime.
    model = home / "桜 01.livliv"
    shutil.copyfile(source, model)
    (home / "data").mkdir()
    settings = {"avatarEnabled": True, "avatarModelPath": str(model), "avatarChatDockEnabled": True,
                "avatarChatDockPortrait": True}
    prefs = home / "data/storage.json"
    prefs.write_text(json.dumps({"sakura.settings.v1": json.dumps(settings)}))
    ready = ["--await-native", "20000", "--expect-id", "sidebar-avatar-dock", "--next-frame",
             "--advance-ms", "350", "--await-native", "20000", "--expect-text", "Kujira"]
    log = run("--trace", *ready, "--expect-accessibility", 'avatar-dock-portrait-toggle {"selected":true}',
              "--press-id", "avatar-dock-portrait-toggle", "--next-frame",
              "--expect-accessibility", 'avatar-dock-portrait-toggle {"selected":false}',
              "--press-id", "avatar-dock-pet", "--next-frame", "--expect-frame", "pet-root 0 0 280 380",
              "--press-id", "avatar-dock-pet", "--next-frame", "--expect-desktop", '{"windows":0}')
    pet = re.search(r"gpu_snapshot=(\d+) size=280x380 visible=1", log)
    frames = set(re.findall(r"gpu_first_frame=(\d+) width=[1-9]\d* height=[1-9]\d*", log))
    assert pet and pet[1] in frames and len(frames) == 2, log
    _, removed, after = log.partition(f"gpu_remove={pet[1]} remaining=1")
    dock = (frames - {pet[1]}).pop()
    assert removed and f"gpu_snapshot={dock} " in after and "[shader]" not in log, log
    assert json.loads(json.loads(prefs.read_text())["sakura.settings.v1"])["avatarChatDockPortrait"] is False
    print("Sakura avatar and pet GPU frames passed", flush=True)
    run(*ready, "--expect-accessibility", 'avatar-dock-portrait-toggle {"selected":false}')


def exercise_vrm(run, home, source, gateway):
    """Measure the original app's VRM silhouette before and after each control."""
    gateway.paths = []
    port = str(gateway.server_port)
    model = home / "桜 03.vrm"
    shutil.copyfile(source, model)
    (home / "data").mkdir()
    settings = {"avatarEnabled": True, "avatarModelPath": str(model), "avatarChatDockEnabled": True,
                "voiceAutoRead": False, "runtimeMode": "direct", "baseUrl": "http://127.0.0.1:" + port,
                "avatarVoiceStageMode": "avatar", "avatarChatDockPortrait": True}
    prefs = home / "data/storage.json"
    prefs.write_text(json.dumps({"sakura.settings.v1": json.dumps(settings)}))
    log = run("--trace", "--test-http-port", port, "--await-native", "20000",
              "--expect-id", "sidebar-avatar-dock", "--next-frame", "--advance-ms", "350",
              "--await-native", "20000", "--expect-id", "avatar-dock-portrait-toggle",
              "--press-id", "avatar-dock-voice", "--advance-ms", "500", "--await-native", "20000",
              "--next-frame", "--expect-id", "voice-avatar-stage", "--expect-text-contains", "3D VRM",
              "--sample-gpu", "voice-avatar-stage bust live", "--press-id", "voice-avatar-fit-whole",
              "--next-frame", "--expect-accessibility", 'voice-avatar-fit-whole {"selected":true}',
              "--sample-gpu", "voice-avatar-stage full live", "--press-id", "voice-avatar-fit-face",
              "--sample-gpu", "voice-avatar-stage face live", "--sample-gpu", "voice-avatar-stage before live",
              "--touch", "start id:voice-avatar-stage 120 135", "--touch", "move 300 265", "--touch", "end 300 265",
              "--sample-gpu", "voice-avatar-stage orbit live", "--press-id", "voice-avatar-reset-cam",
              "--sample-gpu", "voice-avatar-stage reset live", "--press-id", "voice-avatar-motion-wave",
              "--sample-gpu", "voice-avatar-stage wave live", "--expect-accessibility", 'voice-avatar-motion-wave {"selected":true}',
              "--press-id", "voice-avatar-motion-wave", "--next-frame",
              "--expect-accessibility", 'voice-avatar-motion-wave {"selected":false}',
              "--press-id", "voice-exit-btn", "--advance-ms", "450", "--next-frame", "--expect-id", "chat-input")
    pattern = r"sample=(\w+) node=(\d+) coverage=(\d+) center_x=(\d+) center_y=(\d+)"
    rows = re.findall(pattern, log)
    assert len(rows) == 7 and len({row[1] for row in rows}) == 1, log
    stage = rows[0][1]
    _, removed, after = log.partition(f"gpu_remove={stage} remaining=0")
    assert removed and "gpu_first_frame=" in after and "[shader]" not in log, log
    samples = {key: (int(area), int(x), int(y)) for key, _, area, x, y in rows}
    # Compare poses on this GPU. Allow breathing, blinking and device-specific
    # rasterization. Each unit is 1/10000 of the image area or axis length.
    assert 0 < 2 * samples["full"][0] < samples["bust"][0] < samples["face"][0], samples
    assert samples["before"][1] - samples["orbit"][1] > 200, samples
    assert max(abs(a - b) for a, b in zip(samples["before"], samples["reset"])) < 150, samples
    assert abs(samples["wave"][1] - samples["reset"][1]) > 250, samples
    assert "/v1/models/capabilities" in gateway.paths and set(gateway.paths) <= {"/health", "/v1/models/capabilities"}
    print("Sakura VRM framing, orbit, reset and wave passed", samples, flush=True)


def interaction(bundle):
    # The same signed app can be checked on another Mac without Zig or a checkout.
    with tempfile.TemporaryDirectory() as tmp:
        home = Path(tmp).resolve()
        run = relocate(bundle, home)
        contents = bundle / "Contents"
        info = plistlib.loads((contents / "Info.plist").read_bytes())
        assert info["CFBundleIdentifier"] == "org.mini-nsh.macos.interaction"
        assert info["LSMinimumSystemVersion"] == "14.0"
        print(f"macOS {platform.mac_ver()[0]} {platform.machine()}, target {info['LSMinimumSystemVersion']}")
        for name in ("MacOS/mini-nsh-app", "Resources/App.nshbc"):
            print(name, hashlib.sha256((contents / name).read_bytes()).hexdigest(), flush=True)
        run("--expect-text", "累计提交 0 次，仅保存次数",
            "--expect-accessibility", 'main-input {"label":"主窗口输入框"}',
            "--focus-id", "main-input", "--editor", 'main-input {"mark":"桜"}',
            "--expect-text", "主窗口 · 组合中", "--editor", 'main-input {"confirm":"cell"}',
            "--expect-text", "主窗口 · 已聚焦", "--editor", 'main-input {"expect":"桜"}',
            "--expect-text", "主窗口提交 0 次 · 快捷键 0 次",
            "--editor", 'main-input {"return":true}', "--key", "mod+k",
            "--expect-text", "主窗口提交 1 次 · 快捷键 1 次",
            "--key", "mod+shift+p", "--expect-desktop", '{"window":"panel","shown":true}',
            "--expect-accessibility", 'panel-input {"label":"辅助窗口输入框"}',
            "--focus-id", "panel-input", "--editor", 'panel-input {"insert":"你好"}',
            "--editor", 'panel-input {"confirm":"editor"}', "--key", "id:panel mod+k",
            "--expect-text", "辅助窗口提交 1 次 · 快捷键 1 次",
            "--expect-text", "主窗口提交 1 次 · 快捷键 1 次",
            "--editor", 'main-input {"expect":"桜"}', "--editor", 'panel-input {"expect":"你好"}',
            "--expect-text", "累计提交 2 次，仅保存次数",
            "--press-id", "panel-action", "--expect-desktop", '{"windows":0}',
            "--press-id", "main-action", "--expect-text", "辅助窗口提交 0 次 · 快捷键 0 次",
            "--editor", 'main-input {"expect":"桜"}')
        assert json.loads((home / "data/storage.json").read_text()) == {"submits": "2"}
        run("--expect-text", "累计提交 2 次，仅保存次数", "--expect-text", "主窗口提交 0 次 · 快捷键 0 次",
            "--expect-desktop", '{"windows":0}')


def fixture():
    repo = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        source = root / "project"
        source.mkdir()
        (source / "nsh.json").write_text(json.dumps({"name": "Counter 桜", "id": "org.example.counter"}))
        entry = source / "App.tsx"
        shutil.copyfile(repo / "examples/Counter.tsx", entry)
        shutil.copytree(repo / "examples/counter", source / "counter")
        output = root / "Counter.app"
        command = [sys.executable, repo / "scripts/package_macos.py", entry, "-o", output]
        subprocess.run(command, check=True, timeout=60)
        duplicate = subprocess.run(command, capture_output=True, text=True, timeout=30)
        assert duplicate.returncode and "new .app path" in duplicate.stderr
        shutil.rmtree(source)
        run = relocate(output, root)
        run("--expect-text", "Count: 0", "--press", "Increment (+1)", "--expect-text", "Count: 1")

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        project = root / "interaction"
        shutil.copytree(repo / "tests/macos/interaction", project, ignore=shutil.ignore_patterns(".nsh"))
        cli = Path(os.environ.get("MINI_NSH_BIN", repo / "zig-out/bin/mini-nsh-zig")).resolve()
        bundle = root / "Interaction.app"
        subprocess.run([cli, "package", project, "-o", bundle], check=True, timeout=60)
        shutil.rmtree(project)
        interaction(bundle)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apps", type=Path, nargs="?", help="directory of trusted mini-nsh development builds")
    parser.add_argument("--avatar-model", type=Path, help="LivLiv Studio's p01.livliv for Sakura's avatar dock")
    parser.add_argument("--vrm-model", type=Path, help="LivLiv Studio's sendagaya_shino.vrm for Sakura Voice Studio")
    parser.add_argument("--interaction", type=Path, help="verify a trusted NSH Interaction.app on this Mac")
    args = parser.parse_args()
    if args.interaction:
        if args.apps or args.avatar_model or args.vrm_model:
            parser.error("--interaction takes a single app bundle")
        interaction(args.interaction)
        return
    if (args.avatar_model or args.vrm_model) and not args.apps:
        parser.error("model checks require the applications directory")
    if args.apps is None:
        fixture()
        return
    from sakura_http import exercise_chat, local_gateway
    with tempfile.TemporaryDirectory() as tmp:
        run = relocate(args.apps / "Sakura.app", Path(tmp).resolve())
        run("--await-native", "5000", "--expect-window-title", "Sakura", "--expect-id", "chat-input",
            "--fill-id", "chat-input Hello 桜", "--press-id", "open-settings", "--advance-ms", "350",
            "--expect-dialog", '{"role":"dialog"}', "--press", "Cancel", "--advance-ms", "350",
            "--expect-dialog", '{"role":"none"}', "--expect-input", "chat-input Hello 桜")
        exercise_desktop(run)
    if args.avatar_model:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp).resolve()
            exercise_avatar(relocate(args.apps / "Sakura.app", home), home, args.avatar_model)
    if args.vrm_model:
        with tempfile.TemporaryDirectory() as tmp, local_gateway() as gateway:
            home = Path(tmp).resolve()
            exercise_vrm(relocate(args.apps / "Sakura.app", home), home, args.vrm_model, gateway)
    with tempfile.TemporaryDirectory() as tmp, local_gateway() as gateway:
        home = Path(tmp).resolve()
        run = relocate(args.apps / "Sakura.app", home)
        exercise_chat(gateway, home / "data", run, run)
    with tempfile.TemporaryDirectory() as tmp:
        run = relocate(args.apps / "LivLiv Studio.app", Path(tmp).resolve())
        run("--await-native", "20000", "--expect-text", "Kujira · 1024×1536 · 42 layers · 2 soft parts",
            "--next-frame", "--expect-text", "Pause", "--press-id", "play", "--expect-text", "Play",
            "--press-id", "gaze-left", "--next-frame", "--expect-accessibility", 'gaze-left {"selected":true}',
            "--expect-accessibility", 'gaze-auto {"selected":false}', "--press-id", "gaze-auto",
            "--expect-accessibility", 'gaze-auto {"selected":true}', "--press-id", "play", "--expect-text", "Pause",
            "--press-id", "blink", "--next-frame", "--press-id", "pet", "--expect-frame", "pet-root 0 0 340 460",
            "--next-frame", "--press-id", "pet", "--expect-desktop", '{"windows":0}',
            "--press-id", "mode-scene", "--await-native", "30000", "--next-frame", "--advance-ms", "250",
            "--expect-absent", "waiting for GPU frame…", "--expect-text", "-28°", "--expect-text", "16°",
            "--touch", "start 300 300", "--touch", "move 340 320", "--touch", "end 340 320", "--next-frame",
            "--expect-text", "-46°", "--expect-text", "22°")
    with tempfile.TemporaryDirectory() as tmp:
        home = Path(tmp).resolve()
        vault, data = home / "vault", home / "data"
        vault.mkdir()
        data.mkdir()
        note = vault / "note.md"
        note.write_text("# Local\n")
        (vault / "other.md").write_text("# Other\n")
        prefs = data / "storage.json"
        prefs.write_text(json.dumps({"vault.root": str(vault), "prefs.locale": "en", "prefs.uiFontSize": "14"}))
        ready = ["--await-native", "5000", "--expect-window-title", "StoatMD — vault", "--expect-text", "note"]
        settings = ["--choose-menu", '{"path":["StoatMD","Settings…"]}', "--switch-engine", "child",
                    "--await-native", "5000", "--expect-id", "settings-window", "--press-id", "settings-tab-font"]
        run = relocate(args.apps / "StoatMD.app", home)
        run(*ready, "--press-id", "sidebar-row-note.md", "--await-native", "5000",
            "--editor", r'document-editor {"expect":"# Local\n","select":[8,8]}',
            "--editor", r'document-editor {"insert":"桜 🍎 sample","expect":"# Local\n桜 🍎 sample"}',
            "--advance-ms", "700", "--await-native", "5000", "--press-id", "mode-split",
            "--advance-ms", "300", "--expect-text", "桜 🍎 sample",
            "--fill-id", "sidebar-search sample", "--advance-ms", "210", "--await-native", "5000",
            "--expect-absent", "other", "--expect-text", "note", "--press-id", "sidebar-search-clear",
            "--advance-ms", "210", "--await-native", "5000", "--expect-text", "other",
            *settings, "--press-id", "ui-font-size-inc", "--switch-engine", "main", "--advance-ms", "55")
        assert note.read_text() == "# Local\n桜 🍎 sample"
        (vault / "newest.md").write_text("# Newest\n")
        run(*ready, "--expect-text", "newest", "--editor", r'document-editor {"expect":"# Local\n桜 🍎 sample"}',
            *settings, "--expect-text", "15")
        assert json.loads(prefs.read_text())["prefs.uiFontSize"] == "15"


if __name__ == "__main__":
    main()
