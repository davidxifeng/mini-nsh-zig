"""Independent NSHB v3 asset and capability checks for the macOS probes."""
import json
from pathlib import Path
import struct
import subprocess
import tempfile


def verify_archive(root, data, *, documents=None):
    manifest = root / "nsh.json"
    config = json.loads(manifest.read_text()) if manifest.exists() else {}
    quit_mode = config.get("application", {}).get("quitMode")
    if documents is None:
        documents = bool(config.get("fileTypes"))
    if ("capabilities" in config or quit_mode is not None or documents or config.get("schemes") or config.get("links")) and data[:5] != b"NSHB\x03":
        raise AssertionError("missing capability table")
    if data[:5] == b"NSHB\x03":
        offset = 12 + struct.unpack_from("<I", data, 8)[0]
        seen = set()
        locale_data = None
        caps = config.get("capabilities", {})
        permissions = {}
        info = {k: config[k] if isinstance(config.get(k), str) else None for k in ("name","version","id")}
        number = config.get("build")
        info["build"] = number if type(number) is int and 0 <= number < 2**64 else None
        if any(v is not None for v in info.values()):
            permissions["nsh:appInfo"] = dict(info, development=True)
        bar = config.get("statusBar")
        if isinstance(bar, dict):
            status = {}
            if bar.get("foreground") in ("light", "dark", "auto"):
                status["foreground"] = bar["foreground"]
            if type(bar.get("hidden")) is bool:
                status["hidden"] = bar["hidden"]
            if status:
                permissions["nsh:statusBar"] = status
        if documents or config.get("schemes") or config.get("links"):
            permissions["nsh:links"] = dict(documents=documents, schemes=config.get("schemes", []),
                links=[dict(host=link["host"], paths=link.get("paths", [])) for link in config.get("links", [])])
        if config.get("tailwind") is not None:
            permissions["nsh:tailwind"] = config["tailwind"]
        if "capabilities" in config:
            links = caps.get("openUrl") or {}
            schemes = ["*"] if links is True else links.get("schemes", [])
            grant = caps.get("windows", False)
            windows = None
            if grant is not False:
                windows = dict(kinds=[], levels=[], max=None, overlay=False)
                if grant is not True:
                    windows.update(grant)
            web = caps.get("webview")
            permissions["nsh:desktop"] = dict(
                webview=None if web is None else dict(
                    hosts=web.get("hosts", []), input=web.get("input", False),
                    runtimeOrigin=web.get("runtimeOrigin", False)),
                windows=windows, application=caps.get("application", False),
                notifications=caps.get("notifications", False),
                clipboard=caps.get("clipboard", False), picker=caps.get("picker", False), schemes=schemes,
            )
        if "fs" in caps:
            permissions["nsh:fs"] = {"read": [], "write": [], **caps["fs"]}
        if "process" in caps:
            permissions["nsh:process"] = {"execute": [], "env": [], "exit": False, **caps["process"]}
        if "network" in caps:
            permissions["nsh:network"] = caps["network"]
        if caps.get("audio"):
            permissions["nsh:audio"] = 1
        if caps.get("homeDir"):
            permissions["nsh:homeDir"] = 1
        while offset < len(data):
            n, size = struct.unpack_from("<II", data, offset)
            offset += 8
            url = data[offset:offset+n].decode()
            offset += n
            if url in permissions:
                expected = permissions.pop(url)
                actual = json.loads(data[offset:offset+size])
                if actual != expected:
                    raise AssertionError(f"{url} expected {expected!r}, found {actual!r}")
                offset += size
                continue
            if url == "nsh:i18n":
                assert locale_data is None
                locale_data = json.loads(data[offset:offset+size])
                tables = locale_data["translations"]
                for file in (root / "locales").glob("*.json"):
                    for key, value in json.loads(file.read_text()).items():
                        if isinstance(value, str):
                            assert tables[file.stem.split(".")[-1]][key] == value
                allowed = config.get("locales", list(tables))
                assert set(locale_data["languages"]) <= {s.split("-")[0].lower() for s in allowed}
                offset += size
                continue
            if url == "nsh:quitMode":
                assert quit_mode is not None and data[offset:offset+size] == quit_mode.encode()
                quit_mode = None
                offset += size
                continue
            if url == "nsh:desktop":
                raise AssertionError("unexpected or duplicate nsh:desktop")
            if url == "nsh:host":
                assert data[offset:offset+size] == b"settings"
                offset += size
                continue
            if url in ("nsh:theme", "nsh:appearance"):
                expected = (root / "theme.json").read_bytes() if url == "nsh:theme" else b"light"
                assert data[offset:offset+size] == expected
                offset += size
                continue
            assert url.startswith("asset:/") and url not in seen
            seen.add(url)
            path = (root / url[7:]).resolve()
            assert path.is_relative_to(root) and path.read_bytes() == data[offset:offset+size], url
            offset += size
        expected = {"asset:/" + str(p.relative_to(root)) for p in (root / "assets").rglob("*") if p.is_file()}
        if permissions:
            raise AssertionError(f"missing permissions {list(permissions)}")
        assert quit_mode is None, "missing application quit mode"
        if any((root / "locales").glob("*.json")):
            assert locale_data is not None
        assert seen == expected, seen ^ expected
        print(f"checked {len(seen)} bundled assets", flush=True)
        return locale_data


def check_locales(binary):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        entry = root / "App.tsx"
        entry.write_text('import { Text, mount } from "nsh"; mount(() => <Text>Languages</Text>);')
        locales = root / "locales"
        locales.mkdir()
        (locales / "en.json").write_text('{"message":"Welcome"}')
        (locales / "other.yml").write_text("_version: 2\nmessage:\n  de: Willkommen\n")
        archive = root / "app.nshbc"
        command = [binary, "--compile", entry, "-o", archive]
        for declared in (False, True):
            if declared:
                (root / "nsh.json").write_text('{"locales":["ja"],"timeZones":["Asia/Tokyo"]}')
            subprocess.run(command, check=True)
            payload = archive.read_bytes()
            assert str(root).encode() not in payload
            data = verify_archive(root, payload)
            assert set(data["languages"]) == ({"ja"} if declared else {"de"})
            assert data["translations"]["de"]["message"] == "Willkommen"
            if declared:
                assert data["zones"][0]["name"] == "Asia/Tokyo"
        (locales / "bad.json").symlink_to(root / "nsh.json")
        assert subprocess.run(command, capture_output=True).returncode != 0
        (locales / "bad.json").unlink()
        (locales / "bad.json").write_text("{")
        assert subprocess.run(command, capture_output=True).returncode != 0


def check_link_claims(binary):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        entry = root / "App.tsx"
        entry.write_text('import { Text, mount } from "nsh"; mount(() => <Text>Links</Text>);')
        manifest = root / "nsh.json"
        archive = root / "links.nshbc"
        claims = dict(schemes=["Store+app"], links=[{"host":"*.shop.example","paths":["/orders/*"]}])
        command = [binary, "--compile", entry, "-o", archive]
        docs = [dict(name="Note", extensions=["note"])]
        invalid = [dict(name="Ignored", extensions=[".bad"])]
        for config, expected in [(claims, False), (dict(fileTypes=docs), True),
                                 (dict(claims, fileTypes=docs), True), (dict(claims, fileTypes=invalid), False)]:
            manifest.write_text(json.dumps(config))
            subprocess.run(command, check=True)
            verify_archive(root, archive.read_bytes(), documents=expected)
        for config in [dict(schemes=["https"]), dict(links=[dict(host="*.example.com",paths=["*"])])]:
            manifest.write_text(json.dumps(config))
            assert subprocess.run(command, stderr=subprocess.PIPE).returncode != 0


def check_application_grants(binary):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        entry = root / "App.tsx"
        entry.write_text('import { Text, mount } from "nsh"; mount(() => <Text>ready</Text>);')
        archive = root / "test.nshbc"
        manifest = root / "nsh.json"
        for caps in (None, {}, {"webview": {}}, {"webview": {"hosts": ["test.invalid"], "input": True, "runtimeOrigin": True}},
                     {"application": False}, {"application": True}):
            # Appearance forces the resource table even for standalone apps.
            config = {"appearance": "light", "application": {"quitMode": "explicit"}}
            if caps is not None:
                config["capabilities"] = caps
            manifest.write_text(json.dumps(config))
            subprocess.run([binary, "--compile", entry, "-o", archive], check=True, timeout=30)
            data = archive.read_bytes()
            if not data.startswith(b"NSHB\x03"):
                raise AssertionError("test requires an NSHB v3 resource table")
            verify_archive(root, data)
            subprocess.run([binary, "--headless", "--bytecode", archive,
                            "--desktop-event", '{"event":"closePress"}',
                            "--expect-desktop", '{"quitMode":"explicit","hidden":true,"quit":false}'],
                           check=True, timeout=30)

        # A valid archive granting more than the manifest permits must fail.
        manifest.write_text(json.dumps({**config, "capabilities": {"application": False}}))
        try:
            verify_archive(root, data)
        except AssertionError as error:
            if not str(error).startswith("nsh:desktop expected"):
                raise
        else:
            raise AssertionError("unexpected application grant escaped detection")
        print("NSHB application grants and negative control passed")


def check_app_info(binary):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        entry = root / "App.tsx"
        manifest = root / "nsh.json"
        entry.write_text("""import { Text, mount, appInfo } from "nsh";
import { first } from "./early";
const info = appInfo();
first.name = "changed";
mount(()=><Text>{[info.name ?? "-", info.id ?? "-", info.version ?? "-", first.build ?? "-", info.development].join("/")}</Text>);""")
        (root / "early.js").write_text('import {appInfo} from "nsh"; export const first=appInfo();')
        def verify(mode, source, value, *flags):
            subprocess.run([binary, "--headless", *flags, mode, source, "--expect-text", value],
                           check=True, timeout=30)
        verify("--tsx", entry, "-/-/-/-/true")
        manifest.write_text(json.dumps(dict(name="日記", id="example.app", build=0, version="1.2", development=False)))
        for release in (False, True):
            flags = ["--release"] if release else []
            verify("--tsx", entry, "日記/example.app/1.2/0/" + str(not release).lower(), *flags)
            archive = root / f"{release}.nshbc"
            subprocess.run([binary, *flags, "--compile", entry, "-o", archive], check=True, timeout=30)
            if not release:
                verify_archive(root, archive.read_bytes())
        entry.unlink()
        manifest.unlink()
        (root / "early.js").unlink()
        verify("--bytecode", root / "False.nshbc", "日記/example.app/1.2/0/true")
        verify("--bytecode", root / "True.nshbc", "日記/example.app/1.2/0/false")
        print("Development and release appInfo with detached bytecode passed")


def check_invalid_fonts(binary):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        entry = root / "App.tsx"
        archive = root / "bad.nshbc"
        # Both compressed and unpacked sizes count, even with no payload.
        header = bytearray(64)
        header[:4] = b"wOFF"
        struct.pack_into(">H", header, 12, 1)
        struct.pack_into(">II", header, 52, 1, 134217729)
        for ext, data in (("ttf", b"invalid"), ("woff", header), ("woff2", b"wOF2"*12)):
            (root / f"font.{ext}").write_bytes(data)
            entry.write_text(f'import font from "./font.{ext}"; console.log(font);')
            run = subprocess.run([binary, "--compile", entry, "-o", archive],
                                 capture_output=True, timeout=20)
            assert run.returncode > 0 and b"InvalidFont" in run.stderr and not archive.exists(), run
        print("Malformed fonts refused before archiving")


def check_module_urls(binary):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        app = root / "source #100% 東京"
        lib = app / "sub"
        lib.mkdir(parents=True)
        entry, helper = app / "App.tsx", lib / "helper.js"
        helper.write_text("export const sibling = new URL('./logo.png', import.meta.url).href;")
        entry.write_text('import { Text, mount } from "nsh"; import { sibling } from "./sub/helper.js"; '
                         'mount(() => <Text>{import.meta.url + "|" + sibling}</Text>);')
        archive = root / "app.nshbc"

        def verify(mode, path, base, *args):
            expected = f"{base}/App.tsx|{base}/sub/logo.png"
            subprocess.run([binary, "--headless", mode, path, *args, "--expect-text", expected],
                           check=True, timeout=30)

        verify("--tsx", entry, app.as_uri())
        subprocess.run([binary, "--compile", entry, "-o", archive], check=True, timeout=30)
        assert bytes(str(app), "utf8") not in archive.read_bytes()
        entry.unlink()
        helper.unlink()
        verify("--bytecode", archive, "asset:")
        verify("--bytecode", archive, root.as_uri(), "--plugin-dir", root)


def check_base_module(binary):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        entry = root / "App.tsx"
        archive = root / "app.nshbc"
        entry.write_text(r"""
import {mount, nativeModule, Text} from "nsh";
import * as base from "nsh/base";
import {Button} from "nsh/base";
if (base !== nativeModule("nsh/base") || base.Button !== Button) throw Error("duplicate base");
if (!Button.toString().includes("[native code]")) throw Error("framework source retained");
let trace = "";
try { new base.RichEditorSession({content:"abc", format:"invalid"}); }
catch (e) { trace = e.stack; }
if (!/nsh\/base:\d+:\d+/.test(trace)) throw Error("missing base locations " + trace);
mount(() => <Text>linked</Text>);
""")
        subprocess.run([binary, "--check-imports", entry], check=True, timeout=30)
        subprocess.run([binary, "--compile", entry, "-o", archive], check=True, timeout=30)
        for mode, path in [("--tsx", entry), ("--bytecode", archive)]:
            subprocess.run([binary, "--headless", mode, path, "--expect-text", "linked"], check=True, timeout=30)
        entry.write_text('import {MissingBaseExport} from "nsh/base";')
        result = subprocess.run([binary, "--check-imports", entry], capture_output=True, text=True, timeout=30)
        if result.returncode == 0 or "missing export 'MissingBaseExport' from 'nsh/base'" not in result.stderr:
            raise AssertionError(result.stderr)


if __name__ == "__main__":
    binary = Path(__file__).resolve().parents[1] / "zig-out/bin/mini-nsh-zig"
    check_base_module(binary)
    check_application_grants(binary)
    check_link_claims(binary)
    check_locales(binary)
    check_app_info(binary)
    check_module_urls(binary)
    check_invalid_fonts(binary)
