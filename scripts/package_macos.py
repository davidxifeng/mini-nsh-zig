#!/usr/bin/env python3
"""Create a relocatable, ad-hoc signed macOS development bundle.

Use only trusted adapters built for this machine. Nothing is installed or run.
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import tempfile


def validate_window(value):
    if value is None:
        return None
    window = json.loads(value)
    required = {"module", "name", "flag", "channel"}
    if not isinstance(window, dict) or window.keys() - required - {"width", "height"}:
        raise ValueError("invalid window configuration")
    for key in required:
        if not isinstance(window.get(key), str) or not window[key] or "\0" in window[key]:
            raise ValueError(f"invalid window {key}")
    for key in ("width", "height"):
        if key in window and (type(window[key]) is not int or not 1 <= window[key] <= 65535):
            raise ValueError(f"invalid window {key}")
    return window


def package_resources(resources, sounds, locales):
    # Only package sounds already included in the archive. Stream past
    # unrelated files (including potentially large model assets).
    with (resources / "App.nshbc").open("rb") as archive:
        if archive.read(8) != b"NSHB\x03\x00\x00\x00":
            return locales
        archive.seek(struct.unpack("<I", archive.read(4))[0], 1)
        while header := archive.read(8):
            size, length = struct.unpack("<II", header)
            name = archive.read(size).decode()
            path = Path(name)
            if name == "nsh:i18n" and locales is None:
                locales = sorted(json.loads(archive.read(length))["translations"])
            elif sounds and name.startswith("asset:/") and path.suffix.lower() in {".caf", ".aiff", ".aif", ".wav"}:
                (resources / path.name).write_bytes(archive.read(length))
            else:
                archive.seek(length, 1)
    return locales


def package(args):
    entry = args.entry.resolve(strict=True)
    manifest = json.loads((entry.parent / "nsh.json").read_text())
    # A separate id keeps a development build distinct from installed apps.
    identifier = args.identifier or manifest["id"] + ".mini-nsh-dev"
    name = manifest["name"]
    version = str(manifest.get("version", "1.0"))
    build = str(manifest.get("build", 1))
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", identifier):
        raise ValueError("expected a reverse-DNS identifier")
    if not isinstance(name, str) or not name.strip() or "\0" in name:
        raise ValueError("invalid application name")
    if not re.fullmatch(r"\d+(?:\.\d+){0,2}", version) or not build.isdecimal():
        raise ValueError("invalid version or build number")
    if len(args.native) > 255:
        raise ValueError("too many native modules")
    runtime = args.bin.resolve(strict=True)
    destination = args.output.absolute()
    if destination.suffix != ".app" or os.path.lexists(destination):
        raise ValueError("output must be a new .app path")
    config = dict(name=name, identifier=identifier, adapters=len(args.native),
                  bridge=bool(args.zig_lib), window=validate_window(args.app_window))
    info = {
        "CFBundleDevelopmentRegion": "en", "CFBundleName": name,
        "CFBundleDisplayName": name, "CFBundleExecutable": "mini-nsh-app",
        "CFBundleIdentifier": identifier, "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version,
        "CFBundleVersion": build, "NSHighResolutionCapable": True,
        "NSPrincipalClass": "NSApplication",
    }
    if manifest.get("schemes"):
        # The compiler validates claims before publishing the bundle.
        schemes = list(dict.fromkeys(s.lower() for s in manifest["schemes"]))
        info["CFBundleURLTypes"] = [{"CFBundleURLName": identifier, "CFBundleURLSchemes": schemes}]
    if args.microphone:
        info["NSMicrophoneUsageDescription"] = args.microphone
    destination.parent.mkdir(parents=True, exist_ok=True)
    # Build beside the destination so a failed compile or signature never
    # publishes half a bundle. Sign only our copies of native libraries.
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        app = Path(tmp) / destination.name
        contents = app / "Contents"
        resources, frameworks = contents / "Resources", contents / "Frameworks"
        executable = contents / "MacOS" / info["CFBundleExecutable"]
        executable.parent.mkdir(parents=True)
        resources.mkdir()
        shutil.copyfile(runtime, executable)
        executable.chmod(0o755)
        (resources / "Runtime.json").write_text(json.dumps(config, ensure_ascii=False))
        command = [runtime]
        for path in args.dependency_root:
            command += ["--dependency-root", path.resolve(strict=True)]
        libraries = []
        for i, path in enumerate(args.native):
            path = path.resolve(strict=True)
            command += ["--native", path]
            libraries.append((path, f"adapter-{i}.dylib"))
        if args.zig_lib:
            libraries.append((args.zig_lib.resolve(strict=True), "bridge.dylib"))
        subprocess.run([*command, "--check-imports", entry], check=True)
        subprocess.run([*command, "--compile", entry, "-o", resources / "App.nshbc"], check=True)
        sounds = manifest.get("capabilities", {}).get("notifications", "capabilities" not in manifest)
        locales = package_resources(resources, sounds, manifest.get("locales"))
        if locales:
            info["CFBundleLocalizations"] = locales
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        for source, filename in libraries:
            frameworks.mkdir(exist_ok=True)
            target = frameworks / filename
            shutil.copyfile(source, target)
            target.chmod(0o755)
            subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", target], check=True)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", app], check=True)
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)
        if os.path.lexists(destination):
            raise FileExistsError(destination)
        app.rename(destination)
    print(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("entry", type=Path, help="TSX entry next to nsh.json")
    parser.add_argument("-o", "--output", type=Path, required=True)
    parser.add_argument("--bin", type=Path, default=Path(__file__).resolve().parents[1] / "zig-out/bin/mini-nsh-zig")
    parser.add_argument("--identifier", help="defaults to the project id with .mini-nsh-dev appended")
    parser.add_argument("--native", action="append", default=[], type=Path)
    parser.add_argument("--dependency-root", action="append", default=[], type=Path)
    parser.add_argument("--zig-lib", type=Path, help="dynamic library for the nsh-zig adapter")
    parser.add_argument("--app-window", help="secondary engine options as JSON")
    parser.add_argument("--microphone", help="microphone usage description for projects that record sound")
    args = parser.parse_args()
    try:
        package(args)
    except (KeyError, ValueError, OSError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
