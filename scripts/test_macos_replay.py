"""Check all linked Mac cases, then prove two failures in private script copies."""
import argparse
from collections import Counter
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from macos_replay import LOADERS, LINKED, REPO

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--root", type=Path, default=REPO.parent / "native-shell")
parser.add_argument("--bin", type=Path, default=REPO / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--report", type=Path, required=True, help="fresh full replay JSON")
args = parser.parse_args()
report = json.loads(args.report.read_text())
suites = report["mac_suites"]
assert {d: len(s["cases"]) for d, s in suites.items()} == {"desktop": 10, "macos": 16}
assert sum(len(c["covers"]) for s in suites.values() for c in s["cases"].values()) == 79
assert report["outcomes"] == {"pass": 2 * len(LINKED)}
for loader in LOADERS:
    runs = [r for r in report["results"] if r["loader"] == loader]
    assert [r["id"] for r in runs] == list(LINKED)
    counts = Counter()
    claims = 0
    for row in runs:
        domain, name = row["id"].split("/")
        case = suites[domain]["cases"][name]
        claims += len(case["covers"])
        assert row["viewport"] == ("1200x800" if domain == "macos" else "390x844")
        if any(s["text"].startswith(("key tab", "touch ", "tray ", "prop ")) for s in row["steps"]):
            assert row["backend"] == "offscreen"
        assert loader == "tsx" or row["detached"]
        assert [(s["line"], s["text"]) for s in row["steps"]] == [(s["line"], s["text"]) for s in case["steps"]]
        assert all(s["status"] == "pass" for s in row["steps"])
        counts.update(s["text"].partition(" ")[0] for s in row["steps"])
    assert counts == {"expect": 66, "absent": 9, "tap": 26, "wait": 3, "key": 23,
                      "frame": 2, "touch": 4, "tray": 2, "prop": 11, "noprop": 1,
                      "style": 10, "nostyle": 1} and claims == 28
assert report["assertions"] == {"pass": 200}


def negative(root, script, lines, index, replacement, status):
    changed = lines.copy()
    changed[index] = replacement
    script.write_text("\n".join(changed) + "\n")
    target = root / "negative.json"
    result = subprocess.run([sys.executable, Path(__file__).with_name("macos_replay.py"),
                             "--root", root, "--bin", args.bin, "--case", "desktop/window-open",
                             "--compare", args.report, "--json", target],
                            capture_output=True, text=True, timeout=60)
    assert result.returncode == 1, result
    failure = json.loads(target.read_text())
    assert failure["outcomes"] == {status: 2}, failure["outcomes"]
    assert all(d["transition"] == "regression" and d["inputs_changed"] for d in failure["diff"]["rows"])
    for row in failure["results"]:
        assert row["first_line"] == index + 1, row
        if status == "fail":
            assert row["reason"] == "TextTimeout"
            failed, = [s for s in row["steps"] if s["status"] == "fail"]
            assert failed["line"] == index + 1 and failed["text"] == replacement
            assert failure["assertions"] == {"pass": 18, "fail": 2, "unreached": 4}
        else:
            assert replacement in row["reason"] and failure["assertions"] == {"unreached": 24}
    print(f"negative control: {status} at desktop/script.txt:{index + 1}, both loaders, exit 1")


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    cases = Path("tests/compat/cases")
    for domain in suites:
        shutil.copytree(args.root / cases / domain, root / cases / domain)
    script = root / cases / "desktop/script.txt"
    lines = script.read_text().splitlines()
    # Change the second of two identical expectations, after the close action.
    start = lines.index("tap id:case-window-open")
    first = lines.index("expect Windows: main", start)
    second = lines.index("expect Windows: main", first + 1)
    negative(root, script, lines, second, "expect Windows: intentionally-wrong", "fail")
    negative(root, script, lines, lines.index("tap id:open", start), "unmapped id:open", "blocked")
