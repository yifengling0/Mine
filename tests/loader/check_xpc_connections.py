#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise Mine's C XPC through independently launched Mach-O processes."""

from hashlib import sha256
import os
from pathlib import Path
import plistlib
import select
import shutil
import signal
import socket
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory


SOURCE = Path(__file__).with_name("guest") / "xpc_connections.c"
ROOT = SOURCE.parents[3]


def build(clang, linker, runtime, build_dir, arch, temporary):
    resource = Path(subprocess.check_output([clang, "-print-resource-dir"], text=True).strip()) / "include"
    dispatch = build_dir / ("dispatch-source" if arch == "x86_64" else "arm64-objects/dispatch-source-objc")
    objects = build_dir / ("guest-objects" if arch == "x86_64" else "arm64-objects")
    obj = temporary / f"{arch}.o"
    image = temporary / arch
    subprocess.run([clang, "-target", f"{arch}-apple-macos11.0", "-nostdinc",
                    "-isystem", ROOT / "sdk/include", "-isystem", dispatch, "-isystem", resource,
                    "-fblocks", "-O1", "-c", SOURCE, "-o", obj], check=True)
    subprocess.run([linker, "-arch", arch, "-platform_version", "macos", "11.0", "15.6",
                    "-no_fixup_chains", "-Z", "-syslibroot", runtime, "-L", objects,
                    obj, runtime / "usr/lib/libSystem.B.dylib", "-o", image], check=True)
    return image


def read_ready(process, prefix):
    if not select.select([process.stdout], [], [], 15)[0]:
        raise RuntimeError(f"{process.args[-2]} did not send {prefix!r}")
    received = process.stdout.readline().strip()
    if not received.startswith(prefix):
        raise RuntimeError(f"expected {prefix!r}, received {received!r}, exit {process.poll()!r}")
    return received


def malformed_packet(namespace, service):
    # Probe the same private server registration as the guest client, then
    # send a truncated dictionary value. Other clients must still work.
    record = namespace / f"mine-xpc-{os.geteuid()}" / sha256(service.encode()).hexdigest()
    endpoint = record.read_bytes()
    length, = struct.unpack_from("=I", endpoint)
    address = endpoint[4:4 + length]
    with socket.socket(socket.AF_UNIX) as connection:
        connection.settimeout(8)
        connection.connect(address)
        payload = b"MIX\x01" + b"\x00" * 12 + b"\x0b\x00\x00\x00\x01"
        connection.sendall(struct.pack(">I", len(payload)) + payload)
        if connection.recv(1):
            raise RuntimeError("malformed XPC payload was not rejected")

def bundled_fixture(area, image, identifier):
    app = area / f"Bundled-{image.name}.app"
    contents = app / "Contents"
    helper = contents / "XPCServices" / f"{identifier}.xpc" / "Contents"
    for root, executable, bundle_id, package in (
        (contents, image.name, f"org.mine.tests.client.{image.name}", "APPL"),
        (helper, "Service", identifier, "XPC!"),
    ):
        program = root / "MacOS" / executable
        program.parent.mkdir(parents=True)
        shutil.copy2(image, program)
        metadata = {"CFBundleExecutable": executable, "CFBundleIdentifier": bundle_id,
                    "CFBundlePackageType": package}
        if package == "XPC!":
            metadata["XPCService"] = {"ServiceType": "Application"}
        (root / "Info.plist").write_bytes(plistlib.dumps(metadata))
    return contents / "MacOS" / image.name


def run():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:6])
    build_dir = Path(sys.argv[6]) if len(sys.argv) == 7 else runtime.parent
    with TemporaryDirectory(prefix="mine-libxpc-") as temporary:
        area = Path(temporary)
        environment = dict(os.environ, XDG_RUNTIME_DIR=temporary)
        isolated = area / "isolated"
        isolated.mkdir(mode=0o700)
        x86 = build(x86_clang, linker, runtime, build_dir, "x86_64", area)
        arm = build(arm_clang, linker, runtime / "arm64", build_dir, "arm64", area)
        service = "org.mine.tests.libxpc"
        processes = []

        def command(image, mode, *extra):
            return [mine, "run", "--arch", image.name, "--runtime", runtime,
                    image, mode, service, *map(str, extra)]

        def guest(image, mode, *extra, env=environment):
            completed = subprocess.run(command(image, mode, *extra), env=env, text=True,
                                       capture_output=True, timeout=15)
            if completed.returncode:
                raise RuntimeError(f"{image.name} {mode}: exit {completed.returncode}\n"
                                   f"{completed.stdout}{completed.stderr}")

        def start(image, mode):
            process = subprocess.Popen(command(image, mode), env=environment, text=True,
                                       stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                       stderr=subprocess.PIPE, start_new_session=True)
            processes.append(process)
            return process

        def wait(process, **kwargs):
            out, error = process.communicate(timeout=15, **kwargs)
            if process.returncode:
                raise RuntimeError(f"{process.args[-2]}: exit {process.returncode}\n{out}{error}")

        try:
            guest(x86, "absent")
            guest(arm, "absent")
            for server_image, same, translated in ((x86, x86, arm), (arm, arm, x86)):
                server = start(server_image, "server")
                pid = int(read_ready(server, "READY ").split()[-1])
                guest(translated, "duplicate")
                guest(translated, "absent", env=dict(environment, XDG_RUNTIME_DIR=str(isolated)))
                malformed_packet(area, service)
                guest(same, "client", pid)
                guest(translated, "client", pid)
                guest(translated, "cancel")
                wait(server, input="q\n")

                server = start(server_image, "server")
                pid = int(read_ready(server, "READY ").split()[-1])
                crash = start(translated, "crash")
                read_ready(crash, "SENT")
                os.kill(pid, signal.SIGKILL)
                server.communicate(timeout=15)
                if not server.returncode:
                    raise RuntimeError("killed server exited successfully")
                read_ready(crash, "INTERRUPTED")
                guest(translated, "absent")
                replacement = start(server_image, "server")
                replacement_pid = int(read_ready(replacement, "READY ").split()[-1])
                wait(crash, input=f"{replacement_pid}\n")
                wait(replacement, input="q\n")

            for image in (x86, arm):
                client = bundled_fixture(area, image, service)
                guest(client, "absent")
                guest(client, "bundle-client")
        except Exception:
            for process in processes:
                if process.poll() is None:
                    os.killpg(process.pid, signal.SIGKILL)
                out, error = process.communicate(timeout=5)
                if out or error:
                    print(process.args[-2], out, error, file=sys.stderr)
            raise
        finally:
            for process in processes:
                if process.poll() is None:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.communicate(timeout=5)
    print("C XPC passed native and translated typed messaging, reply ordering, lifecycle and service restart checks")


if __name__ == "__main__":
    run()
