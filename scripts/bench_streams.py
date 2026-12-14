"""Compare two macOS builds on ordered, headless pipeTo workloads."""
import argparse
from pathlib import Path
import re
from statistics import median
import subprocess
import tempfile
import time


root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--bin", type=Path, default=root / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--baseline", type=Path, required=True)
parser.add_argument("--runs", type=int, default=9, help="alternating pairs after warmup")
args = parser.parse_args()
if args.runs < 1:
    parser.error("--runs must be positive")

# A synchronous producer and sink isolate scheduling from network latency.
fixture = '''import {mount, Text, signal} from "nsh";
const status=signal("waiting");
mount(()=><Text>{status()}</Text>);
let sent=0, received=0;
const src=new ReadableStream({
  pull(c) {
    c.enqueue(sent++);
    if (sent===16384) c.close();
  }
},{highWaterMark:0});
const dst=new WritableStream({
  write(n) {
    if (n!==received++) throw Error("chunk out of order");
  }
},{highWaterMark:CREDIT});
src.pipeTo(dst).then(()=>{
  if (received===16384 && !src.locked && !dst.locked) status.set("complete");
});'''


def measure(binary, entry):
    command = ["/usr/bin/time", "-l", binary, "--headless", "--tsx", entry, "--expect-text", "complete"]
    start = time.monotonic()
    result = subprocess.run(command, capture_output=True, text=True, timeout=30)
    elapsed = (time.monotonic() - start) * 1000
    if result.returncode:
        raise RuntimeError(result.stderr)
    rss = int(re.search(r"(\d+)\s+maximum resident set size", result.stderr)[1])
    return elapsed, rss / 1048576


with tempfile.TemporaryDirectory() as tmp:
    entry = Path(tmp) / "Pipe.tsx"
    binaries = [args.baseline.resolve(strict=True), args.bin.resolve(strict=True)]
    for credit in (1, 16):
        entry.write_text(fixture.replace("CREDIT", str(credit)))
        samples = [[], []]
        for i in range(args.runs + 1):
            for index in (i % 2, 1 - i % 2):
                result = measure(binaries[index], entry)
                if i:
                    samples[index].append(result)
        for binary, rows in zip(binaries, samples):
            wall, peak = zip(*rows)
            print(f"{binary} highWaterMark={credit} elapsed_ms={median(wall):.2f} "
                  f"peak_MiB={median(peak):.2f} runs={len(rows)}")
