"""Test the native TCP module with one temporary endpoint and an independent peer."""
import json
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
binary = repo / "zig-out/bin/mini-nsh-zig"
with socket.socket() as server, tempfile.TemporaryDirectory() as tmp:
    server.bind(("127.0.0.1", 0))
    server.listen()
    port = server.getsockname()[1]
    server.settimeout(6)
    home = Path(tmp)
    source = home / "App.tsx"
    archive = home / "socket.nshbc"
    shutil.copyfile(repo / "tests/compat/Tcp.tsx", source)
    manifest = home / "nsh.json"
    network = {"hosts":["*"]}
    config = {"capabilities":{"network":network}}
    def command(mode, src, online, isolated=False):
        return [binary, "--headless", mode, src, "--data-dir", home,
                *([] if isolated else ["--test-http-port", str(port)]),
                "--host-params", json.dumps(dict(port=port, online=online)),
                "--await-text", "5000 tcp passed" if online else "1000 denied"]
    # Workspaces without a manifest also require an explicit TCP grant.
    subprocess.run(command("--tsx", source, False), check=True, timeout=10)
    manifest.write_text(json.dumps(config))
    subprocess.run(command("--tsx", source, False), check=True, timeout=10)
    network["sockets"] = [f"127.0.0.1:{port}"]
    manifest.write_text(json.dumps(config))
    subprocess.run(command("--tsx", source, False, True), check=True, timeout=10)
    subprocess.run([binary, "--compile", source, "-o", archive], check=True)
    for mode, src in [("--tsx", source), ("--bytecode", archive)]:
        if mode == "--bytecode":
            source.unlink()
            manifest.unlink()
        with subprocess.Popen(command(mode, src, True)) as proc:
            try:
                for message in ("桜!\n".encode(), b"", b"queued\n", b"dispose\n"):
                    with server.accept()[0] as peer:
                        peer.settimeout(6)
                        with peer.makefile("rb") as stream:
                            assert stream.readline() == message, message
                            if message == b"queued\n":
                                peer.sendall(b"A")
                            elif message.startswith("桜".encode()):
                                peer.sendall(b"AB")
                                peer.shutdown(socket.SHUT_WR)
                            assert stream.read(1) == b""
                assert proc.wait(timeout=6) == 0
            finally:
                if proc.poll() is None:
                    proc.kill()
            print(mode, "TCP grants, ordering, close and VM disposal passed", flush=True)
