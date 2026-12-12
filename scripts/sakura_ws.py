"""Run the original Sakura ASR, duplex brain and TTS clients with synthetic PCM."""
import argparse
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading

from ws_checks import Peer, repo
from http_checks import binary


class Kikyo(Peer):
    def event(self, name, **payload):
        self.send(1, json.dumps({"type": name, **payload}).encode())

    def expect(self, name):
        opcode, raw = self.receive()
        assert opcode == 1, (name, opcode, raw)
        frame = json.loads(raw)
        assert frame["type"] == name, (name, frame)
        return frame

    def do_GET(self):
        self.handshake()
        if self.path == "/v1/audio/transcriptions/ws":
            request = self.expect("session.update")
            assert request["chunk_mode"] == "lsp"
            self.event("session.created")
            self.event("session.updated", session={"sample_rate": 16000, "chunk_mode": "lsp"})
            assert self.receive() == (2, b"\0\1\xff\x80" * 640)
            self.expect("input_audio_buffer.commit")
            self.event("transcript.partial", text="さ", audio_ms=40)
            self.event("transcript.delta", text="さく", delta="く", audio_ms=60)
            self.event("conversation.item.input_audio_transcription.completed",
                       transcript="さくら", audio_ms=80, segment_index=2)
            self.expect("response.cancel")
            self.expect("input_audio_buffer.clear")
        elif self.path == "/v1/duplex/ws":
            assert self.expect("session.start")["system_prompt"] == "loopback"
            assert self.expect("speech.pause")["paused"]
            self.event("session.ready", frame_hz=12.5)
            assert not self.expect("speech.pause")["paused"]
            assert self.expect("partner.delta")["text"] == "さくら"
            self.event("tick.spoken", text="桜です", frame_idx=4)
            frame = self.expect("playback.interrupted")
            assert (frame["heard_text"], frame["dropped_text"], frame["played_ms"]) == ("桜", "です", 80)
            self.expect("session.stop")
        elif self.path == "/v1/audio/speech/ws?model=libra-tts":
            self.event("session.ready", model="libra-tts")
            first = self.expect("tts.speak")
            assert first["input"] == "桜です"
            self.event("tts.start", id=first["id"])
            self.send(2, b"\1\2")
            assert self.expect("tts.cancel")["id"] == first["id"]
            second = self.expect("tts.speak")
            assert second["input"] == "再開" and second["id"] != first["id"]
            # Deliver stale bytes while a new request is already active.
            self.send(2, b"\xff\xff")
            self.event("tts.done", id=first["id"], cancelled=True)
            self.event("tts.start", id=second["id"])
            self.send(2, b"\3\4\5\6")
            self.send(2, b"\7\10")
            self.event("tts.done", id=second["id"])
            self.expect("session.stop")
        else:
            raise AssertionError(self.path)
        opcode, payload = self.receive()
        assert opcode == 8
        self.server.completed.append(self.path)
        self.send(opcode, payload)


ENTRY = """
import {host, mount, Text, signal} from "nsh";
import {KikyoAsrWsClient} from "./voiceVad";
import {DuplexBrainClient} from "./duplexBrainClient";
import {KikyoSpeechWsClient} from "./duplexTtsQueue";

const status = signal("starting");
mount(() => <Text>{status()}</Text>);
const baseUrl = String(host.params.base);
function check(ok: unknown, step: string) {
  if (!ok) throw Error(step);
}
async function run() {
  const transcript = await new Promise<string>((resolve,reject) => {
    const parts: string[] = [];
    const asr = new KikyoAsrWsClient({
      baseUrl, chunkMode:"lsp",
      onReady() {
        const audio = new Uint8Array(2562);
        for (let i=1; i<2561; i+=4) audio.set([0,1,255,128],i);
        check(asr.sendPcm16(audio.subarray(1,2561)) && asr.commit(), "audio");
      },
      onPartial(text,ms) { parts.push(text+ms); },
      onDelta(delta,text,ms) { parts.push(delta+text+ms); },
      onCompleted(text,ms,idx) {
        check(parts.join() === "さ40,くさく60" && ms === 80 && idx === 2,"transcript");
        check(asr.cancel() && asr.clear(), "asr cancel");
        asr.close();
        resolve(text);
      },
      onError:reject,
    });
    asr.connect();
  });
  const reply = await new Promise<string>((resolve,reject) => {
    const brain = new DuplexBrainClient({
      baseUrl, systemPrompt:"loopback", onError:reject,
      onReady(info) { check(info.frameHz === 12.5 && brain.isReady, "ready"); },
      onSpoken(ev) {
        check(ev.frameIdx === 4 && brain.notifyPlaybackInterrupted(ev.text[0], ev.text.slice(1), 80), "interrupt");
        brain.close();
        resolve(ev.text);
      },
    });
    brain.connect();
    check(brain.sendPartnerDelta(transcript), "queue input before ready");
  });
  const tts = new KikyoSpeechWsClient({baseUrl});
  const cancel = new AbortController();
  const chunks: string[] = [];
  await tts.synthesizeStream(reply, {voice:"demo"}, cancel.signal, pcm => {
    chunks.push(pcm.join());
    cancel.abort();
  });
  await tts.synthesizeStream("再開", {voice:"demo"}, new AbortController().signal, pcm => chunks.push(pcm.join()));
  check(chunks.join("|") === "1,2|3,4,5,6|7,8", "stale PCM " + chunks.join("|"));
  tts.close();
  status.set("speech passed");
}
run().catch(err => {console.log(String(err)); throw err;});
"""


def exercise(root, server, args):
    project = root / "voice"
    project.mkdir()
    for name in ["kikyo", "voiceVad", "voice", "nativeMacos", "duplexBrainClient", "duplexTtsQueue"]:
        shutil.copyfile(args.sakura / "src/services" / (name + ".ts"), project / (name + ".ts"))
    for name in ["nsh.json", "theme.json"]:
        shutil.copyfile(args.sakura / name, project / name)
    entry = project / "App.tsx"
    entry.write_text(ENTRY)
    app = [binary, "--native", args.plugin.resolve(strict=True)]
    archive = root / "voice.nshbc"
    subprocess.run([*app, "--compile", entry, "-o", archive], check=True, timeout=20)
    port = str(server.server_port)
    for mode, source in [("--tsx", entry), ("--bytecode", archive)]:
        server.completed = []
        subprocess.run([*app, "--headless", "--home-dir", root, "--data-dir", root,
                        mode, source, "--test-http-port", port, "--host-params",
                        json.dumps({"base": "http://127.0.0.1:" + port}),
                        "--await-text", "7000 speech passed", "--await-native", "3000",
                        "--expect-text", "speech passed"], check=True, timeout=20)
        assert len(set(server.completed)) == 3, server.completed
        if mode == "--tsx":
            shutil.rmtree(project)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("plugin", type=Path, help="sakura-native dylib")
    parser.add_argument("--sakura", type=Path, default=repo.parent / "sakura")
    with tempfile.TemporaryDirectory() as folder, ThreadingHTTPServer(("127.0.0.1", 0), Kikyo) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            exercise(Path(folder), server, parser.parse_args())
        finally:
            server.shutdown()
