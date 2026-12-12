"""Compare peak RSS for loading the same trusted NSHB on macOS."""
import argparse
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path, help="trusted mymd extension or LivLiv renderer for --studio")
parser.add_argument("--studio", type=Path, help="use the real LivLiv Studio entry and a hidden Metal surface")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--baseline", type=Path, help="a build with the same archive ABI and --host-window")
parser.add_argument("--runs", type=int, default=7)
args = parser.parse_args()
if args.runs < 1:
    parser.error("--runs must be positive")


def measure(binary, directory, archive):
    command = ["/usr/bin/time", "-l", binary.resolve(), "--headless", "--native", args.plugin.resolve(),
               "--bytecode", archive, "--home-dir", directory, "--data-dir", directory]
    if args.studio:
        command.extend(["--smoke-test", "--viewport", "1180x760", "--await-native", "20000",
                        "--expect-text", "Kujira · 1024×1536 · 42 layers · 2 soft parts", "--next-frame"])
    else:
        command.extend(["--host-window", '{"module":"stoatmd/native","name":"SettingsWindow","channel":"settings","flag":"settingsWindow"}',
                        "--host-params", '{"pairedSmoke":true}', "--expect-text", "Parent",
                        "--switch-engine", "child", "--expect-text", "Child"])
    result = subprocess.run(command, capture_output=True, text=True, timeout=45)
    match = re.search(r"(\d+)\s+maximum resident set size", result.stderr)
    expected = "steps=3 passed" if args.studio else "engines=2 steps=3 passed"
    if result.returncode or not match or expected not in result.stderr:
        raise RuntimeError(result.stderr)
    return int(match[1]) / 1024**2


with tempfile.TemporaryDirectory() as tmp:
    directory = Path(tmp).resolve()
    if args.studio:
        entry = args.studio.resolve() / "App.tsx"
    else:
        source = repo / "tests/native/window"
        shutil.copyfile(source / "nsh.json", directory / "nsh.json")
        entry = directory / "App.tsx"
        entry.write_text('import payload from "./payload.bin?url";\n'
                         'if (payload !== "asset:/payload.bin") throw Error("payload");\n'
                         + (source / "App.tsx").read_text())
        # Similar in size to LivLiv Studio's assets. No decoding or GPU upload.
        with (directory / "payload.bin").open("wb") as payload:
            for _ in range(28):
                payload.write(bytes(range(256)) * 4096)
    archive = directory / "app.nshbc"
    subprocess.run([args.bin.resolve(), "--native", args.plugin.resolve(), "--compile", entry, "-o", archive], check=True)
    binaries = {"current": args.bin}
    if args.baseline:
        binaries["baseline"] = args.baseline
    samples = {key: [] for key in binaries}
    for i in range(args.runs + 1):
        for key in (binaries if i % 2 == 0 else reversed(binaries)):
            data = directory / f"{key}-{i}"
            data.mkdir()
            rss = measure(binaries[key], data, archive)
            if i:
                samples[key].append(rss)
    for key, values in samples.items():
        print(f"{key} median peak RSS {statistics.median(values):.1f} MiB over {len(values)} runs")
    if args.baseline:
        saved = statistics.median(samples["baseline"]) - statistics.median(samples["current"])
        print(f"median reduction {saved:.1f} MiB")
