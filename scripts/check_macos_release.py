"""Rebuild the local macOS runtime and AppKit library from tracked sources."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def build(root, *, cli_only=False):
    # Copy the working sources, including edits, without build outputs.
    files = subprocess.check_output(["git", "ls-files", "-z", "--", "build.zig", "build.zig.zon",
                                     "src", "types", "vendor"], cwd=repo)
    for name in files.rstrip(b"\0").split(b"\0"):
        path = Path(os.fsdecode(name))
        (root / path.parent).mkdir(parents=True, exist_ok=True)
        shutil.copyfile(repo / path, root / path)
    crate = root / "vendor/taffy_ffi"
    target = crate / "target"
    scratch = root / "cargo-build"
    scratch.mkdir()
    lock = digest(crate / "Cargo.lock")
    env = dict(os.environ, MACOSX_DEPLOYMENT_TARGET="14.0.0", CARGO_TARGET_DIR=str(scratch),
               CARGO_BUILD_BUILD_DIR=str(scratch), CARGO_INCREMENTAL="0",
               ZIG_GLOBAL_CACHE_DIR=str(root / "global"), ZIG_LOCAL_CACHE_DIR=str(root / "local"))
    # html5ever includes generated rules.rs by absolute path. Normalize
    # source locations at compile time, before archive creation and signing.
    cargo_home = Path(os.environ.get("CARGO_HOME", Path.home() / ".cargo")).resolve()
    env["CARGO_ENCODED_RUSTFLAGS"] = "\x1f".join(
        f"--remap-path-prefix={source}={dest}"
        for source, dest in [(Path.home(), "/builder"), (cargo_home, "/cargo"), (root, "/mini-nsh")])
    env["CFLAGS"] = f"-ffile-prefix-map={cargo_home}=/cargo -ffile-prefix-map={root}=/mini-nsh"
    # Some Cargo wrappers ignore CARGO_TARGET_DIR and reuse shared artifacts.
    # Use the toolchain Cargo where available and reject any cached crate.
    cargo = subprocess.check_output(["rustup", "which", "cargo"], text=True).strip() if shutil.which("rustup") else "cargo"
    report = subprocess.check_output([cargo, "build", "--release", "--locked", "--offline", "-j", "4",
                                      "--message-format=json-render-diagnostics", "--manifest-path", crate / "Cargo.toml"],
                                     cwd=root, env=env, text=True)
    artifacts = [row for row in map(json.loads, report.splitlines()) if row["reason"] == "compiler-artifact"]
    if not artifacts or any(row["fresh"] for row in artifacts):
        raise RuntimeError("Expected every Cargo target to be rebuilt")
    print(f"Rebuilt {len(artifacts)} Rust targets", flush=True)
    # Retain only the archive while linking Zig in this private workspace.
    (target / "release").mkdir(parents=True)
    (scratch / "release/libtaffy_ffi.a").rename(target / "release/libtaffy_ffi.a")
    shutil.rmtree(scratch)
    if os.fsencode(root) in (target / "release/libtaffy_ffi.a").read_bytes():
        raise RuntimeError("The Rust archive embeds the temporary build root")
    if digest(crate / "Cargo.lock") != lock:
        raise RuntimeError("Cargo.lock changed during the release build")
    steps = ["install"] if cli_only else ["install", "embed"]
    subprocess.run(["zig", "build", *steps, "-Doptimize=ReleaseFast", "-Dskip-cargo=true",
                    "-j4", "--summary", "all"], cwd=root, env=env, check=True)
    out = root / "zig-out"
    cli = out / "bin/nz"
    lib = out / "lib/libmini_nsh.dylib"
    for path in ([cli] if cli_only else [cli, lib]):
        image = path.read_bytes()
        if any(os.fsencode(directory) in image for directory in (Path.home(), root, cargo_home)):
            raise RuntimeError(f"{path.name} contains a local build path")
        commands = subprocess.check_output(["xcrun", "vtool", "-show-build", path], text=True)
        if not re.search(r"minos\s+14\.0\s", commands):
            raise RuntimeError(commands)
        subprocess.run(["codesign", "--verify", "--strict", path], check=True)
    subprocess.run([cli, "--headless", "--tsx", repo / "examples/Counter.tsx", "--press", "Increment (+1)",
                    "--expect-text", "Count: 1"], cwd=root, env=dict(env, HOME=str(root)), check=True)
    files = [target / "release/libtaffy_ffi.a", cli]
    if not cli_only:
        files.extend([lib, out / "include/NSHAppView.h"])
    hashes = {path.name: digest(path) for path in files}
    print("Cargo.lock", lock, flush=True)
    for name, value in hashes.items():
        print(name, value, flush=True)
    return hashes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--twice", action="store_true", help="compare hashes from two fresh directories")
    args = parser.parse_args()
    baseline = None
    for _ in range(2 if args.twice else 1):
        with tempfile.TemporaryDirectory() as tmp:
            hashes = build(Path(tmp).resolve())
        if baseline is not None:
            changed = [k for k in baseline if baseline[k] != hashes[k]]
            if changed:
                raise RuntimeError(f"Clean build hashes differ for {changed}")
            print("Both clean builds matched")
        baseline = hashes


if __name__ == "__main__":
    main()
