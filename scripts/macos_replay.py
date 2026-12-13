"""Replay Native Shell macOS cases in isolated, windowless VMs.

Like compat.sh's run_reference/run_case, mount a single case and pass its steps
to the native UI test driver. Keep the project intact for TSX, then remove it
before loading NSHB. This suite never dispatches OS input or runs the gallery.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tempfile

from upstream_cases import inspect_imports, mac_inventory, revision, sha256

REPO = Path(__file__).resolve().parents[1]
PILOT = ("desktop/window-open", "desktop/window-element", "desktop/window-ref",
         "desktop/window-access", "desktop/launch-at-login", "macos/application-refused")
FOCUS = ("desktop/home-dir-access", "macos/mod-keymap-pass", "macos/mod-keymap-focus",
         "macos/mod-keymap-for-focus", "macos/mod-keymap-over-focused",
         "macos/base-dialog-focus", "macos/base-sheet-focus")
INTERACTION = ("macos/base-select-cover", "desktop/tray-click")
WINDOW_PROPS = ("macos/desktop-props", "desktop/window-props")
LINKED = PILOT + FOCUS + INTERACTION + WINDOW_PROPS + ("macos/material-composition", "macos/mod-access-denied")
LINKED += ("macos/mod-standard-system",)
LINKED += ("macos/mod-standard-files",)
LINKED += ("desktop/link-hover",)
LINKED += ("desktop/scrollbar-hover",)
LOADERS = ("tsx", "bytecode")
ASSERTIONS = ("expect", "absent", "frame", "prop", "noprop", "style", "nostyle", "log")

# Pin first diagnostics independently of the checker. Unsupported modules
# stop the resolver before it can enumerate any exports from that module.
BLOCKERS = {
    "macos/base-split-view-widths": ("nsh/base", ("NavPage", "NavStack", "SplitView", "createNavStack")),
    "macos/base-dock": ("nsh/base", ("DockArea",)),
    "macos/web-send-input": ("nsh", ("WebView",)),
}


def known_blocker(key, check):
    if key not in BLOCKERS or check["ok"]:
        return False
    module, names = BLOCKERS[key]
    source = key.split("/")[1] + ".tsx"
    if names:
        first = f"[imports] {source}: missing export '{names[0]}' from '{module}'"
        reason = "error: InvalidImports"
    else:
        first = f"[imports] Cannot resolve '{module}' from '{source}'"
        reason = "error: UnsupportedModule"
    return (check["reason"] == reason and check["detail"] == first and
            check["missing"] == [f"{module}.{name}" for name in names])


def isolate_imports(binary, path):
    """Probe the pinned cases' single-line imports separately, without evaluation."""
    probes = []
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp) / path.name
        for line, statement in enumerate(path.read_text().splitlines(), 1):
            if not statement.startswith("import "):
                continue
            if not re.fullmatch(r'import .+ from "[^"]+";', statement):
                raise ValueError(f"unsupported import probe at {path}:{line}")
            source.write_text(statement + "\n")
            check = inspect_imports(binary, source)
            probes.append(dict(line=line, statement=statement, ok=check["ok"], reason=check["reason"],
                               detail=check["detail"], missing=check["missing"]))
    return probes


class Unsupported(ValueError):
    def __init__(self, instruction):
        self.instruction = instruction
        super().__init__(f"unsupported instruction at line {instruction['line']}: {instruction['text']}")


def viewport(suite):
    size = "390x844"  # run_reference default unless the domain overrides it
    for step in suite["preamble"]:
        if step["text"] == "platform macos":
            continue
        match = re.fullmatch(r"viewport ([1-9][0-9]*) ([1-9][0-9]*)", step["text"])
        if not match:
            raise Unsupported(step)
        size = "x".join(match.groups())
    return size


def translate(step):
    # Exactly one CLI action for each step. Upstream 'expect' waits for
    # asynchronous text, 'absent' checks immediately and 'wait' uses VM time.
    op, _, value = step["text"].partition(" ")
    if op == "expect" and value:
        return "--await-text", "1500 " + value
    if op == "event" and (hover := re.fullmatch(r"id:(\S+) onMouse(Enter|Leave)", value)):
        return "--hover", hover[1] + " " + hover[2].lower()
    if op == "log" and value:
        return "--expect-log", value
    if op == "absent" and value:
        return "--expect-absent", value
    if op == "tap" and re.fullmatch(r"id:\S+", value):
        return "--press-id", value[3:]
    if op == "tap" and value.startswith("text:") and value[5:]:
        return "--press", value[5:]
    if op == "style" and re.fullmatch(r'label:"[^"]+" \S+ .+', value):
        return "--expect-style", value
    if op in ("prop", "style") and re.fullmatch(r"id:\S+ \S+ .+", value):
        return "--expect-" + op, value[3:]
    if op in ("noprop", "nostyle") and re.fullmatch(r"id:\S+ \S+", value):
        return "--expect-no-" + op[2:], value[3:]
    if op == "frame" and value:
        return "--expect-frame", value
    if op == "touch" and (value == "end" or re.fullmatch(r"start (?:text|id):\S+ -?\d+ -?\d+", value)):
        return "--touch", value
    if op == "tray" and re.fullmatch(r"click(?: -?\d+ -?\d+ \d+ \d+)?", value):
        event = {"event": "trayClick"}
        if value != "click":
            event["frame"] = list(map(int, value.split()[1:]))
        return "--desktop-event", json.dumps(event)
    if op == "key" and value:
        return "--key", value
    if op == "wait" and value.isdigit():
        return "--advance-ms", value
    raise Unsupported(step)


def invoke(command, cwd):
    return subprocess.run(command, cwd=cwd, capture_output=True, text=True, errors="replace", timeout=45)


def outcome(row, result):
    steps = row["steps"]
    log = result.stderr
    if result.returncode == 0:
        marker = re.search(r"^\[(headless|offscreen)\] initial_items=\d+ steps=(\d+) passed$", log, re.M)
        if not marker or int(marker[2]) != len(steps):
            raise ValueError("driver did not acknowledge the complete headless plan")
        row["backend"] = marker[1]
        row["status"] = "pass"
        completed = len(steps)
    else:
        error = re.search(r"^error: (\w+)", log, re.M)
        where = re.search(r"^\[test\] failed step=(\d+) action=(\w+)$", log, re.M)
        row["diagnostic"] = log[:1200]
        if not where or not error or not 1 <= int(where[1]) <= len(steps):
            row.update(status="blocked", layer="driver", reason="driver, startup or teardown failure")
            return
        completed = int(where[1]) - 1
        step = steps[completed]
        if where[2] != translate(step)[0][2:].replace("-", "_"):
            raise ValueError("driver reported a different action for the failing step")
        row.update(status="fail", layer="unknown", first_line=step["line"], reason=error[1])
        step.update(status="fail", observed=error[1])
    for step in steps[:completed]:
        step["status"] = "pass"
        if step["assertion"]:
            step["observed"] = ("absent" if step["text"].startswith(("absent ", "noprop ", "nostyle "))
                                else step["text"].partition(" ")[2])


def replay(binary, domain, suite, case, loaders):
    rows = []
    for loader in loaders:
        rows.append(dict(id=case["id"], loader=loader, mode="isolated", status="blocked",
                         source_sha256=suite["files_sha256"][case["source"]],
                         manifest_sha256=suite["files_sha256"]["nsh.json"],
                         steps=[dict(s, assertion=s["text"].partition(" ")[0] in ASSERTIONS,
                                     status="unreached") for s in case["steps"]]))
    # Link the original subject once. Both loaders need the same imports.
    # No bytecode or VM is created when this precondition fails.
    try:
        size = viewport(suite)
        source = domain / case["source"]
        check = inspect_imports(binary, source)
        if not check["ok"]:
            probes = isolate_imports(binary, source)
            failures = [p for p in probes if not p["ok"]]
            known = (known_blocker(case["id"], check) and len(failures) == 1 and
                     known_blocker(case["id"], failures[0]))
            for row in rows:
                row.update(layer="link", viewport=size, known_blocker=known,
                           first_line=case["tap_line"], reason=check["reason"], diagnostic=check["detail"],
                           missing=check["missing"], import_probes=probes)
            return rows
        options = [arg for step in case["steps"] for arg in translate(step)]
        if not any(s["assertion"] for s in rows[0]["steps"]):
            for row in rows:
                row["reason"] = "case has no assertions"
            return rows
    except Unsupported as error:
        for row in rows:
            row.update(layer="driver", first_line=error.instruction["line"], reason=str(error))
        return rows
    except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
        for row in rows:
            row.update(layer="checker", reason=str(error))
        return rows

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp).resolve()
        staged = work / "project"
        shutil.copytree(domain, staged)
        entry = staged / "Pilot.tsx"
        if entry.exists():
            raise ValueError(f"reserved pilot entry exists in {domain}")
        # Keep the domain's main window and the original, possibly anonymous,
        # default export. Only the gallery selector is replaced.
        entry.write_text('import { mount } from "nsh";\nimport { Window } from "nsh/desktop";\n'
                         f'import Subject from "./{Path(case["source"]).stem}";\n'
                         'mount(() => <Window id="main"><Subject /></Window>);\n')
        archive = work / "pilot.nshbc"
        for row in rows:
            loader = row["loader"]
            row["viewport"] = size
            directory = work / loader
            directory.mkdir()
            try:
                if loader == "bytecode":
                    build = invoke([binary, "--compile", entry, "-o", archive], work)
                    if build.returncode:
                        row.update(layer="compiler", reason="compile failed", diagnostic=build.stderr[:1200])
                        continue
                    shutil.rmtree(staged)
                    row["detached"] = True
                command = [binary, "--headless", "--" + loader, entry if loader == "tsx" else archive,
                           "--viewport", size, "--data-dir", directory, *options]
                outcome(row, invoke(command, work))
            except (OSError, ValueError, subprocess.TimeoutExpired) as error:
                row.update(status="blocked", layer="driver", reason=str(error))
    return rows


def show(row):
    assertions = [s for s in row["steps"] if s["assertion"]]
    passed = sum(s["status"] == "pass" for s in assertions)
    print(f"{row['id']:30} {row['loader']:9} {row['status']:7} {passed:2}/{len(assertions):2} assertions", flush=True)
    if row["status"] != "pass":
        print(f"  {row['id'].split('/')[0]}/script.txt:{row.get('first_line', '?')} {row['reason']}")
        if row.get("diagnostic"):
            print(row["diagnostic"][:500])


def compare(before, after):
    """Track verdicts independently of changes to the reference inputs."""
    if before.get("version") != after["version"]:
        raise ValueError("incompatible replay report version")
    previous = {(r["id"], r["loader"], r["mode"]): r for r in before["results"]}
    changes = []
    for row in after["results"]:
        key = (row["id"], row["loader"], row["mode"])
        domain = row["id"].split("/")[0]
        old = previous.get(key)
        change = dict(id=row["id"], loader=row["loader"], status=row["status"])
        if old is None:
            change["transition"] = "new"
        else:
            change["previous"] = old["status"]
            change["inputs_changed"] = (before["mac_suites"][domain]["files_sha256"] !=
                                        after["mac_suites"][domain]["files_sha256"])
            if (old["status"] == row["status"] == "blocked" and
                    any(old.get(k) != row.get(k) for k in ("reason", "diagnostic", "missing"))):
                change["transition"] = "changed"
            elif old["status"] == row["status"]:
                change["transition"] = "unchanged"
            elif old["status"] == "pass":
                change["transition"] = "regression"
            elif row["status"] == "pass":
                change["transition"] = "recovered"
            else:
                change["transition"] = "changed"
        changes.append(change)
    return {"reference_changed": before["reference"] != after["reference"], "rows": changes}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=REPO.parent / "native-shell")
    parser.add_argument("--bin", type=Path, default=REPO / "zig-out/bin/mini-nsh-zig")
    select = parser.add_mutually_exclusive_group()
    select.add_argument("--case", metavar="DOMAIN/NAME")
    select.add_argument("--suite", choices=("pilot", "linked", "all"), default="all")
    parser.add_argument("--allow-known-blockers", action="store_true",
                        help="CI only: accept exactly the M1 link baseline for the full two-loader run")
    parser.add_argument("--loader", choices=LOADERS)
    parser.add_argument("--json", type=Path)
    parser.add_argument("--compare", type=Path, help="compare selected cases to an earlier JSON report")
    args = parser.parse_args()
    cases = args.root.resolve() / "tests/compat/cases"
    binary = args.bin.resolve(strict=True)
    suites = mac_inventory(cases)
    discovered = [c["id"] for s in suites.values() for c in s["cases"].values()]
    if args.case and args.case not in discovered:
        parser.error(f"case not selected by upstream scripts: {args.case}")
    if args.allow_known_blockers and (args.case or args.suite != "all" or args.loader):
        parser.error("--allow-known-blockers requires all cases and both loaders")
    selected = [args.case] if args.case else {"pilot": PILOT, "linked": LINKED, "all": discovered}[args.suite]
    loaders = [args.loader] if args.loader else LOADERS
    report = dict(version=1, revision=revision(REPO), reference=revision(args.root),
                  platform=platform.platform(), machine=platform.machine(), command=sys.argv,
                  python=platform.python_version(), adapters=[],
                  zig=subprocess.check_output(["mise", "exec", "--", "zig", "version"], cwd=REPO, text=True).strip(),
                  binary_sha256=sha256(binary), evidence="upstream script expectations",
                  mac_suites=suites, results=[])
    for key in selected:
        domain, name = key.split("/")
        suite = suites[domain]
        case = suite["cases"][name]
        for row in replay(binary, cases / domain, suite, case, loaders):
            row["step_counts"] = dict(Counter(s["status"] for s in row["steps"]))
            row["assertion_counts"] = dict(Counter(s["status"] for s in row["steps"] if s["assertion"]))
            report["results"].append(row)
            show(row)
    statuses = Counter(row["status"] for row in report["results"])
    assertions = Counter(s["status"] for r in report["results"] for s in r["steps"] if s["assertion"])
    steps = Counter(s["status"] for r in report["results"] for s in r["steps"])
    report.update(outcomes=dict(statuses), assertions=dict(assertions), steps=dict(steps))
    if args.compare:
        diff = compare(json.loads(args.compare.read_text()), report)
        report["diff"] = diff
        print("Compared", dict(Counter(row["transition"] for row in diff["rows"])),
              "changed domain inputs", sum(row.get("inputs_changed", False) for row in diff["rows"]))
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print("Outcomes", dict(statuses), "assertions", dict(assertions), "steps", dict(steps))
    if args.allow_known_blockers:
        if set(selected) != set(LINKED) | set(BLOCKERS):
            print("Case inventory changed, review the M1 baseline", file=sys.stderr)
            return 1
        return int(any(not (r["status"] == "pass" if r["id"] in LINKED else r.get("known_blocker"))
                       for r in report["results"]))
    return int(statuses["pass"] != len(selected) * len(loaders))


if __name__ == "__main__":
    raise SystemExit(main())
