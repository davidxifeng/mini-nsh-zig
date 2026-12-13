"""Verify the M3 galleries, isolated matrix and exercise negative controls on private copies."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from macos_replay import LINKED, LOADERS, REPO, invoke, viewport

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--root", type=Path, default=REPO.parent / "native-shell")
parser.add_argument("--bin", type=Path, default=REPO / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--report", type=Path, required=True, help="fresh full replay JSON")
parser.add_argument("--gallery", type=Path, required=True)
args = parser.parse_args()
report = json.loads(args.report.read_text())
suites = report["mac_suites"]
# The second reviewed corpus adds one case switch, four taps and
# five assertions. Both corpora retain their complete asset fingerprints.
slider = int("base-slider-focus" in suites["macos"]["cases"])
linked = LINKED + (("macos/base-slider-focus",) if slider else ())
assert {d: len(s["cases"]) for d, s in suites.items()} == {"desktop": 10, "macos": 16 + slider}
assert sum(len(c["covers"]) for s in suites.values() for c in s["cases"].values()) == 79 + slider
# Native Shell e6c09eac4 and 0ebec9123. Pin the full inputs (including assets), even
# for CI checkouts without Git metadata. Review upstream changes separately.
fingerprints = {
    "macos": "0627f4586d6e6878e5264d691b93ba83a43112e97187334cb89d5fbc919e33c9" if slider else
             "b810865b7743d021a7316f94ff095d274eafca15bb1378fb7b39f28488b6d0c9",
    "desktop": "099062f875e028dfa95bf58b471deef20204b69c4a9b72e3de55c91b95cc9e33",
}
for domain, suite in suites.items():
    payload = json.dumps(suite["files_sha256"], sort_keys=True).encode()
    assert hashlib.sha256(payload).hexdigest() == fingerprints[domain], f"{domain} inputs changed"
assert report["outcomes"] == {"pass": 52 + 2 * slider}
galleries = json.loads(args.gallery.read_text())
for key in ("binary_sha256", "mac_suites", "reference"):
    assert galleries[key] == report[key]
assert galleries["outcomes"] == {"pass": 4}
assert galleries["assertions"] == {"pass": 392 + 10 * slider}
assert galleries["steps"] == {"pass": 596 + 20 * slider}
assert {(row["id"],row["loader"]) for row in galleries["results"]} == {
    (domain + "/App", loader) for domain in suites for loader in LOADERS
}
for row in galleries["results"]:
    domain = row["id"].split("/")[0]
    suite = suites[domain]
    assert row["mode"] == "gallery" and row["backend"] == "offscreen" and row["status"] == "pass"
    assert row["source_sha256"] == suite["files_sha256"]["App.tsx"]
    assert row["manifest_sha256"] == suite["files_sha256"]["nsh.json"]
    assert row["loader"] == "tsx" or row["detached"]
    assert row["viewport"] == ("1200x800" if domain == "macos" else "390x844")
    # Compare directly with the physical script, independent of the replay parser.
    lines = (args.root / "tests/compat/cases" / domain / "script.txt").read_text().splitlines()
    expected = [(i,line.lstrip()) for i,line in enumerate(lines,1) if line.strip()
                and not line.lstrip().startswith(("#", "platform ", "viewport ", "covers "))]
    assert [(s["line"],s["text"]) for s in row["steps"]] == expected
    assert all(s["status"] == "pass" and (not s["assertion"] or "observed" in s) for s in row["steps"])
assert sum(report["steps"].values()) == 2 * (272 + 9 * slider)
assert sum(report["assertions"].values()) == 2 * (196 + 5 * slider)
for loader in LOADERS:
    runs = [r for r in report["results"] if r["loader"] == loader]
    assert len(runs) == 26 + slider and {r["id"] for r in runs} == set(linked)
    counts = Counter()
    claims = 0
    for row in runs:
        domain, name = row["id"].split("/")
        case = suites[domain]["cases"][name]
        assert row["viewport"] == ("1200x800" if domain == "macos" else "390x844")
        assert [(s["line"], s["text"]) for s in row["steps"]] == [(s["line"], s["text"]) for s in case["steps"]]
        assert row["status"] == "pass"
        claims += len(case["covers"])
        if any(s["text"].startswith(("key tab", "touch ", "tray ", "prop ")) for s in row["steps"]):
            assert row["backend"] == "offscreen"
        assert loader == "tsx" or row["detached"]
        assert all(s["status"] == "pass" and (not s["assertion"] or "observed" in s) for s in row["steps"])
        counts.update(s["text"].split()[0] for s in row["steps"])
    assert counts == {"expect": 141, "absent": 13, "tap": 36 + 4 * slider, "wait": 5, "key": 23,
                                  "frame": 5, "touch": 8, "tray": 2, "prop": 12 + slider, "noprop": 1,
                                  "style": 18 + 4 * slider, "nostyle": 1, "log": 5, "event": 2}
    assert report["steps"].get("pass") == sum(counts.values()) * len(LOADERS)
    assert report["assertions"].get("pass") == sum(
        count for op, count in counts.items() if op not in {"tap", "wait", "key", "touch", "tray", "event"}
    ) * len(LOADERS)
    assert claims == sum(len(suites[d]["cases"][n]["covers"]) for d, n in (key.split("/") for key in linked))


def presentation(binary, root):
    plans = {
        "macos": [
            ("--press-id", "case-base-split-view-widths"),
            ("--expect-layer", "split-sidebar width 240"),
            ("--expect-layer", "split-content width 260"),
            ("--expect-layer", "split-content height 300"),
            ("--press-id", "case-base-dock"),
            ("--expect-layer", "parent:parent:parent:tab-b width 60"),
            ("--expect-layer", "parent:parent:parent:tab-a backgroundRed 0.2"),
            ("--click", "82 32"),
            ("--expect-text", "Count b: 0"),
            ("--expect-layer", "parent:parent:parent:tab-b backgroundRed 0.2"),
            ("--expect-prop", "parent:parent:parent:tab-b role tab"),
            ("--press-id", "case-material-composition"),
            ("--expect-layer", "material-surface material 1"),
            ("--expect-layer", "material-surface glass 0"),
        ],
        "desktop": [
            ("--press-id", "case-link-hover"),
            ("--expect-accessibility", 'destination {"role":"AXLink", "element":true}'),
            ("--press-id", "case-window-props"),
            ("--expect-prop", "corner desktop.windowResize bottomRight"),
            ("--press-id", "case-scrollbar-hover"),
            ("--click", "100 35"),
            ("--expect-text", "Shrink"),
            ("--click", "100 35"),
            ("--expect-text", "Grow"),
        ]
    }
    domains = root / "tests/compat/cases"
    for name, steps in plans.items():
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp).resolve()
            staged = work / name
            shutil.copytree(domains / name, staged)
            app = staged / "App.tsx"
            archive = work / "App.nshbc"
            for loader in LOADERS:
                data = work / loader
                data.mkdir()
                if loader == "bytecode":
                    invoke([binary, "--compile", app, "-o", archive], work).check_returncode()
                    shutil.rmtree(staged)
                result = invoke([binary, "--headless", "--" + loader, app if loader == "tsx" else archive,
                                 "--data-dir", data, "--viewport", viewport(suites[name]),
                                 *(arg for pair in steps for arg in pair)], work)
                assert result.returncode == 0 and "[offscreen]" in result.stderr and f"steps={len(steps)} passed" in result.stderr, result.stderr
                print(name, loader, len(steps), "presentation steps passed")


# Separate from the upstream step counts. Inspect native layers and AX
# and drive real AppKit hit testing on the same unmodified staged galleries.
presentation(args.bin.resolve(), args.root.resolve())


def negative(root, script, lines, index, replacement, status, case="desktop/window-open", reason="TextTimeout"):
    changed = lines.copy()
    changed[index] = replacement
    script.write_text("\n".join(changed) + "\n")
    target = root / "negative.json"
    # A runner error can also exit 1. Never reuse the preceding control's report.
    target.unlink(missing_ok=True)
    result = subprocess.run([sys.executable, Path(__file__).with_name("macos_replay.py"),
                             "--root", root, "--bin", args.bin, "--case", case,
                             "--compare", args.report, "--json", target],
                            capture_output=True, text=True, timeout=60)
    assert result.returncode == 1 and target.is_file(), result
    failure = json.loads(target.read_text())
    assert failure["outcomes"] == {status: 2}, failure["outcomes"]
    assert all(d["transition"] == "regression" and d["inputs_changed"] for d in failure["diff"]["rows"])
    for row in failure["results"]:
        assert row["first_line"] == index + 1, row
        if status == "fail":
            assert row["reason"] == reason, row["reason"]
            failed, = [s for s in row["steps"] if s["status"] == "fail"]
            assert failed["line"] == index + 1 and failed["text"] == replacement
            if case == "desktop/window-open":
                assert failure["assertions"] == {"pass": 18, "fail": 2, "unreached": 4}
        else:
            assert replacement in row["reason"] and failure["assertions"] == {"unreached": 24}
    print(f"negative control: {status} at {script.parent.name}/script.txt:{index + 1}, both loaders, exit 1")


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
    negative(root, script, lines, lines.index("prop id:close desktop.windowControl close"),
             "prop id:close desktop.windowControl maximize", "fail", "desktop/window-props", "PropMismatch")
    script = root / cases / "macos/script.txt"
    lines = script.read_text().splitlines()
    negative(root, script, lines, lines.index("log standard-system debug"),
             "log standard-system missing", "fail", "macos/mod-standard-system", "MissingLog")
    negative(root, script, lines, lines.index("style id:material-surface glassEffect regular interactive"),
             "style id:material-surface glassEffect regular", "fail", "macos/material-composition", "StyleMismatch")
    negative(root, script, lines, lines.index("frame parent:scroll:label:Kiwi 20 368 150 30"),
             "frame parent:scroll:label:Kiwi 20 367 150 30", "fail", "macos/base-select-cover", "FrameMismatch")
