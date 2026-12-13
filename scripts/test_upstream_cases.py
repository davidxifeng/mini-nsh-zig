"""Inventory regressions that also run without a Native Shell checkout."""
from pathlib import Path
import tempfile

from upstream_cases import mac_inventory, read_script, sha256

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    for domain in ("desktop", "macos"):
        folder = root / domain
        (folder / "assets").mkdir(parents=True)
        (folder / "assets/logo.svg").write_text("<svg/>")
        (folder / "theme.json").write_text("{}")
        (folder / "nsh.json").write_text('{"theme":"theme.json"}')
        for name in ("one", "two"):
            (folder / f"{name}.tsx").write_text("export default function App() {}")
        script = folder / "script.txt"
        script.write_text("""# comment
platform macos
viewport 1200 800
tap id:case-one
expect value 1
# a comment between actions
tap id:next
covers [nsh] View

tap id:case-two
unrecognized action
covers [nsh] View
""")
    suite = mac_inventory(root)["macos"]
    assert [s["line"] for s in suite["preamble"]] == [2, 3]
    assert suite["files_sha256"]["assets/logo.svg"] == sha256(folder / "assets/logo.svg")
    assert suite["manifest"]["theme"] in suite["files_sha256"]
    first, second = suite["cases"].values()
    assert first["tap_line"] == 4 and [s["line"] for s in first["steps"]] == [5, 7]
    assert second["steps"] == [{"line": 11, "text": "unrecognized action"}]
    assert [c["covers"][0]["line"] for c in (first, second)] == [8, 12]
    script.write_text(script.read_text() + "tap id:case-one\n")
    try:
        read_script(folder)
    except ValueError as error:
        assert ":13:" in str(error)
    else:
        raise AssertionError("duplicate selector silently replaced an existing case")
    print("upstream case boundaries and resource inventory passed")
