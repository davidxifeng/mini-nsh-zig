"""Run mymd's writing model against its actual Markdown split and write methods."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("plugin", type=Path)
parser.add_argument("--mymd", type=Path, default=repo.parent / "mymd")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
args = parser.parse_args()
ui = args.mymd / "src/ui"


def run(*options):
    subprocess.run([args.bin.resolve(), "--native", args.plugin.resolve(), *options], check=True, timeout=45)


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp) / "model"
    root.mkdir()
    shutil.copyfile(ui / "writingModel.ts", root / "writingModel.ts")
    declaration = root / "native.d.ts"
    shutil.copyfile(args.plugin.resolve().with_suffix(".d.ts"), declaration)
    subprocess.run([args.bin.resolve(), "check", root, "--", "--skipLibCheck", "false"], check=True, timeout=30)
    declaration.unlink()
    tests = (ui / "writingModel.test.tsx").read_text()
    (root / "writingModel.test.tsx").write_text(tests.replace('"nsh/test"', '"./probe"'))
    (root / "probe.js").write_text("""
export let passed = 0;
export function test(name,run) {
  try { run(); ++passed; } catch (e) { throw Error(name + " " + e); }
}
export function expect(x) {
  return {
    toBe(y) { if (!Object.is(x,y)) throw Error(x+" expected "+y); },
    toEqual(y) { if (JSON.stringify(x)!==JSON.stringify(y)) throw Error(JSON.stringify(x)+" expected "+JSON.stringify(y)); },
    toContain(y) { if (!x.includes(y)) throw Error(x+" missing "+y); }
  };
}
""")
    entry = root / "App.tsx"
    entry.write_text("""
import "./writingModel.test";
import { passed } from "./probe";
import { mount, Text } from "nsh";
mount(() => <Text>{passed} passed</Text>);
""")
    archive = Path(tmp) / "model.nshbc"
    steps = ["--expect-text", "3 passed"]
    run("--check-imports", entry)
    run("--headless", "--tsx", entry, *steps)
    run("--compile", entry, "-o", archive)
    shutil.rmtree(root)
    run("--headless", "--bytecode", archive, *steps)
