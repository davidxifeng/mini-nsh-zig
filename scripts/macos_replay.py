"""Run the original Native Shell macOS galleries or individual cases.

Both modes stage the whole domain, keep its inputs intact for TSX and
delete the project before starting the detached NSHB process.
"""
import argparse
from collections import Counter
import json
import os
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
LINKED += ("macos/mod-standard-system", "macos/mod-standard-files", "desktop/link-hover",
           "desktop/scrollbar-hover", "macos/base-split-view-widths", "macos/base-dock", "macos/web-send-input")
LOADERS = ("tsx", "bytecode")
ASSERTIONS = ("expect", "absent", "frame", "prop", "noprop", "style", "nostyle", "log",
              "drawing", "nodrawing", "animated", "origin", "statusbar", "listens")


def gallery(domain, suite):
    steps = []
    for name, case in suite["cases"].items():
        steps.append(dict(line=case["tap_line"], text="tap id:case-" + name))
        steps.extend(case["steps"])
    return dict(id=domain + "/App", source="App.tsx", steps=steps, tap_line=steps[0]["line"])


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


def view_action(step, op, value):
    match = re.fullmatch(r'((?:(?:parent|below|scroll):)*)(id|text|label):("[^"]*"|\S+) (.+)', value)
    if not match:
        raise Unsupported(step)
    prefix, kind, target, rest = match.groups()
    name = target.strip('"')
    selector = prefix + (name if kind == "id" else "label:" + target if kind == "label" else f'text:"{name}"')
    if op == "state":
        return "--view-state", selector + "\t" + rest
    if op == "listens":
        return "--expect-listener", selector + "\t" + rest
    event, _, args = rest.partition(" ")
    drag = {"onFileDragEnter": "move", "onFileDragLeave": "leave", "onFileDrop": "drop"}.get(event)
    items = []
    data = {}
    while args:
        field = re.match(r'([\w.]+)=("(?:\\.|[^"\\])*"|[^\s"]*)(?: +|$)', args)
        if not field:
            raise Unsupported(step)
        path, raw = field.groups()
        *parts, key = path.split(".")
        dest = data
        for part in parts:
            dest = dest.setdefault(part, {})
        try:
            # Text edits carry literal text even when it parses as JSON.
            value = raw if key == "text" and not raw.startswith('"') else json.loads(raw)
        except ValueError:
            value = raw
        if drag:
            if path not in ("uris", "links") or not isinstance(value, str):
                raise Unsupported(step)
            items.append({"file" if path == "uris" else "url": value})
        elif key in dest:
            raise Unsupported(step)
        else:
            dest[key] = value
        args = args[field.end():]
    if event == "onLoad" and ("width" in data or "height" in data):
        if "size" in data or any(type(data.get(k)) not in (int, float) for k in ("width", "height")):
            raise Unsupported(step)
        data["size"] = {k: data.pop(k) for k in ("width", "height")}
    if event == "onSelectionChange" and "text" in data:
        data.setdefault("dragging", False)
        for name_ in ("anchor", "focus"):
            key, offset = name_ + "Key", name_ + "Offset"
            if key in data or offset in data:
                if (name_ in data or key not in data or type(data.get(offset)) is not int or data[offset] < 0):
                    raise Unsupported(step)
                data[name_] = {"key": str(data.pop(key)), "offset": data.pop(offset)}
    if event == "onPaste":
        for name_, default in (("text", ""), ("html", ""), ("files", []), ("uris", []), ("tooLarge", [])):
            data.setdefault(name_, default)
    if event == "onDownload":
        data.setdefault("source", "transfer")
    if drag:
        if kind != "id" or prefix or " " in name or bool(items) != (drag != "leave"):
            raise Unsupported(step)
        return "--file-drag", name + " " + json.dumps({"phase": drag, "items": items, "single": True})
    return "--view-event", "\t".join((selector, event, json.dumps(data, ensure_ascii=False)))


def translate(step):
    # One CLI action per step. Headless::wait_for_gone also polls frames
    # during exit animations. Local --expect-absent remains instantaneous.
    op, _, value = step.get("macos", step["text"]).partition(" ")
    if op == "keyboard" and re.fullmatch(r"\d+(?:\.\d+)? \d+(?:\.\d+)?", value):
        height, duration = map(float, value.split())
        return "--device-event", json.dumps(dict(keyboard=dict(height=height, duration=duration)), allow_nan=False)
    if op == "statusbar" and value:
        fields = value.split()
        if (all(re.fullmatch(r"foreground=(?:light|dark|auto)|(?:hidden|animated)=(?:true|false)", f) for f in fields)
                and len({f.partition("=")[0] for f in fields}) == len(fields)):
            return "--expect-statusbar", value
        raise Unsupported(step)
    if op == "expect" and value:
        # A trailing onScroll delivery can intentionally take several seconds.
        return "--await-shown", "5000 " + value
    if op == "event" and (hover := re.fullmatch(r"((?:parent:)*)id:(\S+) onMouse(Enter|Leave)", value)):
        return "--hover", hover[1] + hover[2] + " " + hover[3].lower()
    if op in ("event", "listens", "state"):
        return view_action(step, op, value)
    if op == "tap" and value.startswith("span:") and value[5:]:
        return "--press-target", 'span:"' + value[5:].strip('"') + '"'
    if op == "tap" and value.startswith("label:"):
        return "--press-id", "label:" + value[6:].strip('"')
    if op == "log" and value:
        return ("--expect-log-fragment" if step.get("log_match") == "contains" else "--expect-log"), value
    if op == "absent" and value:
        return "--await-gone", "5000 " + value
    if op == "tap" and re.fullmatch(r"id:\S+", value):
        return "--press-id", value[3:]
    if op == "tap" and value.startswith("text:") and value[5:]:
        return "--tap-text", value[5:]
    target = re.fullmatch(r'((?:(?:parent|below|scroll):)*)(id|text|label|span):("[^"]*"|\S+) (.+)', value)
    if target and op in ("animated", "frame", "origin", "prop", "style", "noprop", "nostyle", "drawing", "nodrawing"):
        prefix, kind, key, fields = target.groups()
        if kind == "id":
            selector = key
        else:
            selector = kind + ':"' + key.strip('"') + '"'
        if op == "animated":
            return "--sample-animated", prefix + selector + " " + fields
        option = "no-" + op[2:] if op.startswith("no") else op
        return "--expect-" + option, prefix + selector + " " + fields
    if op == "tap" and value.startswith(("below:", "parent:")):
        selector = re.sub(r'(^|:)id:', r'\1', value)
        return "--press-target", re.sub(r'(^|:)(text|label):([^"\s]+)$', r'\1\2:"\3"', selector)
    if op == "frame" and value:
        return "--expect-frame", value
    if op == "type" and (typed := re.fullmatch(r'((?:below:scroll:)?(?:id:\S+|label:(?:"[^"]+"|\S+))) (.+)', value)):
        return "--type-id", typed[1].removeprefix("id:") + " " + typed[2]
    if op == "pixelratio" and re.fullmatch(r"[0-9]+(?:\.[0-9]+)?", value):
        return "--pixel-ratio", value
    if op == "scroll" and (scroll := re.fullmatch(r'scroll:(text:"[^"]+") 0 (\d+(?:\.\d+)?)', value)):
        return "--scroll-id", f"{scroll[1]} {scroll[2]}"
    if op == "scroll" and (scroll := re.fullmatch(r"id:(\S+) 0 (\d+(?:\.\d+)?)", value)):
        return "--scroll-id", f"{scroll[1]} {scroll[2]}"
    if op == "scroll" and (scroll := re.fullmatch(r"id:(\S+) (\d+(?:\.\d+)?) (\d+(?:\.\d+)?)", value)):
        return "--zoom-id", f"{scroll[1]} offset {scroll[2]} {scroll[3]}"
    if op == "touch" and (value in ("end","cancel") or re.fullmatch(
            r'(?:start (?:parent:)*(?:text|id|label):(?:"[^"]*"|\S+)|move|end|cancel) -?\d+ -?\d+', value)):
        return "--touch", "tick " + value
    if op == "tray" and re.fullmatch(r"click(?: -?\d+ -?\d+ \d+ \d+)?", value):
        event = {"event": "trayClick"}
        if value != "click":
            event["frame"] = list(map(int, value.split()[1:]))
        return "--desktop-event", json.dumps(event)
    if op == "key" and (typed := re.fullmatch(r"id:(\S+) (Backspace|Enter|Escape|ArrowUp|ArrowDown)", value)):
        return "--view-event", "\t".join((typed[1], "onKeyPress", json.dumps({"key": typed[2]})))
    if op == "key" and value:
        return "--key", value
    if op == "wait" and value.isdigit():
        return "--advance-ms", value
    raise Unsupported(step)


def invoke(command, cwd):
    return subprocess.run(command, cwd=cwd, capture_output=True, text=True, errors="replace", timeout=45,
                          env=dict(os.environ, HOME=str(cwd), TZ="UTC"))


def outcome(row, result, limit=None):
    steps = row["steps"][:limit]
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
                                else step.get("macos", step["text"]).partition(" ")[2])


def replay(binary, domain, suite, case, loaders, full=False, shared=False):
    rows = []
    for loader in loaders:
        rows.append(dict(id=case["id"], loader=loader, mode="gallery" if full else "isolated", status="blocked",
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
            probes = [] if full or shared else isolate_imports(binary, source)
            for row in rows:
                row.update(layer="link", viewport=size,
                           first_line=case["tap_line"], reason=check["reason"], diagnostic=check["detail"],
                           missing=check["missing"], import_probes=probes)
            return rows
        options = []
        unsupported = None
        for step in case["steps"]:
            try:
                options.extend(translate(step))
            except Unsupported as error:
                if not shared or not options:
                    raise
                unsupported = error
                break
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
        if full:
            entry = staged / "App.tsx"
            for name, digest in suite["files_sha256"].items():
                if sha256(staged / name) != digest:
                    raise ValueError(f"modified staged input {domain.name}/{name}")
        else:
            entry = staged / "Pilot.tsx"
            if entry.exists():
                raise ValueError(f"reserved pilot entry exists in {domain}")
            # Keep the domain's main window and the original, possibly anonymous,
            # default export. Only the gallery selector is replaced.
            entry.write_text('import { mount } from "nsh";\nimport { Window } from "nsh/desktop";\n'
                             f'import Subject from "./{Path(case["source"]).stem}";\n'
                             'mount(() => <Window id="main"><Subject /></Window>);\n')
        # Native Shell's headless environment advertises a shader backend.
        # Load one through the normal provider ABI for capability reads.
        # Keep the no-provider path and the actual Metal check intact.
        subjects = suite["cases"].values() if full else (case,)
        provider = None
        if shared and any("nsh.shadersAvailable" in c["dependencies"] for c in subjects):
            import shader_probe
            provider = shader_probe.build(work)
        archive = work / "pilot.nshbc"
        for row in rows:
            loader = row["loader"]
            row["viewport"] = size
            directory = work / loader
            directory.mkdir()
            try:
                if loader == "bytecode":
                    flags = ["--release"] if shared else []
                    build = invoke([binary, *flags, "--compile", entry, "-o", archive], work)
                    if build.returncode:
                        row.update(layer="compiler", reason="compile failed", diagnostic=build.stderr[:1200])
                        continue
                    shutil.rmtree(staged)
                    row["detached"] = True
                command = [binary, "--headless", "--" + loader, entry if loader == "tsx" else archive,
                           "--viewport", size, "--data-dir", directory, *options]
                if shared:
                    # The shared scripts use a release build of every domain.
                    if loader == "tsx":
                        command.insert(2, "--release")
                    if provider:
                        command[2:2] = ["--native", provider]
                        row["shader_provider"] = "readback probe"
                    row["development"] = False
                    command[2:2] = ["--test-approx-text","--test-instant-scroll","--test-native-order"]
                    if any({"nsh/base.Editor", "nsh/base.RichEditor"}.intersection(c["dependencies"]) for c in subjects):
                        # TextKit geometry and callbacks need the offscreen backend
                        # even when the only script action is a text query.
                        command.insert(2, "--smoke-test")
                    if full and any("nsh.OffscreenCanvas" in c["dependencies"] for c in subjects):
                        # Keep NSH headless capabilities even when a later
                        # action in the same gallery requires an NSWindow.
                        command.insert(2, "--test-no-canvas-renderer")
                        row["canvas_renderer"] = "unavailable"
                    # A scripted image load supplies its own phases. A gallery
                    # with pointer steps needs an AppKit backend, which would
                    # otherwise emit a second sequence for the same source.
                    if any(re.match(r"event [^ ]+ onLoad (?:width|height)=", s["text"]) for s in case["steps"]):
                        command.insert(2, "--test-scripted-images")
                        row["image_events"] = "scripted"
                    row["scroll_commands"] = "instant"
                    row["text_metrics"] = "ApproxTextEngine"
                result = invoke(command, work)
                outcome(row, result, len(options) // 2)
                if unsupported and row["status"] == "pass":
                    # Only a prefix ran, so even a positive driver result is blocked.
                    row.update(status="blocked", layer="driver",
                               first_line=unsupported.instruction["line"], reason=str(unsupported))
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
    select.add_argument("--gallery", action="store_true", help="replay the original apps including every case switch")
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
    if args.gallery:
        selected = [gallery(domain, suite) for domain, suite in suites.items()]
    else:
        keys = [args.case] if args.case else {"pilot": PILOT, "linked": LINKED, "all": discovered}[args.suite]
        selected = [suites[d]["cases"][n] for d, n in (k.split("/") for k in keys)]
    loaders = [args.loader] if args.loader else LOADERS
    report = dict(version=1, revision=revision(REPO), reference=revision(args.root),
                  platform=platform.platform(), machine=platform.machine(), command=sys.argv,
                  python=platform.python_version(), adapters=[],
                  zig=subprocess.check_output(["mise", "exec", "--", "zig", "version"], cwd=REPO, text=True).strip(),
                  binary_sha256=sha256(binary), evidence="upstream script expectations",
                  mac_suites=suites, results=[])
    for case in selected:
        domain = case["id"].split("/")[0]
        for row in replay(binary, cases / domain, suites[domain], case, loaders, full=args.gallery):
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
    return int(statuses["pass"] != len(selected) * len(loaders))


if __name__ == "__main__":
    raise SystemExit(main())
