#!/usr/bin/env python3
"""Exercise real signal delivery and Darwin machine context in Mach-O guests."""

import ctypes
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile


def send_queued_signal(command, env):
    class Value(ctypes.Union):
        _fields_ = [("integer", ctypes.c_int), ("pointer", ctypes.c_void_p)]

    with subprocess.Popen([*command, str(os.getpid())], env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, text=True, start_new_session=True) as child:
        try:
            assert select.select([child.stdout], [], [], 5)[0], "guest did not block and announce its signal"
            ready = child.stdout.readline().split()
            assert len(ready) == 2 and ready[0] == "signal-ready", ready
            send = ctypes.CDLL(None, use_errno=True).sigqueue
            send.argtypes = (ctypes.c_int, ctypes.c_int, Value)
            assert send(int(ready[1]), signal.SIGUSR1, Value(integer=20261127)) == 0, ctypes.get_errno()
            stdout, stderr = child.communicate(timeout=8)
            assert child.returncode == 0 and stdout.startswith("signal-context:"), (child.returncode, stdout, stderr)
        finally:
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGKILL)
                child.wait()


def build_probe(cpu, clang, linker, sdk, prefix, source, image):
    obj = image.with_suffix(".o")
    clang_headers = Path(subprocess.check_output([clang, "-print-resource-dir"], text=True).strip()) / "include"
    subprocess.run([clang, "-target", f"{cpu}-apple-macos11.0", "-nostdinc", "-isystem", sdk,
                    "-isystem", clang_headers,
                    "-O2", "-fno-stack-protector", "-c", source, "-o", obj], check=True, timeout=20)
    subprocess.run([linker, "-arch", cpu, "-platform_version", "macos", "11.0", "15.6",
                    "-no_fixup_chains", "-Z", "-syslibroot", prefix, obj,
                    prefix / "usr/lib/libSystem.B.dylib", "-o", image], check=True, timeout=20)


def main():
    mine, runtime, clang_x86, clang_arm, linker = map(Path, sys.argv[1:])
    sdk = Path(__file__).resolve().parents[2] / "sdk" / "include"
    source = Path(__file__).with_name("guest") / "signal_context.c"
    configurations = (("x86_64", clang_x86, runtime), ("arm64", clang_arm, runtime / "arm64"))
    with tempfile.TemporaryDirectory(prefix="mine-signal-context-") as temporary:
        directory = Path(temporary)
        for cpu, clang, prefix in configurations:
            image = directory / cpu
            build_probe(cpu, clang, linker, sdk, prefix, source, image)
            if cpu == "arm64":
                coroutine = directory / "ucontext"
                build_probe(cpu, clang, linker, sdk, prefix, source.with_name("arm64_ucontext.c"), coroutine)
            for jit in (("0", "1") if cpu == "arm64" else ("native",)):
                env = dict(os.environ, MINE_ARM64_JIT=jit)
                command = [mine, "run", "--arch", cpu, "--runtime", runtime, image]
                run = subprocess.run(command, env=env, capture_output=True, text=True, timeout=12)
                assert run.returncode == 0 and run.stdout.startswith("signal-context:"), (cpu, jit, run)
                print(f"{cpu} {jit}: {run.stdout.strip()}")
                send_queued_signal(command, env)
                print(f"{cpu} {jit}: external sigqueue sender and payload passed")
                if cpu == "arm64":
                    subprocess.run([*command[:-1], coroutine], env=env, check=True, timeout=10)
                    send_queued_signal([*command, "suspend"], env)
                    print(f"{cpu} {jit}: sigsuspend temporary mask and modified return context passed")


if __name__ == "__main__":
    main()
