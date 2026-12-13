"""Build the NSH 0.8/0.9 Rust adapter for one trusted native crate on macOS.

The application is a path dependency. Cargo runs in a separate workspace
and never rewrites the application's manifest or lockfile.
"""
import argparse
import ctypes
import tempfile
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tomllib

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("crate", type=Path)
parser.add_argument("--release", action="store_true")
parser.add_argument("--offline", action="store_true")
parser.add_argument("--features", default="")
parser.add_argument("--gpu", action=argparse.BooleanOptionalAction, default=None,
                    help="include the macOS GPU provider (default for crates using nsh-gpu)")
args = parser.parse_args()
crate = args.crate.resolve()
manifest = tomllib.loads((crate / "Cargo.toml").read_text())
package = manifest["package"]["name"]
# The adapter and app must agree on the Rust registry types. Prefer the
# exact core in the application's lockfile, including patch-level versions.
lock = crate / "Cargo.lock"
requirement = manifest["dependencies"]["nsh-core"]
if isinstance(requirement, dict):
    requirement = requirement["version"]
if lock.is_file():
    matches = [pkg["version"] for pkg in tomllib.loads(lock.read_text())["package"]
               if pkg["name"] == "nsh-core"]
    if len(matches) == 1:
        requirement = "=" + matches[0]
if not requirement.lstrip("=^~").startswith(("0.8", "0.9")):
    parser.error("expected an NSH 0.8 or 0.9 crate")
cache = repo / ".cache/native" / package
cache.mkdir(parents=True, exist_ok=True)
features = [name for name in args.features.split(",") if name]
gpu = "nsh-gpu" in manifest["dependencies"] if args.gpu is None else args.gpu
# Only NSH 0.9 exposes the pipeline refusal callback. The GPU ABI itself
# is the same for apps linked to either NSH registry.
events = gpu and requirement.lstrip("=^~").startswith("0.9")
gpu_dep = f'nsh-engine = {{version = {json.dumps(requirement)}, default-features = false, features = ["shader"], optional = true}}' if gpu else ""
source = repo / "tools/nsh-adapter/lib.rs"
(cache / "Cargo.toml").write_text(f"""
[workspace]
[package]
name = "mini-nsh-plugin"
version = "0.1.0"
edition = "2024"
publish = false

[lib]
name = {json.dumps("mini_" + package.replace("-", "_"))}
path = {json.dumps(str(source))}
crate-type = ["cdylib"]

[features]
module-cx = []
shader-events = ["gpu"]
default = {json.dumps(["shader-events"] if events else ["gpu"] if gpu else [])}
gpu = {json.dumps(["dep:nsh-engine"] if gpu else [])}

[dependencies]
{gpu_dep}
app = {{package = {json.dumps(package)}, path = {json.dumps(str(crate))}, features = {json.dumps(features)}}}
nsh-core = {{version = {json.dumps(requirement)}, features = ["declarations"]}}
serde_json = "1"
tokio = {{version = "1", features = ["rt-multi-thread", "time"]}}

[profile.dev]
debug = 0
strip = "none"
incremental = false
""")
if lock.is_file():
    shutil.copyfile(lock, cache / "Cargo.lock")
# Reuse shared dependencies, but give each crate a distinct library name.
command = ["cargo", "rustc", "--lib", "-j", "3", "--message-format=json-render-diagnostics"]
if args.release:
    command.append("--release")
if args.offline:
    command.append("--offline")


def compile_adapter(with_context):
    flags = ["--features", "module-cx"] if with_context else []
    if not args.release:
        flags.extend(["--", "-Cstrip=none"])
    build = subprocess.run(command + flags, cwd=cache, check=True, stdout=subprocess.PIPE, text=True)
    artifacts = [Path(name) for event in map(json.loads, build.stdout.splitlines())
                 if event["reason"] == "compiler-artifact" and event["target"]["src_path"] == str(source)
                 for name in event["filenames"] if name.endswith(".dylib")]
    if len(artifacts) != 1:
        raise RuntimeError(f"expected one adapter library from Cargo, found {artifacts}")
    return artifacts[0]


target = cache / f"{package}.dylib"
# Never truncate a mapped dylib during a rebuild.
with tempfile.TemporaryDirectory(dir=cache) as staging:
    # Probe the actual registry, including functions emitted by macros. Avoid
    # linking NSH's RustOp dispatcher in adapters that only use plain calls.
    probe = Path(staging) / "probe.dylib"
    shutil.copyfile(compile_adapter(False), probe)
    needs_context = ctypes.CDLL(str(probe)).mini_nsh_requires_module_cx
    needs_context.restype = ctypes.c_bool
    if needs_context():
        image = Path(staging) / target.name
        shutil.copyfile(compile_adapter(True), image)
    else:
        image = probe
    image.replace(target)


class Descriptor(ctypes.Structure):
    _fields_ = [("abi", ctypes.c_uint32), ("specifier", ctypes.c_char_p),
                ("declarations", ctypes.c_char_p)]


library = ctypes.CDLL(str(target))
load = library.mini_nsh_plugin_v7
load.restype = ctypes.POINTER(Descriptor)
plugin = load().contents
if plugin.abi != 7:
    raise ValueError("unsupported plugin ABI")
body = plugin.declarations.decode().replace("export declare ", "export ")
target.with_suffix(".d.ts").write_text(
    "declare module " + json.dumps(plugin.specifier.decode()) + " {\n" + body + "\n}\n"
)

print(target)
