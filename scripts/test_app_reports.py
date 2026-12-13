"""A failed first project must not hide its other checks or later apps."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

runner = Path(__file__).with_name("macos_apps.py")
with tempfile.TemporaryDirectory() as tmp:
    apps = Path(tmp)
    valid = 'import { Text, mount } from "nsh"; mount(() => <Text>Ready</Text>);'
    for name in ("sakura", "livliv-nsh", "mymd"):
        (apps / name).mkdir()
        (apps / name / "App.tsx").write_text(valid if name != "sakura" else 'import "./absent";')
    output = apps / "summary.json"
    result = subprocess.run([sys.executable, runner, "--apps", apps, "--entries", "--imports",
                             "--no-workflows", "--json", output], capture_output=True, text=True, timeout=60)
    rows = json.loads(output.read_text())["results"]
    assert result.returncode == 1 and len(rows) == 6, (result, rows)
    assert {(r["project"], r["check"]): r["status"] for r in rows} == {
        (name, check): "fail" if name == "sakura" else "pass"
        for name in ("sakura", "livliv-nsh", "mymd") for check in ("entries", "imports")
    }, rows
    print("application check isolation passed")
