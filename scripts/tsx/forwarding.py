"""Compare retained callback slots and peak RSS for 4096 static prop/text pairs."""
import argparse
from pathlib import Path
import re
import statistics
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser()
parser.add_argument("baseline", type=Path)
args = parser.parse_args()
bins = {"baseline": args.baseline.resolve(), "current": root / "zig-out/bin/mini-nsh-zig"}
with tempfile.TemporaryDirectory(dir=root / ".cache") as tmp:
    source = Path(tmp) / "Forward.tsx"
    source.write_text("""
import {mount, View, Text} from "nsh";
function Row(props) { return <Text disabled={props.disabled}>{props.label}</Text> }
mount(() => <View>{Array.from({length:4096}, (_,i) =>
    <Row disabled={false} label={"Row "+i}/>)}</View>);
""")
    samples = {name: [] for name in bins}
    slots = {}
    for i in range(7):
        for name in (bins if i % 2 else reversed(bins)):
            run = subprocess.run(["/usr/bin/time", "-l", bins[name], "--headless", "--trace",
                                  "--tsx", source, "--expect-text", "Row 4095"],
                                 timeout=30, capture_output=True, text=True)
            if run.returncode:
                raise RuntimeError(run.stderr)
            n = int(re.search(r"reactive effect_slots=(\d+)", run.stderr)[1])
            assert slots.setdefault(name, n) == n
            samples[name].append(int(re.search(r"(\d+)\s+maximum resident set size", run.stderr)[1]))
    for name in bins:
        print(name, f"effect_slots={slots[name]} peak_mib={statistics.median(samples[name])/2**20:.3f}")
    assert slots["current"] < 8
