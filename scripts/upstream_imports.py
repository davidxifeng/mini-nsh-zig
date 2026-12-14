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

from upstream_cases import inspect_imports, mac_inventory, read_script

repo = Path(__file__).resolve().parents[1]
domains = ("macos", "desktop", "base", "core", "events", "layout", "modules", "paint", "props")
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--root", type=Path, default=repo.parent / "native-shell")
parser.add_argument("--bin", type=Path, default=repo / "zig-out/bin/nz")
parser.add_argument("--json", type=Path)
parser.add_argument("--markdown", type=Path)
args = parser.parse_args()
cases = args.root.resolve() / "tests/compat/cases"


def inspect(path):
    return inspect_imports(args.bin, path)


def sources(suites):
    for domain in domains:
        root = cases / domain
        suite = suites[domain] if domain in suites else read_script(root)
        for name in sorted(suite["cases"]):
            yield root / suite["cases"][name]["source"]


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
suites = mac_inventory(cases)
with ThreadPoolExecutor(max_workers=4) as pool:
    rows = list(pool.map(inspect, sources(suites)))
for domain in domains:
    report(domain, [r for r in rows if r["domain"] == domain])
report("mac targets", [r for r in rows if r["domain"] in ("macos", "desktop")])
report("all sampled", rows)
print(dict(Counter(r["reason"] for r in rows if not r["ok"])))
if args.json:
    args.json.write_text(json.dumps(dict(revision=revision, inventory=inventory, cases=rows, mac_suites=suites), indent=2) + "\n")
if args.markdown:
    lines = [
        "# Native Shell 导入检查", "",
        f"参考源码为 Native Shell `{revision}`。在本仓库根目录重新构建后，可用以下命令更新本页。", "",
        "```sh", "mise exec -- zig build",
        "mise exec -- python3 scripts/upstream_imports.py --root ../native-shell --markdown docs/UPSTREAM_IMPORTS.md",
        "```", "",
        "## 公开名称", "",
        "`nsh/base` 和绘图组件以 nsh-base 固定的组件列表为准。`nsh/desktop` 包含手写导出、"
        "`Application` 和 `DesktopFiles` 的平铺函数。单列的 `Application` 只枚举无窗口 JS 对象上"
        "可调用的自有成员。标准模块只检查能否用模块名直接导入。各行与下方用例有重叠。", "",
        "| 接口 | 已找到 | 参考数 | 缺失名称 |", "| --- | ---: | ---: | --- |",
    ]
    for item in inventory:
        n = len(item["expected"])
        missing = item["missing"]
        labels = ", ".join(f"`{x}`" for x in missing) or "无"
        module = "标准模块" if item["module"] == "standard modules" else item["module"]
        lines.append(f"| {module} | {n-len(missing)} | {n} | {labels} |")
    lines += [
        "", "## 按用例检查链接", "",
        "按上游脚本中的 `tap id:case-…` 去重，保留各自的原始清单，逐个运行 `--check-imports`。"
        "只有 `macos` 和 `desktop` 明确面向 macOS，共享用例也可能导入其他平台的接口。"
        "链接成功只说明名称能解析。另见[类型对照](PUBLIC_CONTRACTS.md)和[行为回放](MACOS_PORTING.md#m4-results)。"
        "权限、原生呈现和性能需要单独验证。", "",
        "| 用例组 | 链接成功 | 失败 | 总数 |", "| --- | ---: | ---: | ---: |",
    ]
    for domain in (*domains, "合计"):
        group = [r for r in rows if domain == "合计" or r["domain"] == domain]
        n = sum(r["ok"] for r in group)
        lines.append(f"| {domain} | {n} | {len(group)-n} | {len(group)} |")
    missing = {name for r in rows for name in r["missing"]}
    lines += [
        "", f"按模块名和导出名去重后，共缺 {len(missing)} 项。多个用例可能依赖同一个导出，"
        "同一用例也可能缺少多项。模块、资源或语法错误可能阻断后续诊断。",
    ]
    if any(not r["ok"] for r in rows):
        lines += [
            "", "## 失败用例", "",
            "| 用例 | 首个错误类别 | 缺失名称或首条诊断 |", "| --- | --- | --- |",
        ]
    for r in rows:
        if r["ok"]:
            continue
        issue = ", ".join(f"`{key}`" for key in r["missing"]) or r["detail"].replace("|", "&#124;")
        lines.append(f"| {r['domain']}/{r['case']} | {r['reason'].removeprefix('error: ')} | {issue} |")
    args.markdown.write_text("\n".join(lines) + "\n")
