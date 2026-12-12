"""Exercise window reuse and reactive scroll work in headless ReleaseFast apps."""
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
bins = {"current": root / "zig-out/bin/mini-nsh-zig"}
if len(sys.argv) > 1:
    bins["baseline"] = Path(sys.argv[1]).resolve()


def measure(path, workload):
    results = {}
    for i in range(12):
        for name in (bins if i % 2 else reversed(bins)):
            log = subprocess.run([bins[name], "--bench", path], text=True, capture_output=True,
                                 timeout=30, check=True).stderr
            line = next(line for line in log.splitlines() if "scroll_100_frames" in line)
            stats = {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", line)}
            assert stats["outer_layouts"] == 0, line
            if workload == "pool":
                assert stats["new_nodes"] == 4, line
                if name == "current":
                    assert stats["cell_layouts"] == 2, line
            if workload == "steady":
                assert stats["cell_layouts"] == stats["new_nodes"] == stats["items"] == 0, line
            if i >= 2:
                for key in ("median", "p95", "new_nodes", "cell_layouts", "items"):
                    results.setdefault(name, {}).setdefault(key, []).append(stats[key])
    return {k: {key: statistics.median(v) for key, v in data.items()} for k, data in results.items()}



def fanout(path):
    path.write_text("""import { mount, signal, effect, View, Text } from "nsh";
const tick = signal(0), total = signal(0);
let visits = 0;
for (let i = 0; i < 1024; i++) effect(() => { tick(); visits++; });
mount(() => <View>
  <View testID="tick" onPress={() => tick.set(tick() + 1)} />
  <View testID="count" onPress={() => total.set(visits)}><Text>{total()}</Text></View>
</View>);
""")
    samples = {name: [] for name in bins}
    for i in range(12):
        for name in (bins if i % 2 else reversed(bins)):
            log = subprocess.run([bins[name], "--headless", "--trace", "--tsx", path,
                                  *(["--press-id", "tick"] * 20), "--press-id", "count",
                                  "--expect-text", str(21 * 1024)], text=True,
                                 capture_output=True, timeout=30, check=True).stderr
            events = re.findall(r"trigger=press .*?dispatch_us=(\d+)", log)
            assert len(events) == 21, log
            if i >= 2:
                samples[name].append(statistics.median(map(int, events[:-1])))
    return {name: statistics.median(values) for name, values in samples.items()}


with tempfile.TemporaryDirectory(dir=cache) as directory:
    result = {}
    for name, height in (("pool", 1), ("steady", 6000)):
        path = Path(directory) / "Pool.tsx"
        path.write_text('import {List, View, mount} from "nsh";\n'
                        'const rows = Array.from({length:100000}, (_,i)=>i);\n'
                        'mount(() => <List of={rows} itemHeight={' + str(height) +
                        '} overscan={2} style={{height:400}}>'
                        '{row => <View style={{height:1}}/>}</List>);\n')
        result[name] = measure(path, name)
    result["showcase"] = measure(root / "examples/Showcase.tsx", "showcase")
    result["dispatch_us_1024_readers"] = fanout(Path(directory) / "Readers.tsx")
    print(json.dumps(result, indent=2))
    (cache / "list-scroll.json").write_text(json.dumps(result, indent=2) + "\n")
