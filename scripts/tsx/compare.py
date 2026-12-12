"""Optional macOS TSX benchmark. Build out of tree, never launch either UI."""
import ctypes
import json
import math
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess

root = Path(__file__).resolve().parents[2]
os.chdir(root)
nsh = Path(os.environ.get("NSH_ROOT", "../native-shell")).resolve()
cache = root / ".cache/tsx-comparison"
driver = cache / "driver"
library = cache / "target/release/libnsh_compare.dylib"
samples = 300


def build():
    cache.mkdir(exist_ok=True, parents=True)
    lock = nsh / "Cargo.lock"
    oxc = re.search(r'name = "oxc"\nversion = "([^"]+)"', lock.read_text())[1]
    shutil.copyfile(lock, cache / "Cargo.lock")
    (cache / "Cargo.toml").write_text(f"""
[package]
name = "nsh-compare"
version = "0.1.0"
edition = "2024"
autobins = false

[lib]
crate-type = ["cdylib"]
path = {json.dumps(str(root / "scripts/tsx/reference.rs"))}

[dependencies]
nsh-bundler = {{ path = {json.dumps(str(nsh / "crates/nsh-bundler"))}, default-features = false }}
oxc = "={oxc}"

[patch.crates-io]
nsh-core = {{ path = {json.dumps(str(nsh / "crates/nsh-core"))} }}
""")
    subprocess.run(["cargo", "build", "--release", "--offline", "--lib", "-j4"], cwd=cache, check=True)
    subprocess.run(["zig", "build-exe", "-O", "ReleaseFast", "-lc", "--dep", "mini_nsh",
                    "-Mroot=scripts/tsx/driver.zig", "-Mmini_nsh=src/root.zig",
                    f"-femit-bin={driver}"], check=True)
    return oxc


def measure(source, ref, timed, js_error_offset):
    argv = [driver, source, str(samples if timed else 0)]
    if ref:
        argv.append(library)
    if timed:
        argv = ["/usr/bin/time", "-l", *argv]
    proc = subprocess.run(argv, capture_output=True, timeout=30)
    if proc.returncode == 2:
        return {"status": "rejected", "reason": proc.stdout.decode()[:400]}
    proc.check_returncode()
    offset = js_error_offset(proc.stdout, len(proc.stdout))
    if offset >= 0:
        return {"status": "invalid JS", "output_line": proc.stdout.count(b"\n", 0, offset) + 1,
                "near": proc.stdout[max(0, offset - 30):offset + 30].decode(errors="replace")}
    result = {"status": "compiled", "bytes": len(proc.stdout)}
    if timed:
        stats = proc.stderr.decode()
        ns = sorted(json.loads(re.search(r"^samples=(.+)$", stats, re.M)[1]))
        assert len(ns) == samples
        rss = int(re.search(r"(\d+)\s+maximum resident set size", stats)[1])
        result.update(p50_us=statistics.median(ns) / 1000,
                      p95_us=ns[math.ceil(.95 * samples) - 1] / 1000,
                      peak_mib=round(rss / 2**20, 2))
    return result


def cases():
    for file in ("examples/Counter.tsx", "examples/Tasks.tsx", "examples/Showcase.tsx",
                 "tests/compat/Syntax.tsx", "tests/compat/Reactive.tsx",
                 "tests/compat/Refs.tsx", "tests/compat/Exports.tsx",
                 "tests/compat/Assertions.tsx", "tests/compat/Generics.tsx",
                 "tests/compat/Templates.tsx"):
        yield "local", Path(file), True
    core = nsh / "tests/compat/cases/core"
    assert (core / "core-reactive.tsx").exists()
    for file in sorted(core.glob("*.tsx")):
        yield "upstream", file, file.name == "core-reactive.tsx"
    large = cache / "Rows.tsx"
    large.write_text('import { View, Text } from "nsh";\nexport const rows = <View>\n' +
                     "".join(f'<Text style={{{{fontSize: 14}}}}>Row {i}</Text>\n'
                             for i in range(1000)) + '</View>;\n')
    yield "synthetic", large, True
    probes = {
        "enum": "enum Mode { Off, On } export const x = Mode.On;",
        "namespace": "namespace Data { export const n = 1 } export const x = Data.n;",
        "class": "export class Count { constructor(public n: number) {} }",
        "assertion": "const n: number | null = 1; export const x = n! + 1;",
        "ambient": "declare const n: number; export const x = n;",
        "definite": "let n!: number; export function set(v: number) { n = v; }",
        "rest": "export const fn = (...args: unknown[]) => args.length;",
        "objectArgs": "export const x = fn<{ a: string; b: number }, { c: number }>();",
        "overload": "function id(n: number): number; function id(n: number) { return n }",
        "generic": "export const id = <T,>(x: T): T => x;",
        "mapped": 'type Box<T> = { [K in keyof T]?: T[K] }; export const x: Box<{a: string}> = {};',
        "satisfies": "export const x = { a: 1 } as const satisfies { a: number };",
        "fragment": 'import { Text } from "nsh"; export const x = <><Text>Hello</Text></>;',
        "template": "export const s = `hello ${1 as number}`;",
        "regex": "export const match = /<abc>/.test('abc');",
        "typeOnly": 'import type { ViewProps } from "nsh"; export const x: ViewProps = {};',
    }
    for name, code in probes.items():
        path = cache / (name + ".tsx")
        path.write_text(code)
        yield "syntax", path, False
    for name, code in {"mismatched": "const x = <View></Text>;",
                       "expression": "const x: number = ;"}.items():
        path = cache / (name + ".tsx")
        path.write_text(code)
        yield "malformed", path, False


def main():
    oxc = build()
    js_error_offset = ctypes.CDLL(str(library)).js_error_offset
    js_error_offset.argtypes = [ctypes.c_char_p, ctypes.c_size_t]
    js_error_offset.restype = ctypes.c_ssize_t
    rows = []
    for group, path, timed in cases():
        row = {"group": group, "name": path.name, "input": path.stat().st_size}
        for ref in (False, True):
            row["nsh" if ref else "zig"] = measure(path, ref, timed, js_error_offset)
        rows.append(row)
        print(group, path.name, *(row[k].get("p50_us", row[k]["status"]) for k in ("zig", "nsh")))
    report = {"nsh": subprocess.check_output(["git", "-C", nsh, "rev-parse", "HEAD"],
                                             text=True).strip(),
              "oxc": oxc, "samples": samples, "rows": rows}
    for group in ("local", "upstream", "syntax", "synthetic"):
        cases_in_group = [row for row in rows if row["group"] == group]
        print(group, *(f"{k} {sum(r[k]['status'] == 'compiled' for r in cases_in_group)}/{len(cases_in_group)}"
                       for k in ("zig", "nsh")))
    (cache / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    for row in rows:
        if row["group"] in ("syntax", "synthetic"):
            assert row["nsh"]["status"] == "compiled", row
        if row["group"] == "malformed":
            assert all(row[k]["status"] != "compiled" for k in ("zig", "nsh")), row
        if row["group"] in ("local", "synthetic", "upstream") or row["name"] in (
                "assertion.tsx", "definite.tsx", "rest.tsx", "objectArgs.tsx", "generic.tsx",
                "mapped.tsx", "satisfies.tsx", "fragment.tsx", "template.tsx", "regex.tsx",
                "typeOnly.tsx"):
            assert row["zig"]["status"] == "compiled", row


if __name__ == "__main__":
    main()
