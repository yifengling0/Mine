#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Drive the DNS-SD NAT probe through a simulated gateway on localhost."""
import argparse
import json
from pathlib import Path
import socket
import struct
import subprocess
from time import monotonic


def build_probe(root, build, linker, arch, scratch):
    arm = arch == "arm64"
    objects = build / ("arm64-objects" if arm else "guest-objects")
    record = objects / ("dnssd.c.o.inputs.json" if arm else "system-dnssd.o.inputs.json")
    command = json.loads(record.read_text(encoding="utf-8"))["identity"][1][:-3]
    nat = scratch / "dnssd_nat.o"
    probe = scratch / "dnssd_nat_probe.o"
    program = scratch / "dnssd_nat"
    subprocess.run([*command, "-DMINE_TEST_NAT_LOOPBACK", root / "src/system/dnssd_nat.c", "-o", nat],
                   check=True)
    subprocess.run([*command, root / "tests/loader/guest/dnssd_nat.c", "-o", probe], check=True)
    runtime = build / "runtime"
    rootfs = runtime / "arm64" if arm else runtime
    subprocess.run([linker, "-arch", arch, "-platform_version", "macos", "15.0", "15.0",
                    "-no_fixup_chains", "-syslibroot", rootfs, "-e", "_main", probe, nat,
                    rootfs / "usr/lib/libSystem.B.dylib", "-o", program], check=True)
    return program


def check(mine, runtime, arch, program):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as gateway:
        gateway.bind(("127.0.0.1", 5351))
        gateway.settimeout(0.2)
        with subprocess.Popen(
            [mine, "run", "--runtime", runtime, "--arch", arch, program],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True
        ) as probe:
            removals = set()
            requested = set()
            renewals = set()
            deadline = monotonic() + 12
            try:
                while monotonic() < deadline:
                    try:
                        packet, sender = gateway.recvfrom(64)
                    except TimeoutError:
                        if probe.poll() is not None:
                            break
                        continue
                    opcode = packet[1]
                    head = struct.pack("!BBHI", 0, 128 | opcode, 0, 42)
                    if opcode == 0:
                        assert packet == b"\x00\x00"
                        gateway.sendto(b"\x00\x80\x00", sender)
                        gateway.sendto(head + socket.inet_aton("100.64.0.2"), sender)
                        continue
                    assert opcode in (1, 2)
                    _, _, _, private, public, lifetime = struct.unpack("!BBHHHI", packet)
                    assert private == 4567
                    port = 4568 + opcode
                    if lifetime:
                        assert lifetime == 12 and public in (4568, port)
                        (requested if public == 4568 else renewals).add(opcode)
                        gateway.sendto(head + struct.pack("!HHI", private, port, 2), sender)
                    else:
                        assert public == 0
                        removals.add(opcode)
                    if removals == {1, 2}:
                        break
                output, errors = probe.communicate(timeout=3)
                assert probe.returncode == 0, (output, errors)
                assert requested == {1, 2} and 1 in renewals and removals == {1, 2}, (
                    requested, renewals, removals
                )
                print(f"{arch} {output.strip()}")
            finally:
                if probe.poll() is None:
                    probe.kill()
                    probe.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mine", type=Path, required=True)
    parser.add_argument("--build", type=Path, required=True)
    parser.add_argument("--linker", type=Path, required=True)
    parser.add_argument("--arch", choices=("arm64", "x86_64"), required=True)
    options = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    scratch = options.build / "compat-abi-probes" / f"dnssd-nat-{options.arch}"
    scratch.mkdir(parents=True, exist_ok=True)
    program = build_probe(root, options.build, options.linker, options.arch, scratch)
    check(options.mine, options.build / "runtime", options.arch, program)
