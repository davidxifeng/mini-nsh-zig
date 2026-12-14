"""Index and replay the shared Native Shell suites against the macOS port."""
import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from fnmatch import fnmatchcase
import hashlib
import json
from pathlib import Path
import platform
import re
import subprocess
import sys

from app_types import PROJECTS
from macos_replay import ASSERTIONS, LOADERS, REPO, Unsupported, compare, gallery, replay, translate
from upstream_cases import mac_inventory, revision, sha256

DOMAINS = ("base", "core", "events", "layout", "modules", "paint", "props")
# Only contradicting platform requirements, never absent exports or driver features.
EXCLUSIONS = {
    "modules/mod-ios": ("expect iOS: true", "requires iOS input accessory placement"),
    "modules/mod-mobile": ("expect Mobile: true", "requires native mobile tab bar availability"),
    "modules/mod-desktop": ("expect Desktop: false", "requires a non-desktop host without windows"),
    "modules/mod-device": ("expect Platform: ios", "requires iOS phone identity and platform selection"),
}
# Keep both expectations in every result. Only the desktop branch of the
# upstream implementation can justify a macOS-specific assertion.
DROPDOWN = "nsh-base/src/popup.rs::dropdown presents an anchored desktop list and handles an outside press"
ACCESSORY = ("nsh-js/src/platform_modules.rs::nothing mounts no accessory on macOS, "
             "dom.rs::platform_props ignores ios. Check both ordinary input frames and native element kinds.")
MENU_POPOVER = ("nsh-base/src/menu.rs::as_sheet uses cascading popovers on macOS. "
                "The popup fits its longest item, with no sheet backdrop or back row.")
COMPACT_SPLIT = ("nsh-base/src/split_view.rs::dock_columns uses compact_column below 600 points on macOS. "
                 "At 390 points all shows just the sidebar and detailOnly shows just the detail.")
HOVER_CARD = ("nsh-base/src/hover_card.rs::HoverCard on desktop tracks the trigger and card, "
              "with 600 ms open and 300 ms close delays. Pressing the trigger belongs to the app.")
PLATFORM_ASSERTIONS = {
    "base/base-hover-card": {
        "expect Log: card true triggerPress": ("expect Log: card true hover", HOVER_CARD),
        "expect Log: card false triggerPress": ("expect Log: card false hover", HOVER_CARD),
    },
    "base/base-split-view": {
        "expect Detail column": ("absent Detail column", COMPACT_SPLIT),
    },
    "base/base-menu-button": {
        "absent DrawnPin": ("expect DrawnPin",
            "nsh-base/src/menu.rs::ContextMenu routes items to a system menu only on iOS and Android. "
            "A finger hold on desktop opens the drawn children."),
    },
    "base/base-popups": {
        # ApproxTextEngine at 14 points, ceil(0.55 * 14 * length):
        # LockedItem is longest in the first menu and CopyItem in the second.
        "frame parent:text:NewItem 0 0 382 17": ("frame parent:text:NewItem 0 0 77 17", MENU_POPOVER),
        "frame id:separator 0 51 382 1": ("frame id:separator 0 50.5~0.5 77 1", MENU_POPOVER +
            " Three 16.8-point lines snap to 50 together or 51 separately."),
        "style below:parent:parent:parent:text:NewItem backgroundColor #000000ff": (
            "prop parent:parent:parent:text:NewItem placement bottom", MENU_POPOVER),
        "style below:parent:parent:parent:text:NewItem opacity 0.5": (
            "prop parent:parent:parent:text:NewItem align start", MENU_POPOVER),
        "expect BackRow": ("absent BackRow", MENU_POPOVER),
        "frame parent:text:CopyItem 0 0 386 17": ("frame parent:text:CopyItem 0 0 62 17", MENU_POPOVER),
        "style below:parent:parent:parent:text:CopyItem backgroundColor #0000ffff": (
            "prop parent:parent:parent:text:CopyItem placement bottom", MENU_POPOVER),
        "style below:parent:parent:parent:text:CopyItem opacity 0.25": (
            "prop parent:parent:parent:text:CopyItem align start", MENU_POPOVER),
    },
    "paint/paint-effects": {
        f"prop id:{node} ios.backdropMaterial {material}": (
            f"noprop id:{node} macos.backdrop",
            "nsh-js/src/dom.rs::platform_props ignores iOS materials on macOS. "
            "Backdrop blur does not set an explicit macos.backdrop role.")
        for node, material in (
            ("material", "regular"), ("material-chrome", "chrome"), ("no-material", "ultraThin"),
            ("material-thin", "thin"), ("material-thick", "thick"), ("material-change", "regular"),
            ("material-change", "chrome"), ("material-change", "ultraThin"))
    },
    "core/steps": {
        "prop id:field ios.keyboardAppearance dark": (
            "prop id:field keyboardType default",
            "nsh-js/src/dom.rs::platform_props skips iOS software-keyboard overrides on macOS"),
    },
    "props/props-input-config": {
        "prop id:content-type ios.textContentType email": (
            "prop id:content-type autoComplete default", "iOS-only autofill overrides do not apply to AppKit"),
    },
    "base/base-rich-editor-accessory": {
        "expect Format bar": ("absent Format bar", ACCESSORY),
        "prop label:AccessoryNotes inputAccessoryView true": (
            "noprop label:AccessoryNotes inputAccessoryView",
            "nsh-base rich_editor/view/render.rs forwards the ID. "
            "nsh-platform-macos text_input.rs::accessory never presents the software keyboard bar."),
    },
    "props/props-view-styling": {
        "expect Accessory bar": ("absent Accessory bar", ACCESSORY),
        "prop id:field ios.inputAccessoryViewID bar": ("frame id:field 0 213 390 40", ACCESSORY),
        "prop id:field inputAccessoryView true": ("prop id:field tag input", ACCESSORY),
        "prop id:other inputAccessoryViewID missing": ("frame id:other 0 253 390 40", ACCESSORY),
        "noprop id:other inputAccessoryView": ("prop id:other tag input", ACCESSORY),
    },
    "base/base-combobox-parts": {
        "style below:parent:scroll:label:Apple backgroundColor #000000ff": (
            "prop parent:scroll:label:Apple placement bottom", DROPDOWN),
        "style below:parent:scroll:label:Apple opacity 0.5": (
            "prop parent:scroll:label:Apple align start", DROPDOWN),
        "expect Open: false backdropPress": ("expect Open: false pressOutside", DROPDOWN),
    },
    "base/base-select": {
        "style below:parent:scroll:label:Apple backgroundColor #000000ff": (
            "prop parent:scroll:label:Apple placement bottom", DROPDOWN),
        "style below:parent:scroll:label:Apple opacity 0.5": (
            "prop parent:scroll:label:Apple align start", DROPDOWN),
        "expect Open: false backdropPress": ("expect Open: false pressOutside", DROPDOWN),
        "expect Find: false backdropPress": ("expect Find: false pressOutside", DROPDOWN),
        "prop below:scroll:label:Apple autoFocus false": (
            "prop below:scroll:label:Apple autoFocus true",
            "nsh-base/src/listbox.rs sets auto_focus(!sheet) on a search field"),
    },
    "base/base-date-picker-parts": {
        "style below:parent:parent:parent:label:Launch backgroundColor #050505ff": (
            "prop parent:parent:parent:label:Launch placement bottom",
            "nsh-base/src/popup.rs::dropdown uses an anchored desktop popup without a sheet backdrop",
        ),
        "style below:parent:parent:parent:label:Launch opacity 0.4": (
            "prop parent:parent:parent:label:Launch align start",
            "nsh-base/src/date_picker.rs::DatePicker aligns this popup to the trigger start on desktop",
        ),
    },
    "base/base-scrollbar": {
        f"style label:{label} pointerEvents box-none": (
            f"style label:{label} pointerEvents auto",
            "nsh-base/src/scrollbar.rs::Scrollbar uses PointerEvents::Auto on desktop so the track accepts clicks",
        ) for label in ("Pages", "Feed")
    },
}
# Static dependency hints complement the original covers. They never mark a script as tested.
RELATED = {
    "focus": ("key", "type", "onFocus", "onBlur", "onKeyDown", "onKeyUp"),
    "scroll": ("scroll", "onScroll", "onRefresh", "onEndReached"),
    "animation": ("animated", "wait"),
    "input": ("event", "type", "touch", "key", "tap"),
    "layout": ("frame", "origin"),
}
IMPORT = re.compile(r"""^\s*import\s+([^;'"]+?)\s+from\s+["']([^"']+)["']""", re.M)


def imports(source):
    for bindings, module in IMPORT.findall(source):
        if module.startswith("."):
            continue
        yield module
        if "{" in bindings:
            for part in bindings.split("{", 1)[1].split("}", 1)[0].split(","):
                part = part.strip().removeprefix("type ").strip()
                if part:
                    yield module + "." + part.split()[0]
        if not bindings.startswith(("{", "type {", "*")):
            yield module + ".default"


def inventory(root):
    suites = mac_inventory(root, DOMAINS)
    index = defaultdict(set)
    for domain, suite in suites.items():
        for case in suite["cases"].values():
            name = case["id"]
            deps = set(imports((root / domain / case["source"]).read_text()))
            for claim in case["covers"]:
                module, _, binding = claim["text"][7:].partition(" ")
                deps.add(module.strip("[]") + "." + binding)
            for original, (expected, reason) in PLATFORM_ASSERTIONS.get(name, {}).items():
                matched = [s for s in case["steps"] if s["text"] == original]
                if len(matched) != 1 or original.split()[0] not in ASSERTIONS:
                    raise ValueError(f"review platform expectation in {name}: {original}")
                matched[0].update(macos=expected, platform_reason=reason)
            instructions = set()
            unsupported = []
            for step in case["steps"]:
                if step["text"].startswith("log "):
                    step["log_match"] = "contains"
                instructions.update(step["text"].split())
                try:
                    translate(step)
                except Unsupported:
                    unsupported.append(step["line"])
            case.update(unsupported=unsupported, dependencies=sorted(deps), target="shared")
            if name in EXCLUSIONS:
                requirement, reason = EXCLUSIONS[name]
                if requirement not in (s["text"] for s in case["steps"]):
                    raise ValueError(f"{name} platform requirement changed")
                case.update(target="excluded", reason=reason)
            for subsystem, tokens in RELATED.items():
                if instructions.intersection(tokens):
                    index["@" + subsystem].add(name)
            index["@reload"].add(name)
            for dep in deps:
                index[dep].add(name)
    return suites, {k: sorted(v) for k, v in sorted(index.items())}


def consumers(root, index):
    apps = {}
    for name in PROJECTS:
        app = root / name
        if not (app / "App.tsx").is_file():
            continue
        deps = set()
        for path in [app / "App.tsx", *(app / "src").rglob("*.ts*")]:
            if path.suffix in (".ts", ".tsx") and not path.name.endswith((".d.ts", ".test.tsx", ".test.ts")):
                deps.update(imports(path.read_text()))
        apps[name] = dict(revision=revision(app), imports=sorted(deps),
                          cases=sorted({c for d in deps if "." in d for c in index.get(d, [])}))
    return apps


def desktop_actions(case):
    """Keep the source inventory and counts independent of extra macOS interactions."""
    if case["id"] == "base/base-hover-card":
        steps = []
        changes = 0
        for s in case["steps"]:
            if s["text"] != "tap id:mention":
                steps.append(s)
                continue
            opening = changes != 1
            action = "Enter" if opening else "Leave"
            steps.append(dict(s, macos="event parent:id:mention onMouse" + action, platform_reason=HOVER_CARD))
            steps.append(dict(line=s["line"], text="wait 600" if opening else "wait 300",
                              desktop_only=True, platform_reason=HOVER_CARD))
            changes += 1
        if changes != 4:
            raise ValueError("review desktop hover navigation")
        return dict(case, steps=steps)
    if case["id"] == "base/base-split-view":
        steps = case["steps"].copy()
        if steps[-2]["text"] != "tap id:detail-only" or steps[-1]["text"] != "expect Visibility detailOnly reported none":
            raise ValueError("review compact split navigation")
        anchor = steps[-2]["line"]
        steps.extend(dict(line=anchor, text=text, desktop_only=True, platform_reason=COMPACT_SPLIT)
                     for text in ("expect Detail column", "absent Sidebar column"))
        return dict(case, steps=steps)
    if case["id"] == "base/base-popups":
        steps = [dict(s) for s in case["steps"]]
        changes = 0
        for i, step in enumerate(steps):
            if step["text"] == "absent NewItem" and steps[i-1]["text"] in ("expect BackRow", "expect RulerItem"):
                step.update(macos="expect NewItem", platform_reason=MENU_POPOVER)
                changes += 1
            if step["text"] in ("tap text:BackRow", "tap text:ToolsBack"):
                step.update(macos="key escape", platform_reason=MENU_POPOVER)
                changes += 1
        if changes != 4:
            raise ValueError("review platform menu navigation")
        return dict(case, steps=steps)
    if case["id"] in ("base/base-select", "base/base-combobox-parts"):
        steps = [dict(s) for s in case["steps"]]
        outside = [s for s in steps if s["text"].startswith("tap below:parent:scroll:label:")]
        expected = ["Cherry", "Apple", "Apple"] if case["id"] == "base/base-select" else ["Apple"]
        if [s["text"].split(":")[-1] for s in outside] != expected:
            raise ValueError("review dropdown outside presses")
        for s in outside:
            s.update(macos="event " + s["text"].removeprefix("tap below:") + " onPressOutside", platform_reason=DROPDOWN)
        return dict(case, steps=steps)
    if case["id"] != "base/base-date-picker":
        return case
    steps = case["steps"].copy()
    anchor = next(i for i, s in enumerate(steps) if s["text"] == "expect Meet: 2026-10-12T09:30")
    if steps[anchor+1]["text"] != "absent TimeLabel" or steps[anchor-1]["text"] != "tap label:2026-10-12":
        raise ValueError("review desktop date picker confirmation")
    reason = "nsh-base/src/date_picker.rs::DatePicker keeps a timed pick open on desktop until a second press"
    steps[anchor+1:anchor+1] = [
        dict(line=steps[anchor]["line"], text=text, desktop_only=True, platform_reason=reason)
        for text in ("expect TimeLabel", steps[anchor-1]["text"])
    ]
    return dict(case, steps=steps)


def run(binary, root, suite, case, loaders, full):
    if case.get("target") == "excluded":
        return [dict(id=case["id"], loader=loader, mode="isolated", status="excluded",
                     reason=case["reason"], layer="platform", source_sha256=suite["files_sha256"][case["source"]],
                     manifest_sha256=suite["files_sha256"]["nsh.json"],
                     steps=[dict(s, assertion=s["text"].split()[0] in ASSERTIONS, status="unreached")
                            for s in case["steps"]]) for loader in loaders]
    rows = replay(binary, root, suite, case, loaders, full=full, shared=True)
    for row in rows:
        if row["status"] == "fail" and row["reason"] in ("InvalidStyleCheck", "InvalidPropCheck"):
            row.update(status="blocked", layer="driver")
        if row.get("layer") == "driver" and "first_line" not in row:
            row["first_line"] = case["tap_line"]
            if "[QuickJS " in row.get("diagnostic", ""):
                row.update(layer="runtime", reason="runtime failed before the first check")
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=REPO.parent / "native-shell")
    parser.add_argument("--bin", type=Path, default=REPO / "zig-out/bin/mini-nsh-zig")
    parser.add_argument("--case", action="append", help="domain/case, shell wildcards accepted")
    parser.add_argument("--dependency", action="append", help="e.g. nsh.View or @focus")
    parser.add_argument("--gallery", action="store_true")
    parser.add_argument("--original", action="store_true", help="run the unadapted phone assertions for comparison")
    parser.add_argument("--gate", action="store_true", help="require the committed regression set")
    parser.add_argument("--loader", choices=LOADERS)
    parser.add_argument("--jobs", type=int, default=3)
    parser.add_argument("--json", type=Path, required=True)
    parser.add_argument("--compare", type=Path)
    args = parser.parse_args()
    root = args.root.resolve() / "tests/compat/cases"
    binary = args.bin.resolve(strict=True)
    suites, index = inventory(root)
    if args.original:
        for suite in suites.values():
            for case in suite["cases"].values():
                for step in case["steps"]:
                    step.pop("macos", None)
    names = [c["id"] for s in suites.values() for c in s["cases"].values()]
    selected = set()
    if args.gate:
        if args.gallery or args.loader or args.case or args.dependency or args.original:
            parser.error("the gate always runs every recorded case through both loaders")
        selected = set(Path(__file__).with_name("shared_gate.txt").read_text().split())
        # Earlier reviewed corpora predate these two additions.
        for addition in ("base/base-token-steps", "base/base-token-line-heights"):
            if addition not in names:
                selected.discard(addition)
        applicable = set(names) - EXCLUSIONS.keys()
        if selected != applicable:
            raise ValueError(f"review shared gate membership: {sorted(selected ^ applicable)}")
        all_cases = [c for s in suites.values() for c in s["cases"].values()]
        totals = (len(names), sum(len(c["covers"]) for c in all_cases),
                  sum(step["text"].split()[0] in ASSERTIONS for c in all_cases for step in c["steps"]))
        # 0ebec9123 adds base-token-steps and the lineInfo check in base-diff.
        # d9266d3fc adds the line-height case and List content size in props.
        # Pin all seven domains together, including scripts, sources and assets.
        reviewed = {
            "24011739d55d1fd10357ff166e43dc48e2f97639e1e6efe5da7fef49a76e0783": (227, 1773, 4466),
            "c360427ae99d32b5f1fd3a3bf7072cc1f696efbda739e70b2e0e0e22431764d5": (228, 1773, 4482),
            "526a37cb4e0a3cd17d3544e5c043487ae97e59f6c3a76f79265aedfff3240fd0": (229, 1774, 4501),
        }
        payload = json.dumps({k: v["files_sha256"] for k, v in suites.items()}, sort_keys=True).encode()
        if totals != reviewed.get(hashlib.sha256(payload).hexdigest()):
            raise ValueError(f"review changes in shared coverage: {totals}")
    for pat in args.case or ():
        matches = {n for n in names if fnmatchcase(n, pat)}
        if not matches:
            parser.error(f"no cases matching {pat}")
        selected.update(matches)
    for dep in args.dependency or ():
        if dep not in index:
            parser.error(f"unknown dependency: {dep}")
        selected.update(index[dep])
    cases = []
    for domain, suite in suites.items():
        group = [c for c in suite["cases"].values() if not selected or c["id"] in selected]
        if not group:
            continue
        adapt = (lambda c: c) if args.original else desktop_actions
        if args.gallery:
            applicable = {k: adapt(c) for k, c in suite["cases"].items() if c["target"] == "shared"}
            cases.append(gallery(domain, dict(cases=applicable)))
        else:
            cases.extend(map(adapt, group))
    loaders = [args.loader] if args.loader else LOADERS
    report = dict(version=1, revision=revision(REPO), reference=revision(args.root),
                  platform=platform.platform(), machine=platform.machine(), command=sys.argv,
                  python=platform.python_version(), adapters=[], timezone="UTC",
                  zig=subprocess.check_output(["mise", "exec", "--", "zig", "version"], cwd=REPO, text=True).strip(),
                  binary_sha256=sha256(binary), evidence="upstream script expectations",
                  mac_suites=suites, index=index, apps=consumers(REPO.parent, index), results=[])

    def execute(case):
        domain = case["id"].split("/")[0]
        return run(binary, root / domain, suites[domain], case, loaders, args.gallery)

    with ThreadPoolExecutor(args.jobs) as pool:
        for rows in pool.map(execute, cases):
            for row in rows:
                row["desktop_steps"] = [s["text"] for s in row["steps"] if s.get("desktop_only")]
                row["platform_assertions"] = [s["line"] for s in row["steps"] if "macos" in s and s["assertion"]]
                row["platform_actions"] = [s["line"] for s in row["steps"] if "macos" in s and not s["assertion"]]
                row["step_counts"] = dict(Counter(s["status"] for s in row["steps"]))
                row["assertion_counts"] = dict(Counter(s["status"] for s in row["steps"] if s["assertion"]))
                report["results"].append(row)
                print(row["id"], row["loader"], row["status"], row.get("first_line", ""), row.get("reason", ""), flush=True)
    report["adapters"] = sorted({r["shader_provider"] for r in report["results"] if "shader_provider" in r})
    for key, counts in (
        ("outcomes", Counter(r["status"] for r in report["results"])),
        ("steps", Counter(s["status"] for r in report["results"] for s in r["steps"])),
        ("assertions", Counter(s["status"] for r in report["results"] for s in r["steps"] if s["assertion"])),
    ):
        report[key] = dict(counts)
        print(key, dict(counts))
    if args.compare:
        report["diff"] = compare(json.loads(args.compare.read_text()), report)
        print("Transitions", dict(Counter(r["transition"] for r in report["diff"]["rows"])))
    args.json.parent.mkdir(parents=True, exist_ok=True)
    args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    return int(any(r["status"] not in ("pass", "excluded") for r in report["results"]))


if __name__ == "__main__":
    raise SystemExit(main())
