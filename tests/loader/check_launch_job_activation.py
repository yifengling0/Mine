#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise per-user ServiceManagement demand activation across guest architectures."""

from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time

from check_nsxpc_mach_service import build


def exited(pid):
    try:
        return Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[0] == "Z"
    except FileNotFoundError:
        return True


def wait_for(predicate):
    deadline = time.monotonic() + 8
    while not predicate() and time.monotonic() < deadline:
        time.sleep(0.02)
    assert predicate()


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory(prefix="mine-launch-jobs-") as temporary:
        work = Path(temporary)
        architecture = ("x86_64", "arm64")
        runtime_dirs = (runtime, runtime / "arm64")
        probes = [build(clang, linker, guest_runtime, arch, work, "launch_job_activation.m",
                        ("ServiceManagement", "CoreFoundation"))
                  for clang, guest_runtime, arch in zip((x86_clang, arm_clang), runtime_dirs, architecture)]
        native = work / "native-unsupported"
        shutil.copyfile(sys.executable, native)
        native.chmod(0o700)
        session = work / "session"
        foreign = work / "foreign"
        for path in (session, foreign):
            path.mkdir(mode=0o700)
        env = dict(os.environ, XDG_RUNTIME_DIR=str(session), MINE_PROBE_JOB_VALUE="client")
        env.pop("MINE_NSXPC_JOB_SERVICE", None)
        env.pop("MINE_NSXPC_JOB_LABEL", None)

        def call(probe, mode, service, *args, environment=env):
            output = subprocess.DEVNULL if mode == "eager" else subprocess.PIPE
            result = subprocess.run([mine, "run", "--arch", probe.name, "--runtime", runtime,
                                     probe, mode, service, *map(str, args)], env=environment,
                                    timeout=18, text=True, stdout=output, stderr=output)
            if result.returncode:
                raise RuntimeError(f"{probe.name} {mode}: {result.returncode}\n{result.stdout}{result.stderr}")
            return (result.stdout or "").strip()

        for index, helper in enumerate(probes):
            submitter, other = probes[1 - index], helper
            service = f"org.mine.tests.activation.{index}"
            label = f"org.mine.tests.job.{index}"
            ledger = work / f"starts-{index}"
            arguments = (label, helper, ledger, work)
            call(other, "catalog", service, label, -1)
            call(submitter, "system", service, *arguments)
            call(submitter, "unsupported", service, label, native, ledger, work)
            call(submitter, "submit", service, *arguments)
            try:
                assert not ledger.exists(), "submission eagerly spawned a demand job"
                call(other, "catalog", service, label, 0)
                call(other, "catalog", service, label, -1, environment=dict(env, XDG_RUNTIME_DIR=str(foreign)))
                call(other, "duplicate", service, label + ".other", helper, ledger, work)
                call(other, "reserved", service)
                call(other, "reserved", service, environment=dict(env,
                     MINE_NSXPC_JOB_SERVICE=service, MINE_NSXPC_JOB_LABEL=label))
                call(other, "privileged", service)
                call(other, "absent", service, environment=dict(env, XDG_RUNTIME_DIR=str(foreign)))
                assert not ledger.exists(), "a denied lookup spawned the service"
                with ThreadPoolExecutor(max_workers=4) as clients:
                    pids = list(clients.map(lambda i: int(call(probes[i % 2], "client", service).split()[1]), range(4)))
                assert len(set(pids)) == 1 and ledger.read_text().splitlines() == [str(pids[0])], pids
                call(submitter, "catalog", service, label, pids[0])
                assert int(call(submitter, "client", service).split()[1]) == pids[0], "service died with its first client"
                os.kill(pids[0], signal.SIGKILL)
                wait_for(lambda: exited(pids[0]))
                restarted = int(call(other, "client", service).split()[1])
                assert restarted != pids[0] and ledger.read_text().splitlines() == [str(pids[0]), str(restarted)]
                call(other, "catalog", service, label, restarted)
            finally:
                call(other, "remove", service, label)
            assert exited(restarted), "wait-for-removal returned before the helper died"
            call(submitter, "catalog", service, label, -1)
            call(submitter, "absent", service)
            assert len(ledger.read_text().splitlines()) == 2, "a removed job restarted"

        eager_ledger = work / "eager"
        call(probes[0], "eager", "unused", "org.mine.tests.eager", probes[1], eager_ledger, work)
        try:
            wait_for(lambda: eager_ledger.exists() and eager_ledger.stat().st_size > 0)
            eager_pid = int(eager_ledger.read_text())
            call(probes[1], "catalog", "unused", "org.mine.tests.eager", eager_pid)
        finally:
            call(probes[1], "remove", "unused", "org.mine.tests.eager")
        assert exited(eager_pid)
    print("Demand-start registration, catalog reads, launch contention, crash restart and removal passed for both architectures.")


if __name__ == "__main__":
    main()
