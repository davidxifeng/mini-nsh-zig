"""Read Native Shell scripts without executing or rewriting upstream code."""
import hashlib
import json
from pathlib import Path
import re
import subprocess

MAC_DOMAINS = ("macos", "desktop")


def revision(path):
    # A temporary copy may live inside a different project's working tree.
    if not (path / ".git").exists():
        return None
    return subprocess.check_output(["git", "-C", path, "rev-parse", "HEAD"], text=True).strip()


def sha256(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def read_script(domain):
    """Only a gallery tap starts a case. Comments and blank lines never end one."""
    script = domain / "script.txt"
    preamble, cases = [], {}
    current = None
    for line, raw in enumerate(script.read_text().splitlines(), 1):
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        text = raw.lstrip()
        if text.startswith("tap id:case-"):
            name = text.removeprefix("tap id:case-").rstrip()
            if not re.fullmatch(r"[\w-]+", name) or name in cases:
                raise ValueError(f"{script}:{line}: invalid or duplicate case {name!r}")
            source = domain / (name + ".tsx")
            if not source.is_file():
                raise FileNotFoundError(source)
            current = {"id": f"{domain.name}/{name}", "source": source.name,
                       "tap_line": line, "steps": [], "covers": []}
            cases[name] = current
            continue
        instruction = {"line": line, "text": text}
        if current is None:
            preamble.append(instruction)
        elif text.startswith("covers "):
            current["covers"].append(instruction)
        else:
            # Keep unknown commands. The driver must report them, never skip.
            current["steps"].append(instruction)
    if not cases:
        raise ValueError(f"{script}: no cases selected")
    return {"preamble": preamble, "cases": cases}


def mac_inventory(cases_root):
    """Preserve resource paths and hashes as well as the ordered instructions."""
    suites = {}
    for name in MAC_DOMAINS:
        domain = cases_root / name
        suite = read_script(domain)
        files = {}
        for path in sorted(domain.rglob("*")):
            if path.is_symlink():
                raise ValueError(f"cannot stage symlink {path}")
            if path.is_file():
                files[path.relative_to(domain).as_posix()] = sha256(path)
        manifest = json.loads((domain / "nsh.json").read_text())
        theme = manifest.get("theme")
        if isinstance(theme, str) and Path(theme).as_posix() not in files:
            raise ValueError(f"{domain}: theme not in domain: {theme}")
        suite.update(manifest=manifest, files_sha256=files)
        suites[name] = suite
    return suites
