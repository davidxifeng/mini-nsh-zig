"""Run the upstream nsh headless test runner against isolated copies of mymd."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from mymd_safety import PATCH, REPO, revision, sha256, stage

CASES = ("autosave", "close_pending", "close_failed", "switch_failed", "notification")


def measure(root, source, with_fix):
    project = root / "project"
    stage(source, project, with_fix)
    for name in ("Cargo.toml", "Cargo.lock", "tsconfig.json"):
        shutil.copyfile(source / name, project / name)
    shutil.copytree(source / "crates", project / "crates")
    lock = Path(".nsh/rust/Cargo.lock")
    if (source / lock).is_file():
        (project / lock).parent.mkdir(parents=True)
        shutil.copyfile(source / lock, project / lock)
    vaults = {name: root / name for name in CASES}
    for name, vault in vaults.items():
        vault.mkdir()
        (vault / "note.md").write_bytes(b"# Note\n")
        (vault / "other.md").write_bytes(b"# Other\n")
    code = (REPO / "tests/native/mymd/Save.test.tsx").read_text()
    (project / "Save.test.tsx").write_text(code.replace("__VAULTS__", json.dumps(vaults, default=str)))
    try:
        for name, vault in vaults.items():
            if name.endswith("_failed"):
                vault.chmod(0o500)
        # No --target. The Rust headless runner never opens a macOS window.
        result = subprocess.run(["nsh", "test", "Save.test.tsx"], cwd=project, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, timeout=300)
    finally:
        for vault in vaults.values():
            vault.chmod(0o700)
    print(result.stdout)
    result.check_returncode()
    rows = [json.loads(line.split("MYMD_OBS ", 1)[1]) for line in result.stdout.splitlines() if "MYMD_OBS " in line]
    assert sorted(row["scenario"] for row in rows) == sorted(CASES)
    for row in rows:
        name = row["scenario"]
        vault = vaults[name]
        row["disk"] = (vault / "note.md").read_bytes().decode()
        assert (vault / "other.md").read_bytes() == b"# Other\n"
        assert not list(vault.glob(".stoatmd-write-*"))
        if name.endswith("_failed"):
            safe = (not row["quit"] and row["error"] and row["selected"] == "note.md" and
                    row["editor"] == "晚安# Note\n" and row["disk"] == "# Note\n")
        elif name == "notification" and not row["quit"]:
            row["status"] = "notification_only"
            continue
        else:
            safe = row["disk"] == "晚安# Note\n" and (row["quit"] == (name != "autosave"))
        row["status"] = "pass" if safe else "fail"
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mymd", type=Path, default=REPO.parent / "mymd")
    parser.add_argument("--with-fix", action="store_true")
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    nsh = subprocess.check_output(["nsh", "--version"], text=True).strip()
    with tempfile.TemporaryDirectory() as tmp:
        rows = measure(Path(tmp).resolve(), args.mymd, args.with_fix)
    report = dict(nsh=nsh, mymd=revision(args.mymd), patch_sha256=sha256(PATCH) if args.with_fix else None,
                  results=rows)
    output = json.dumps(report, ensure_ascii=False, indent=2)
    print(output)
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(output + "\n")
    return int(any(r["status"] == "fail" or (args.with_fix and r["status"] != "pass") for r in rows))


if __name__ == "__main__":
    raise SystemExit(main())
