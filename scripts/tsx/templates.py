"""Compare release binaries on the same mounted tree, without a window."""
import json
from pathlib import Path
import re
import statistics
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
cache = root / ".cache"
cache.mkdir(exist_ok=True)
current = root / "zig-out/bin/mini-nsh-zig"
bins = {"current": current}
if len(sys.argv) > 1:
    bins["baseline"] = Path(sys.argv[1]).resolve()


def run(binary, *args):
    return subprocess.run([binary, *args], capture_output=True, text=True,
                          timeout=30, check=True).stderr


def measure(path):
    results = {}
    sizes = {}
    ops = {}
    shape = None
    for name, binary in bins.items():
        archive = path.with_suffix(".nshbc")
        run(binary, "--compile", path, "-o", archive)
        sizes[name] = archive.stat().st_size
        run(binary, "--headless", "--bytecode", archive, "--expect-text", "Row 999")
        results[name] = {"project_compile_us": [], "initial_mount_us": []}
    for i in range(22):
        for name in (bins if i % 2 else reversed(bins)):
            log = run(bins[name], "--bench", path)
            fields = dict(re.findall(r"(\w+)=(\d+)", log))
            count = int(fields["ops"])
            assert ops.setdefault(name, count) == count
            actual = {key: int(fields[key]) for key in ("items", "nodes", "text_measures")}
            if shape is None:
                shape = actual
            assert shape == actual, (shape, actual)
            if i >= 2:
                for key, samples in results[name].items():
                    samples.append(int(fields[key]))
    assert ops["current"] == 2, ops  # one CreateTemplate plus root insertion
    report = {"shape": shape}
    for name, metrics in results.items():
        report[name] = {k: statistics.median(v) for k, v in metrics.items()}
        report[name]["ops"] = ops[name]
        report[name]["archive_bytes"] = sizes[name]
    return report


with tempfile.TemporaryDirectory(dir=cache) as tmp:
    path = Path(tmp) / "Mounted.tsx"
    path.write_text('import { mount, View, Text } from "nsh";\nmount(() => <View>\n' +
                    "".join(f'<Text style={{{{fontSize: 14}}}}>Row {i}</Text>\n'
                            for i in range(1000)) + '</View>);\n')
    report = measure(path)
    print(json.dumps(report, indent=2))
    (cache / "template-mount.json").write_text(json.dumps(report, indent=2) + "\n")
