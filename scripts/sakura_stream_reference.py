"""Replay Sakura's unchanged Kikyo client against the same peer in both headless engines."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from sakura_acceptance import REPO, StreamGateway, local_gateway
from upstream_cases import sha256

APP = """
import { mount, signal, Text } from "nsh";
import { streamChatCompletion } from "./kikyo";
const status = signal("running");
mount(() => <Text>{status()}</Text>);
async function run() {
  const results: string[] = [];
  for (const prompt of ["Start", "Pause", "Continue", "Break", "Retry"]) {
    const controller = new AbortController();
    let received = "";
    try {
      const answer = await streamChatCompletion({
        baseUrl: "http://127.0.0.1:__PORT__", model: "local-test",
        messages: [{role: "user", content: prompt}], signal: controller.signal,
        onContentDelta(delta) {
          received += delta;
          if (prompt === "Pause") controller.abort();
        }
      });
      if (answer.content !== received || answer.metrics.completionTokens !== 5 ||
          answer.metrics.route !== "local-gateway") throw new Error("unexpected result");
      results.push(answer.content);
    } catch (err) {
      if (prompt === "Pause" && controller.signal.aborted && received === "Partial 桜" &&
          (err as Error).name === "AbortError") {
        results.push("stopped " + received);
      } else {
        results.push(received + (err instanceof Error ? err.message : String(err)));
      }
    }
  }
  status.set(results.join(" / "));
}
void run();
"""

EXPECTED = "Hello 🌸 / stopped Partial 桜 / Resumed 🌸 / Temporary gateway failure / Recovered 🌸"
TEST = """
import { open, test } from "nsh/test";
test("direct chat transport", async () => {
  const app = await open("./App.tsx", {platform: "macos", network: "live"});
  await app.waitFor(__EXPECTED__);
});
"""


def run(binary, source):
    print("kikyo.ts", sha256(source), flush=True)
    for mode in ("tsx", "bytecode", "nsh"):
        with tempfile.TemporaryDirectory() as tmp, local_gateway(StreamGateway) as gateway:
            root = Path(tmp).resolve()
            port = str(gateway.server_port)
            manifest = dict(name="Chat", id="com.example.chat", version="0.1.0", build=1,
                            capabilities=dict(network=dict(hosts=["127.0.0.1"])))
            (root / "nsh.json").write_text(json.dumps(manifest))
            shutil.copyfile(source, root / "kikyo.ts")
            (root / "App.tsx").write_text(APP.replace("__PORT__", port))
            print("==", mode, "==", flush=True)
            if mode == "nsh":
                (root / "Chat.test.tsx").write_text(TEST.replace("__EXPECTED__", json.dumps(EXPECTED, ensure_ascii=False)))
                # No --target. The standard headless runner needs no app extensions.
                command = ["nsh", "test", "Chat.test.tsx"]
            else:
                entry = "App.tsx"
                if mode == "bytecode":
                    entry = "chat.nshbc"
                    subprocess.run([binary, "--compile", "App.tsx", "-o", entry], cwd=root, check=True, timeout=30)
                    for name in ("kikyo.ts", "App.tsx", "nsh.json"):
                        (root / name).unlink()
                command = [binary, "--headless", "--" + mode, entry, "--test-http-port", port,
                           "--await-text", "15000 " + EXPECTED]
            result = subprocess.run(command, cwd=root, timeout=60)
            prompts = [p["messages"][-1]["content"] for p in gateway.chats]
            print(prompts, "disconnected", gateway.stopped.is_set(), flush=True)
            result.check_returncode()
            assert prompts == ["Start", "Pause", "Continue", "Break", "Retry"] and gateway.stopped.is_set()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sakura", type=Path, default=REPO.parent / "sakura")
    parser.add_argument("--bin", type=Path, default=REPO / "zig-out/bin/mini-nsh-zig")
    args = parser.parse_args()
    subprocess.run(["nsh", "--version"], check=True)
    run(args.bin.resolve(strict=True), args.sakura / "src/services/kikyo.ts")
