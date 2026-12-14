"""Run macOS diagnostic tools only in the process being tested."""
from pathlib import Path
import re
import subprocess


def configure(env, tsan):
    runtime = None
    if tsan:
        name = "ThreadSanitizer"
        marker = "Running under ThreadSanitizer"
        # Zig 0.17.1's runtime misses dispatch_group_async/wait synchronization.
        # Use the GCD-aware runtime only in the instrumented child and check
        # dyld's actual choice, even if the executable has its own rpath.
        library = "libclang_rt.tsan_osx_dynamic.dylib"
        path = subprocess.check_output(["xcrun", "clang", "--print-file-name=" + library], text=True).strip()
        runtime = Path(path).resolve(strict=True)
        env.update(DYLD_LIBRARY_PATH=str(runtime.parent), DYLD_PRINT_LIBRARIES="1",
                   TSAN_OPTIONS="verbosity=1:halt_on_error=1")
    else:
        name = "Main Thread Checker"
        marker = r"Swizzled [1-9]\d* methods"
        developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
        checker = (developer / "usr/lib/libMainThreadChecker.dylib").resolve(strict=True)
        env.update(DYLD_INSERT_LIBRARIES=str(checker), MTC_VERBOSE="1")

    def verify(trace):
        if "Main Thread Checker:" in trace or "WARNING: ThreadSanitizer" in trace:
            raise RuntimeError(trace)
        if tsan and str(runtime) not in trace:
            raise RuntimeError("Xcode's GCD-aware ThreadSanitizer runtime was not loaded")
        if not re.search(marker, trace):
            raise RuntimeError(f"Could not confirm that {name} was loaded")
        return name

    return verify
