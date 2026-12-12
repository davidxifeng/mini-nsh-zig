"""Run mymd's writing model against its actual Markdown prepare and write methods."""
import argparse
import json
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
    count = sum(line.startswith("test(") for line in tests.splitlines())
    assert count >= 4
    steps = ["--expect-text", f"{count} passed"]
    run("--check-imports", entry)
    run("--headless", "--tsx", entry, *steps)
    run("--compile", entry, "-o", archive)
    shutil.rmtree(root)
    run("--headless", "--bytecode", archive, *steps)

    # Load the application's own workspace and assets, with a private home
    # for settings. Replay through a detached archive after removing source.
    pane = Path(tmp) / "workspace"
    shutil.copytree(ui, pane / "src/ui")
    for name in ("locales", "assets"):
        shutil.copytree(args.mymd / name, pane / name)
    entry = pane / "App.tsx"
    entry.write_text('import "./src/ui/EditorWorkspace.harness";\n')
    archive = Path(tmp) / "workspace.nshbc"
    run("--check-imports", entry)
    run("--compile", entry, "-o", archive)
    for mode, source in (("--tsx", entry), ("--bytecode", archive)):
        if mode == "--bytecode":
            shutil.rmtree(pane)
        home = Path(tmp) / mode[2:]
        (home / "data").mkdir(parents=True)

        def writing(note, *steps, read_only=False):
            params = json.dumps(dict(note=note, readOnly=read_only, locale="en"))
            run("--headless", "--home-dir", home, "--data-dir", home / "data", mode, source,
                "--host-params", params, "--viewport", "1000x850", "--await-native", "5000",
                "--press-id", "mode-write", "--expect-id", "workspace-mode-write", *steps)

        writing("", "--expect-id", "writing-editor", "--expect-no-id", "pane-preview",
                "--expect-no-id", "document-editor",
                *(v for c in "# Title" for v in ("--editor", "writing-editor " + json.dumps(dict(insert=c)))),
                "--editor", 'writing-editor {"expect":"Title","key":"enter"}',
                *(v for c in "中文**重点**" for v in ("--editor", "writing-editor " + json.dumps(dict(insert=c)))),
                "--editor", r'writing-editor {"expect":"Title\n中文重点","span":{"at":8,"bold":true}}',
                "--expect-text", "# Title\n\n中文**重点**", "--press-id", "mode-edit",
                "--editor", r'document-editor {"expect":"# Title\n\n中文**重点**"}',
                "--press-id", "mode-write", "--editor", r'writing-editor {"expect":"Title\n中文重点"}')
        writing("# hi\n\nhi HI", "--key", "mod+f", "--fill-id", "document-find-input hi",
                "--expect-text", "1 of 3", "--submit-id", "document-find-input", "--expect-text", "2 of 3",
                "--press-id", "switch-document", "--expect-text", "1 of 1", "--press-id", "document-find-close",
                "--expect-no-id", "document-find", "--editor", 'writing-editor {"expect":"hi in another file"}')
        header = "---\ntitle: 元数据\n---"
        note = header + "\n\n# Title"
        changed = note.replace("元数据", "New")
        edit = ("--press-id", "writing-yaml", "--expect-input", "writing-part-input " + header,
                "--editor", 'writing-part-input {"multiline":true,"autoCorrect":false}',
                "--editor", 'writing-part-input {"mark":"かな"}', "--editor", 'writing-part-input {"insert":"仮名"}',
                "--expect-input", "writing-part-input " + header + "仮名",
                "--fill-id", "writing-part-input " + header.replace("元数据", "New"), "--expect-text", changed)
        writing(note, "--expect-no-id", "writing-fallback", "--expect-no-id", "document-editor",
                "--editor", r'writing-editor {"expect":"\ufffc\nTitle"}', "--expect-text", note,
                *edit, "--press-id", "writing-cancel", "--expect-text", note,
                *edit, "--press-id", "writing-apply", "--expect-text", changed,
                "--editor", 'writing-editor {"key":"undo"}', "--expect-text", note,
                "--editor", 'writing-editor {"key":"redo"}', "--expect-text", changed,
                "--press-id", "switch-document", "--expect-id", "writing-editor")
        def type_chars(text):
            return (v for c in text for v in ("--editor", "writing-editor " + json.dumps(dict(insert=c))))

        writing("", *type_chars("正文 $x^2$"), "--expect-id", "writing-formula",
                "--editor", 'writing-editor {"key":"enter"}',
                *type_chars("$$a+b$$"), "--expect-id", "writing-math",
                *type_chars("<!-- 记录 -->"), "--expect-id", "writing-comment",
                *type_chars("结尾"), "--expect-text", "正文 $x^2$\n\n$$a+b$$\n\n<!-- 记录 -->\n\n结尾")
        paste = "---\ntitle: 夜晚\n---\n\n# 夜晚\n\n文字 $t$。[^1]\n\n[^1]: 注"
        writing("", "--editor", "writing-editor " + json.dumps(dict(pasteText=paste)),
                "--expect-id", "writing-yaml", "--expect-id", "writing-footnoteRef", "--expect-text", paste,
                "--editor", 'writing-editor {"key":"undo"}', "--editor", 'writing-editor {"expect":""}',
                "--editor", 'writing-editor {"key":"redo"}', "--expect-text", paste)
        writing("", *type_chars("前后"), "--editor", 'writing-editor {"select":[1,1]}',
                "--editor", 'writing-editor {"pasteText":"$x$"}', "--expect-id", "writing-formula",
                "--expect-text", "前$x$后", "--editor", 'writing-editor {"select":[3,3]}',
                "--editor", 'writing-editor {"key":"enter"}', *type_chars("``` "),
                "--editor", 'writing-editor {"pasteText":"$y$"}',
                "--editor", r'writing-editor {"expect":"前\ufffc后\n$y$"}',
                "--expect-text", "前$x$后\n\n```\n$y$\n```")
        math = "开头\n\n$$\nx^2\n$$\n\n结尾"
        draft = math.replace("x^2", "y^3")
        preview = ("--press-id", "writing-math", "--focus-id", "writing-part-input", "--expect-input", "writing-part-input x^2",
                   "--fill-id", "writing-part-input y^3", "--expect-id", "writing-equation", "--expect-text", draft)
        writing(math, *preview, "--key", "escape", "--expect-no-id", "writing-part-input", "--expect-text", math,
                *preview, "--key", "mod+enter", "--expect-no-id", "writing-part-input", "--expect-text", draft,
                "--editor", 'writing-editor {"key":"undo"}', "--expect-text", math)
        html = "# 标题\n\n<div>原文</div>\n\n**正文**"
        writing(html, "--press-id", "writing-html", "--expect-input", "writing-part-input <div>原文</div>",
                "--fill-id", "writing-part-input <div>新内容</div>", "--press-id", "mode-edit",
                "--editor", "document-editor " + json.dumps(dict(expect=html.replace("原文", "新内容"))),
                "--press-id", "mode-write", "--press-id", "writing-html",
                "--expect-input", "writing-part-input <div>新内容</div>")
        mixed = "正文[^x]、$x^2$ 和 [甲][a]。\n\n[^x]: 解释\n\n[a]: ./a.md\n"
        expected = mixed
        parts = []
        for kind, before, after in (("footnoteRef", "解释", "详细说明"), ("formula", "x^2", "x^3"),
                                    ("linkRef", "./a.md", "./b.md")):
            expected = expected.replace(before, after)
            parts.extend(("--press-id", "writing-" + kind, "--expect-input", "writing-part-input " + before,
                          "--fill-id", "writing-part-input " + after, "--press-id", "writing-apply",
                          "--expect-text", expected))
        writing(mixed, "--expect-text", mixed, *parts, "--press-id", "mode-edit",
                "--editor", "document-editor " + json.dumps(dict(expect=expected)))
        writing("", "--editor", 'writing-editor {"insert":"正文"}', "--editor", 'writing-editor {"select":[0,2]}',
                "--expect-id", "writing-bold", "--press-id", "writing-bold", "--expect-text", "**正文**",
                "--editor", 'writing-editor {"span":{"at":0,"bold":true},"key":"undo"}', "--expect-text", "正文",
                "--editor", 'writing-editor {"span":{"at":0,"bold":false},"key":"redo"}', "--expect-text", "**正文**")
        writing("保持原样", "--key", "mod+f", "--fill-id", "document-find-input 原样",
                "--expect-text", "1 of 1", "--press-id", "document-find-close",
                "--editor", 'writing-editor {"insert":"x","expect":"保持原样"}', "--expect-no-id", "writing-bold",
                read_only=True)
        tasks = "- [ ] 准备\n- [x] 完成"
        writing(tasks, "--editor", r'writing-editor {"expect":"准备\n完成"}',
                "--expect-label", "writing-editor-task-0 准备", "--press-id", "writing-editor-task-0",
                "--expect-text", "- [x] 准备\n- [x] 完成",
                "--editor", 'writing-editor {"key":"undo"}', "--expect-text", tasks,
                "--editor", 'writing-editor {"key":"redo"}', "--expect-text", "- [x] 准备\n- [x] 完成",
                "--editor", 'writing-editor {"insert":"test"}', "--editor", 'writing-editor {"select":[2,4]}',
                "--key", "mod+f", "--expect-input", "document-find-input st", "--expect-text", "1 of 1")
        # The app resolves this local fixture itself. Preserve its source URL
        # through a native deletion, undo and return to Markdown.
        photo = "![cover](data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAADAAAAAYCAIAAAAzn+mLAAAAQ0lEQVR4nM3OQQEAIBCAMKSFxY1oDv9XQJZga59LicRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjMRIjL8D0wPSowHF7OGUJQAAAABJRU5ErkJggg==)\n\nafter"
        writing(photo, "--editor", r'writing-editor {"expect":"\ufffc\nafter"}',
                "--expect-label", "writing-image cover", "--editor", 'writing-editor {"select":[0,1]}',
                "--editor", 'writing-editor {"insert":"x"}', "--expect-no-id", "writing-image",
                "--editor", 'writing-editor {"key":"undo"}', "--expect-label", "writing-image cover",
                "--press-id", "mode-edit", "--editor", "document-editor " + json.dumps(dict(expect=photo)))
        writing("![broken](data:image/png;base64,AA==)",
                "--editor", r'writing-editor {"expect":"\ufffc"}',
                "--expect-no-id", "writing-image", "--expect-text", "broken")
