"""Build the NSH 0.9 Rust adapter for one trusted native crate on macOS.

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
args = parser.parse_args()
crate = args.crate.resolve()
manifest = tomllib.loads((crate / "Cargo.toml").read_text())
package = manifest["package"]["name"]
cache = repo / ".cache/native" / package
cache.mkdir(parents=True, exist_ok=True)
features = [name for name in args.features.split(",") if name]
source = repo / "tools/nsh-adapter/lib.rs"
(cache / "Cargo.toml").write_text(f"""
[workspace]
[package]
name = "mini-nsh-plugin"
version = "0.1.0"
edition = "2024"
publish = false

[lib]
path = {json.dumps(str(source))}
crate-type = ["cdylib"]

[dependencies]
app = {{package = {json.dumps(package)}, path = {json.dumps(str(crate))}, features = {json.dumps(features)}}}
nsh-core = {{version = "=0.9.0", features = ["declarations"]}}
serde_json = "1"
tokio = {{version = "1", features = ["rt-multi-thread", "time"]}}

[profile.dev]
debug = 0
incremental = false
""")
if (crate / "Cargo.lock").is_file():
    shutil.copyfile(crate / "Cargo.lock", cache / "Cargo.lock")
command = ["cargo", "rustc", "--lib", "-j", "3"]
if args.release:
    command.append("--release")
if args.offline:
    command.append("--offline")
if not args.release:
    command.extend(["--", "-Cstrip=none"])
subprocess.run(command, cwd=cache, check=True, stdout=sys.stderr)
artifact = cache / "target" / ("release" if args.release else "debug") / "libmini_nsh_plugin.dylib"
target = cache / f"{package}.dylib"
# Never truncate a mapped dylib during a rebuild.
with tempfile.TemporaryDirectory(dir=cache) as staging:
    image = Path(staging) / target.name
    shutil.copyfile(artifact, image)
    image.replace(target)


class Descriptor(ctypes.Structure):
    _fields_ = [("abi", ctypes.c_uint32), ("specifier", ctypes.c_char_p),
                ("declarations", ctypes.c_char_p)]


library = ctypes.CDLL(str(target))
load = library.mini_nsh_plugin_v1
load.restype = ctypes.POINTER(Descriptor)
plugin = load().contents
if plugin.abi != 1:
    raise ValueError("unsupported plugin ABI")
body = plugin.declarations.decode().replace("export declare ", "export ")
target.with_suffix(".d.ts").write_text(
    "declare module " + json.dumps(plugin.specifier.decode()) + " {\n" + body + "\n}\n"
)

print(target)
