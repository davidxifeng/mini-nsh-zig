
"""Replay NSH's unmodified JS stream bodies and expected logs without a visible window."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile

CASES = (
    "readable_streams_pull_by_their_high_water_mark",
    "readable_streams_iterate_tee_and_come_from_iterables",
    "byte_streams_fill_byob_reads",
    "writable_streams_queue_writes_with_backpressure",
    "pipes_and_transforms_carry_chunks_and_errors",
    "text_encoder_stream_preserves_surrogate_across_empty_chunks",
)


def fixture(rust, name):
    section = rust.split("fn " + name + "() {", 1)[1].split("#[test]", 1)[0]
    body = re.search(r'run_async\(\s*&host,\s*r#"(.*?)"#,', section, re.S)[1]
    match = re.search(r'assert_eq!\(\s*out,\s*(?:r#"(.*?)"#|"(.*?)")\s*\);', section, re.S)
    expected = match[1] or match[2]
    json.loads(expected)
    return '''import { mount, signal, Text } from "nsh";
const status = signal("pending");
mount(() => <Text>{status()}</Text>);
(async () => {
''' + body + '''
})().then(result => {
  const log = JSON.stringify(result);
  if (log !== ''' + json.dumps(expected) + ''') throw Error("actual " + log);
  status.set("streams passed");
}).catch(error => { console.log(error.message, error.stack); status.set(String(error)); });
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path("../native-shell"))
    parser.add_argument("--bin", type=Path, default=Path("zig-out/bin/mini-nsh-zig"))
    parser.add_argument("--reference", action="store_true")
    parser.add_argument("cases", nargs="*", type=int, help="one-based case numbers")
    args = parser.parse_args()
    rust = (args.root / "crates/nsh-js/tests/web.rs").read_text()
    app = args.bin.resolve()
    failed = []
    for i in args.cases or range(1, len(CASES) + 1):
        name = CASES[i-1]
        print(name, flush=True)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            entry = path / "App.tsx"
            entry.write_text(fixture(rust, name))
            if args.reference:
                subprocess.run(["nsh", "test", "App.tsx"], cwd=path, check=True, text=True,
                               input='await app.waitFor("streams passed", {timeout:1500})\n', timeout=20)
                continue
            for mode in ("--tsx", "--bytecode"):
                src = entry
                if mode == "--bytecode":
                    src = path / "App.nshbc"
                    subprocess.run([app, "--compile", entry, "-o", src], check=True, timeout=20)
                    entry.unlink()
                proc = subprocess.run([app, "--headless", mode, src, "--expect-text", "streams passed"],
                                      timeout=20)
                if proc.returncode:
                    failed.append((name, mode))
    if failed:
        raise SystemExit(str(failed))


if __name__ == "__main__":
    main()
