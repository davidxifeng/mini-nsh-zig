"""Count link failures in the cases selected by Native Shell's own test scripts.

The upstream apps never run. A local offscreen fixture enumerates Application
methods without calling them. A passing import check says nothing about behavior.
"""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import re
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
domains = ("macos", "desktop", "base", "core", "events", "layout", "modules", "paint", "props")
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--root", type=Path, default=repo.parent / "native-shell")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/mini-nsh-zig")
parser.add_argument("--json", type=Path)
parser.add_argument("--markdown", type=Path)
args = parser.parse_args()
cases = args.root.resolve() / "tests/compat/cases"


def inspect(path):
    result = subprocess.run([args.bin, "--check-imports", path], capture_output=True, text=True, timeout=30)
    output = result.stderr
    exports = sorted(set(re.findall(r"\[imports\] .*?: missing export '([^']+)' from '([^']+)'", output)))
    ok = result.returncode == 0 and ", 0 binding errors" in output
    if result.returncode not in (0, 1) or (not ok and "error:" not in output):
        raise RuntimeError(f"unexpected checker result for {path}: {output[:500]}")
    reason = "" if ok else next((s for s in output.splitlines() if s.startswith("error:")), "unknown")
    return dict(case=path.stem, domain=path.parent.name, ok=ok, reason=reason,
                missing=[f"{module}.{name}" for name, module in exports],
                detail="" if ok else output.splitlines()[0] if output else "no diagnostics")


def sources():
    for domain in domains:
        root = cases / domain
        steps = (root / "script.txt").read_text()
        names = sorted(set(re.findall(r"^tap id:case-(\S+)", steps, re.MULTILINE)))
        if not names:
            raise ValueError(f"no cases selected in {root}")
        for name in names:
            path = root / f"{name}.tsx"
            if not path.is_file():
                raise FileNotFoundError(path)
            yield path


def report(label, rows):
    failed = [row for row in rows if not row["ok"]]
    names = {name for row in failed for name in row["missing"]}
    print(f"{label:12} {len(rows)-len(failed):3}/{len(rows):3} linked, {len(failed):3} failed, "
          f"{len(names):3} distinct missing exports", flush=True)


def camel(name):
    first, *rest = name.split("_")
    return first + "".join(word.capitalize() for word in rest)


def methods(source, name):
    block = source.split(f"impl {name} {{", 1)[1].split("\n}", 1)[0]
    return [camel(n) for n in re.findall(r"pub\(crate\) (?:async )?fn (\w+)\(", block)]


def registries():
    crates = args.root / "crates"
    pinned = (crates / "nsh-base/src/lib.rs").read_text().split("fn the_exports_are_pinned()", 1)[1]
    for var, module in [("components", "nsh/base"), ("plot", "nsh/base/plot")]:
        names = re.search(r"assert_eq!\(\s*" + var + r",\s*\[([^\]]+)\]", pinned)
        yield module, re.findall(r'"(\w+)"', names[1])
    desktop = (crates / "nsh-js/src/desktop.rs").read_text().split("const EXPORTS:", 1)[1].split("\n];", 1)[0]
    runtime = crates / "nsh-core/src/runtime"
    files = (runtime / "desktop_files.rs").read_text()
    assert "#[module(flat)]\nimpl DesktopFiles" in files
    yield "nsh/desktop", re.findall(r'^        "(\w+)",', desktop, re.M) + ["Application"] + methods(files, "DesktopFiles")
    yield "Application", methods((runtime / "desktop.rs").read_text(), "Application")
    standard = (crates / "nsh-core/src/js/mod.rs").read_text().split("const STANDARD_MODULES:", 1)[1]
    yield "standard modules", re.findall(r'"([a-z/]+)"', standard.split("];", 1)[0])


def surface():
    with tempfile.TemporaryDirectory() as tmp:
        entry = Path(tmp) / "App.tsx"
        for module, names in registries():
            assert names and len(set(names)) == len(names), module
            if module == "standard modules":
                missing = []
                for name in names:
                    entry.write_text(f'import "{name}";')
                    if not inspect(entry)["ok"]:
                        missing.append(name)
            elif module == "Application":
                entry.write_text('import { mount, View } from "nsh"; import { Application } from "nsh/desktop";\n'
                                 'console.log("methods=" + Object.keys(Application).filter(k => '
                                 'typeof Application[k] === "function").join(",")); mount(() => <View/>);')
                result = subprocess.run([args.bin, "--headless", "--tsx", entry], capture_output=True,
                                        check=True, text=True, timeout=30)
                found = re.search(r"methods=([\w,]+)", result.stdout + result.stderr)
                missing = sorted(set(names) - set(found[1].split(",")))
            else:
                entry.write_text('import { ' + ', '.join(names) + ' } from "' + module + '";')
                row = inspect(entry)
                if row["reason"] == "error: UnsupportedModule" and f"Cannot resolve '{module}'" in row["detail"]:
                    missing = names
                elif row["ok"] or row["reason"] == "error: InvalidImports" and row["missing"]:
                    missing = [n.removeprefix(module + ".") for n in row["missing"]]
                    assert set(missing) <= set(names)
                else:
                    raise RuntimeError(row["detail"])
            print(f"{module:18} {len(names)-len(missing)}/{len(names)} present, missing {', '.join(missing)}", flush=True)
            yield dict(module=module, expected=names, missing=missing)


revision = subprocess.check_output(["git", "-C", args.root, "rev-parse", "HEAD"], text=True).strip()
print(f"Native Shell {revision}")
inventory = list(surface())
with ThreadPoolExecutor(max_workers=4) as pool:
    rows = list(pool.map(inspect, sources()))
for domain in domains:
    report(domain, [r for r in rows if r["domain"] == domain])
report("mac targets", [r for r in rows if r["domain"] in ("macos", "desktop")])
report("all sampled", rows)
print(dict(Counter(r["reason"] for r in rows if not r["ok"])))
if args.json:
    args.json.write_text(json.dumps(dict(revision=revision, inventory=inventory, cases=rows), indent=2) + "\n")
if args.markdown:
    lines = [
        "# Native Shell import audit", "",
        f"Reference checkout `{revision}`. Run from the Zig repository root with a freshly built binary.", "",
        "```sh", "mise exec -- zig build",
        "python3 scripts/upstream_imports.py --root ../native-shell --markdown docs/UPSTREAM_IMPORTS.md",
        "```", "",
        "## Public names", "",
        "The base and plot rows use the component lists pinned in nsh-base. "
        "The desktop row combines the hand-written exports, Application and flat DesktopFiles functions. "
        "The Application row checks callable enumerable members on the headless JS object. "
        "The standard library row checks bare module resolution. These sets overlap the cases below.", "",
        "| Surface | Present | Expected | Missing |", "| --- | ---: | ---: | --- |",
    ]
    for item in inventory:
        n = len(item["expected"])
        missing = item["missing"]
        labels = ", ".join(f"`{x}`" for x in missing) or "None"
        lines.append(f"| {item['module']} | {n-len(missing)} | {n} | {labels} |")
    lines += [
        "", "## Upstream cases", "",
        "Each distinct case selected by `tap id:case-…` in the listed scripts is linked independently "
        "with its original manifest using `--check-imports`. Only macos and desktop target macOS explicitly. "
        "Shared suites include platform-specific imports. A successful link leaves props, signatures, "
        "behavior, permissions, native presentation and performance unverified.", "",
        "| Domain | Linked | Failed | Cases |", "| --- | ---: | ---: | ---: |",
    ]
    for domain in (*domains, "Total"):
        group = [r for r in rows if domain == "Total" or r["domain"] == domain]
        n = sum(r["ok"] for r in group)
        lines.append(f"| {domain} | {n} | {len(group)-n} | {len(group)} |")
    missing = {name for r in rows for name in r["missing"]}
    lines += [
        "", f"The checker reported {len(missing)} unique missing module/export pairs. "
        "Unresolved modules, assets or syntax errors can prevent further diagnostics. "
        "One missing export can affect many cases. A case can also need many exports.", "",
        "## Failed cases", "",
        "| Case | First failure category | Missing names or first diagnostic |", "| --- | --- | --- |",
    ]
    for r in rows:
        if r["ok"]:
            continue
        issue = ", ".join(f"`{key}`" for key in r["missing"]) or r["detail"].replace("|", "&#124;")
        lines.append(f"| {r['domain']}/{r['case']} | {r['reason'].removeprefix('error: ')} | {issue} |")
    args.markdown.write_text("\n".join(lines) + "\n")
