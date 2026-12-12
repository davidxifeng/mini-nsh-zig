"""Run the original Sakura ACP client against a temporary offline stdio peer."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

repo = Path(__file__).resolve().parents[1]
binary = Path(os.environ.get("MINI_NSH_BIN", repo / "zig-out/bin/mini-nsh-zig")).resolve()
parser = argparse.ArgumentParser()
parser.add_argument("--sakura", type=Path, default=repo.parent / "sakura")
project = parser.parse_args().sakura.resolve()
caps = json.loads((project / "nsh.json").read_text())["capabilities"]
assert "fx-agent" in caps["process"]["execute"]
assert "${dataDir}" in caps["fs"]["write"]

peer = r'''
import sys, json, os
assert sys.argv[-7:] == ["acp", "--provider", "kikyo", "--model", "fixture", "--permission-mode", "ask"]
assert os.path.basename(os.getcwd()) == "workspace"
def send(**packet):
    print(json.dumps(dict(jsonrpc="2.0", **packet), ensure_ascii=False), end="\r\n", flush=True)

for expected in ("initialize", "session/new", "session/prompt", "session/prompt"):
    request = json.loads(sys.stdin.readline())
    assert request["method"] == expected
    params = request["params"]
    if expected == "initialize":
        assert params["clientInfo"]["name"] == "sakura"
        answer = {"protocolVersion": 1}
    elif expected == "session/new":
        assert params["cwd"] == os.getcwd()
        answer = {"sessionId": "local"}
    else:
        assert params["sessionId"] == "local"
        text = params["prompt"][0]["text"]
        for piece in ("応答 ", text):
            update = dict(sessionUpdate="agent_message_chunk", content=dict(type="text", text=piece))
            send(method="session/update", params=dict(sessionId="local", update=update))
        answer = {"stopReason": "end_turn"}
    with open("trace", "a") as f:
        print(expected, file=f)
    send(id=request["id"], result=answer)
# Stay alive until client.dispose() closes input or terminates the group.
sys.stdin.read()
'''
entry = r'''
import {AcpClient} from "./acpClient";
import {Text, signal, mount} from "nsh";
import process from "process";
const label = signal("waiting");
mount(() => <Text>{label()}</Text>);
async function exercise() {
  const acp = new AcpClient();
  const cfg = {fxBinPath:"fx-agent", cwd:process.dataDir, model:"fixture", permissionMode:"ask", systemPrompt:""};
  try {
    for (const prompt of ["さくら", "second\nline"]) {
      const id = await acp.ensureSession(cfg);
      let message = "";
      const result = await acp.prompt(id, prompt, {onMessageDelta: part => {message += part;}});
      if (id !== "local" || message !== "応答 " + prompt || result.stopReason !== "end_turn")
        throw Error("ACP stream " + message);
    }
  } finally { acp.dispose(); }
}
exercise().then(() => label.set("ACP passed"), e => { console.log(String(e), e.stack); label.set("failed"); });
'''

with TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    src = root / "src"
    src.mkdir()
    # No other app grants, system search directories or user configuration.
    grants = {"process": {"execute": ["fx-agent"]}, "fs": {"write": ["${dataDir}"]}}
    (src / "nsh.json").write_text(json.dumps(dict(capabilities=grants)))
    for name in ("acpClient.ts", "fxConfig.ts", "kikyo.ts"):
        shutil.copyfile(project / "src/services" / name, src / name)
    fx = root / "fx-agent"
    fx.write_text(f"#!{sys.executable}\n" + peer)
    fx.chmod(0o700)
    source = src / "App.tsx"
    source.write_text(entry)
    archive = root / "app.nshbc"
    subprocess.run([binary, "--compile", source, "-o", archive], check=True, timeout=20)
    for mode, path in (("--tsx", source), ("--bytecode", archive)):
        data = root / mode / "workspace"
        data.mkdir(parents=True)
        env = dict(os.environ, PATH=str(root), HOME=str(root))
        subprocess.run([binary, "--headless", mode, path, "--test-process", "fx-agent",
                        "--data-dir", data, "--await-native", "5000", "--expect-text", "ACP passed"],
                       env=env, check=True, timeout=15)
        assert (data / "trace").read_text().splitlines() == [
            "initialize", "session/new", "session/prompt", "session/prompt"]
        if mode == "--tsx":
            shutil.rmtree(src)
