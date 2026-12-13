"""Install the test GPU provider through the ordinary native entry point."""
from pathlib import Path
import subprocess


def build(directory):
    root = Path(__file__).resolve().parents[1] / "tests/native"
    output = Path(directory) / "ShaderProbe.dylib"
    subprocess.run(["clang", "-dynamiclib", "-fobjc-arc", "-framework", "AppKit",
                    root / "components/Badge.m", root / "shader_probe.c", "-o", output],
                   check=True, timeout=30)
    return output
