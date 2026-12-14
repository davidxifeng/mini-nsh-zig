"""Build the macOS arm64 nz archive, checksum and formula without publishing."""
import gzip
import io
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import tarfile
import tempfile

from check_macos_release import build, digest, repo


# These crates ship a license in their upstream repository only, or embed
# third-party assets. Fetch notices at the revision recorded by Cargo.
extra = {
    "rust-i18n-support": ("LICENSE", "d6fde6c28ecbccfc7f6d97c0badbb14bbea2cc8f5e81a8c1537204bdfed9a6d5"),
    "taffy": ("LICENSE", "f97daf1a0124413dccf399a4e6626b4b74acd05282f80b6d64ac82225650b77a"),
    "wuff": ("LICENSE", "4b373ba4395e35d44ba1f41202c179b57ca3c5ba5e4a1aaafa1547aede7e1eb7"),
    "two-face": ("generated/acknowledgements_full.md", "55be6f98f911df5cecc95275d95b75a916c3f4efb5f0dd322c7f835a60aedeab"),
}


def notices():
    import hashlib
    sysroot = Path(subprocess.check_output(["rustc", "--print", "sysroot"], text=True).strip())
    zig = subprocess.check_output(["zig", "env"], text=True)
    zig_root = Path(re.search(r'\.zig_exe = "([^"]+)"', zig)[1]).parents[1]
    chunks = ["Third-party notices for nz", "Zig", (zig_root / "LICENSE").read_text()]
    for filename in ("vendor/quickjs/LICENSE", "src/core/emoji/emoji.LICENSE.txt", "src/platform/apple/menu/LICENSE-APACHE"):
        chunks.extend([filename, (repo / filename).read_text()])
    meta = json.loads(subprocess.check_output([
        "cargo", "metadata", "--format-version=1", "--locked", "--offline",
        "--filter-platform", "aarch64-apple-darwin", "--manifest-path", repo / "vendor/taffy_ffi/Cargo.toml"]))
    crates = {p["name"]: Path(p["manifest_path"]).parent for p in meta["packages"]}
    for pkg in meta["packages"]:
        if not pkg["source"]:
            continue
        name = pkg["name"]
        root = Path(pkg["manifest_path"]).parent
        chunks.append(f"{name} {pkg['version']} ({pkg['license']})\n{pkg['repository'] or ''}")
        files = sorted(f for f in root.iterdir() if f.is_file() and
                       f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "COPYRIGHT", "NOTICE")))
        if name == "alloc-stdlib":
            files.append(crates["alloc-no-stdlib"] / "LICENSE")
        elif name == "mac":
            files.append(sysroot / "share/doc/rust/licenses/Apache-2.0.txt")
        elif name == "nsh-i18n":
            files.append(repo / "src/platform/apple/menu/LICENSE-APACHE")
        elif name == "onig_sys":
            files.append(root / "oniguruma/COPYING")
        if not files and name not in extra:
            raise RuntimeError(f"Check the license for {name}")
        chunks.extend(f.read_text() for f in files)
        if name in extra:
            rel, expected = extra[name]
            rev = json.loads((root / ".cargo_vcs_info.json").read_text())["git"]["sha1"]
            owner_repo = pkg["repository"].removeprefix("https://github.com/").removesuffix(".git")
            url = f"https://raw.githubusercontent.com/{owner_repo}/{rev}/{rel}"
            raw = subprocess.check_output(["curl", "-fsSL", "--retry", "2", "--max-time", "30", url])
            if hashlib.sha256(raw).hexdigest() != expected:
                raise RuntimeError(f"Review updated notices for {name}")
            chunks.extend([url, raw.decode()])
    return {"THIRD-PARTY-NOTICES.txt": "\n\n".join(chunks).encode(),
            "Rust-library.html": (sysroot / "share/doc/rust/COPYRIGHT-library.html").read_bytes()}


def package(binary):
    version = re.search(r'\.version = "([^"]+)"', (repo / "build.zig.zon").read_text())[1]
    if subprocess.check_output([binary, "--version"], text=True).strip() != f"nz {version}":
        raise RuntimeError("Unexpected nz version")
    subprocess.run(["xcrun", "lipo", binary, "-verify_arch", "arm64"], check=True)
    subprocess.run(["codesign", "--verify", "--strict", binary], check=True)
    files = {"nz": binary.read_bytes(), **notices()}
    name = f"nz-{version}-macos-arm64"
    dist = repo / "dist"
    dist.mkdir(exist_ok=True)
    archive = dist / f"{name}.tar.gz"
    # Normalize ownership, permissions and times so identical inputs have the same checksum.
    with gzip.GzipFile(archive, "wb", mtime=0) as gz, tarfile.open(mode="w", fileobj=gz) as tar:
        for leaf, data in files.items():
            if os.fsencode(Path.home()) in data:
                raise RuntimeError(f"Local home directory found in {leaf}")
            info = tarfile.TarInfo(f"{name}/{leaf}")
            info.size = len(data)
            info.mode = 0o755 if leaf == "nz" else 0o644
            tar.addfile(info, io.BytesIO(data))
    sha = digest(archive)
    (dist / f"{archive.name}.sha256").write_text(f"{sha}  {archive.name}\n")
    template = (repo / "scripts/nz.rb.in").read_text()
    (dist / "nz.rb").write_text(template.replace("@VERSION@", version).replace("@SHA256@", sha))
    print(archive.name, sha)


if __name__ == "__main__":
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise SystemExit("Build the nz release on Apple Silicon")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        build(root, cli_only=True)
        package(root / "zig-out/bin/nz")
