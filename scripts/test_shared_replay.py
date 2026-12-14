"""Check that the shared driver detects wrong values and never accepts a prefix."""
import argparse
from copy import deepcopy
from pathlib import Path

from macos_replay import LOADERS, REPO, translate
from shared_replay import desktop_actions, inventory, run

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--root", type=Path, default=REPO.parent / "native-shell")
parser.add_argument("--bin", type=Path, default=REPO / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
root = args.root.resolve() / "tests/compat/cases"
suites, index = inventory(root)
assert "base/base-nav-page" in index["nsh/base.NavPage"]
assert "base/base-nav-transition" in index["events.onGestureCancel"]
assert len(index["@reload"]) == 227 + int("base-token-steps" in suites["base"]["cases"])


def negative(name, before, after, expected, desktop=False):
    domain, key = name.split("/")
    suite = suites[domain]
    case = deepcopy(suite["cases"][key])
    if desktop:
        case = desktop_actions(case)
    changed = next(s for s in case["steps"] if s["text"] == before)
    changed["macos" if "macos" in changed else "text"] = after
    results = run(args.bin.resolve(), root / domain, suite, case, LOADERS, False)
    assert [r["loader"] for r in results] == list(LOADERS)
    for row in results:
        assert row["status"] == expected, row
        assert row["first_line"] == changed["line"], row
        assert row["steps"][-1]["status"] == "unreached"
        assert any(s["status"] == "pass" for s in row["steps"])
    print(name, changed["line"], expected, "on both loaders")


negative("paint/paint-text", 'style span:"spaced leading" letterSpacing 2',
         'style span:"spaced leading" letterSpacing 0', "fail")
negative("paint/paint-inline-align", "frame id:icon-in-shifted-span 7.7 8.8 4 12", "frame id:icon-in-shifted-span 7.7 7.8 4 12", "fail")
negative("paint/paint-text-indent", "frame id:indent 0 64 73.6 16.8", "frame id:indent 0 64 72.6 16.8", "fail")
negative("paint/paint-effects", "prop id:material-change ios.backdropMaterial chrome",
         "prop id:material-change macos.backdrop material=popover", "fail")
negative("core/core-motion", "animated id:sprung opacity 0", "animated id:sprung opacity 0.5", "fail")
negative("core/core-list", "drawing id:sep-0 fillStyle #0000ffff", "drawing id:sep-0 fillStyle #ff0000ff", "fail")
negative("core/core-list", "drawing id:sep-1 fillStyle #ff0000ff", "nodrawing id:sep-1 fillStyle #ff...", "fail")
negative("base/base-transition-shader", "log uniform `pageTint`", "log uniform `missingTint`", "fail")
negative("base/base-nav-page", "prop id:first headerVisible true", "prop id:first headerVisible false", "fail")
negative("base/base-nav-transition", "listens id:detail onTransitionStart", "listens id:detail onDismissed", "fail")
negative("base/base-nav-transition", "expect Heard: start false", "expect Heard: start true", "fail")
negative("base/base-nav-stack", "expect Depth: 1", "unknown action", "blocked")
negative("events/events-media", "event id:video onEnd", "event id:video onLoadEnd", "fail")
negative("events/events-media", "event id:image onLoad width=640 height=480",
         "event id:image onLoad width=640", "blocked")
negative("events/events-pointer", "event id:action onAccessibilityAction actionName=activate",
         "event id:action onAccessibilityAction actionName=undeclared", "fail")
negative("base/base-command", "absent NoCommands", "absent text:FindCommand", "fail")
negative("base/base-select", "expect Open: false backdropPress", "expect Open: false backdropPress", "fail", desktop=True)
negative("base/base-select", "prop below:scroll:label:Apple autoFocus false",
         "prop below:scroll:label:Apple autoFocus false", "fail", desktop=True)
negative("base/base-scrollbar", "style label:Feed pointerEvents box-none",
         "style label:Feed pointerEvents box-none", "fail")

# The original phone script closes after one press. Its unmodified
# expectation must fail on the desktop through both loaders.
picker = suites["base"]["cases"]["base-date-picker"]
assert sum(bool(s.get("desktop_only")) for s in desktop_actions(picker)["steps"]) == 2
negative("base/base-date-picker", "absent TimeLabel", "absent TimeLabel", "fail")
negative("base/base-date-picker-parts", "style below:parent:parent:parent:label:Launch opacity 0.4",
         "prop parent:parent:parent:label:Launch align end", "fail")

# Timing, cell layout and desktop presentation must all be observable.
negative("base/base-rich-editor-composition", "expect Transitions: true,false,true",
         "expect Transitions: true,false,false", "fail")
negative("base/base-rich-editor-table-full-width", "frame parent:parent:parent:text:SharedA 1 1 150 26",
         "frame parent:parent:parent:text:SharedA 1 1 149 26", "fail")
negative("base/base-rich-editor-accessory", "prop label:AccessoryNotes inputAccessoryViewID format",
         "prop label:AccessoryNotes inputAccessoryViewID missing", "fail")
