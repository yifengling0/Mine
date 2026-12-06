#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare guest host imports with HarmonyOS resolver registrations and fallbacks."""

import argparse
import re
import subprocess
import sys
from pathlib import Path


def collect_runtime_imports(runtime_root: Path, nm_path: str) -> dict[str, list[str]]:
    imports: dict[str, list[str]] = {}
    seen_inodes: set[tuple[int, int]] = set()
    for p in sorted(runtime_root.rglob("*")):
        if not p.is_file() or p.is_symlink():
            continue
        st = p.stat()
        key = (st.st_dev, st.st_ino)
        if key in seen_inodes:
            continue
        seen_inodes.add(key)
        with open(p, "rb") as f:
            magic = f.read(4)
        if magic not in (b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xca\xfe\xba\xbe"):
            continue
        out = subprocess.run([nm_path, "-u", str(p)], capture_output=True, text=True, check=True)
        rel = p.relative_to(runtime_root).as_posix()
        for line in out.stdout.splitlines():
            tok = line.strip().split()[-1] if line.strip() else ""
            if tok.startswith("_mine_host_"):
                imports.setdefault(tok, []).append(rel)
    return imports


def extract_symbol_table_file(path: Path, entry_prefix: str = "_mine_host_") -> set[str]:
    if not path.exists():
        return set()
    txt = path.read_text(errors="ignore")
    out: set[str] = set()
    out |= set(re.findall(r'"(_mine_host_[a-zA-Z0-9_]+)"', txt))
    for m in re.finditer(r'\bENTRY\(\s*([a-zA-Z0-9_]+)\s*,', txt):
        out.add(entry_prefix + m.group(1))
    for m in re.finditer(r'\bCALL\(\s*([a-zA-Z0-9_]+)\s*\)', txt):
        out.add(entry_prefix + m.group(1))
    for m in re.finditer(r'\bLOCALE\(\s*"([a-zA-Z0-9_]+)"', txt):
        out.add("_mine_host_" + m.group(1))
    for m in re.finditer(r'\bCONVERSION\(\s*([a-zA-Z0-9_]+)\s*\)', txt):
        out.add("_mine_host_" + m.group(1))
    for m in re.finditer(r'\bSIGNAL\(\s*([a-zA-Z0-9_]+)\s*\)', txt):
        out.add("_mine_host_signal_" + m.group(1))
    for m in re.finditer(r'\bBACKEND\(\s*([a-zA-Z0-9_]+)\s*\)', txt):
        out.add("_mine_host_dispatch_" + m.group(1))
    for m in re.finditer(r'\bDATA\(\s*([a-zA-Z0-9_]+)\s*,', txt):
        out.add(entry_prefix + m.group(1))
    return out


def collect_ohos_exports(repo: Path) -> set[str]:
    ohos_dir = repo / "src/platform/ohos"
    cmake = (repo / "harmony/entry/src/main/cpp/CMakeLists.txt").read_text(errors="ignore")
    native_imports = (ohos_dir / "native_imports.cpp").read_text(errors="ignore")
    native_files = (ohos_dir / "native_files.cpp").read_text(errors="ignore")
    native_threads = (ohos_dir / "native_threads.cpp").read_text(errors="ignore")
    native_sound = (ohos_dir / "native_sound.cpp").read_text(errors="ignore")
    native_metal = (ohos_dir / "native_metal.cpp").read_text(errors="ignore")
    native_js = (ohos_dir / "native_javascript.cpp").read_text(errors="ignore")

    resolved: set[str] = set()

    # 1. Exact direct matches in native_imports.cpp, native_threads.cpp, native_crypto_trust.cpp, native_compat.cpp
    native_crypto = (ohos_dir / "native_crypto_trust.cpp").read_text(errors="ignore") if (ohos_dir / "native_crypto_trust.cpp").exists() else ""
    native_compat = (ohos_dir / "native_compat.cpp").read_text(errors="ignore") if (ohos_dir / "native_compat.cpp").exists() else ""
    for txt in (native_imports, native_threads, native_crypto, native_compat):
        resolved |= set(re.findall(r'"(_mine_host_[a-zA-Z0-9_]+)"', txt))
    for m in re.finditer(r'\{"([a-zA-Z0-9_]+)",', native_compat):
        resolved.add("_mine_host_arm64_" + m.group(1))

    # 2. Direct prefix dispatchers
    for m in re.finditer(r'\{"([A-Za-z0-9_]+)",', native_js):
        resolved.add("_mine_host_jsc_" + m.group(1))
    # Metal backend exports via dlsym from libmine_metal_ohos.so
    metal_so = repo / ".cache/metal-ohos/lib/libmine_metal_ohos.so"
    if metal_so.exists():
        mout = subprocess.run(["llvm-nm", "-D", "--defined-only", str(metal_so)], capture_output=True, text=True)
        for line in mout.stdout.splitlines():
            tok = line.strip().split()[-1] if line.strip() else ""
            if tok.startswith("mine_host_metal_"):
                resolved.add("_" + tok)
    for m in re.finditer(r'"(_mine_host_metal_[A-Za-z0-9_]+)"', native_metal):
        resolved.add(m.group(1))

    # Font symbols from fonts.cpp + font_data.inc
    for fp in (repo / "src/platform/fonts.cpp", repo / "src/platform/font_data.inc"):
        for s in extract_symbol_table_file(fp, "_mine_host_font_"):
            if s.startswith("_mine_host_font_"):
                resolved.add("_mine_host_arm64_" + s.removeprefix("_mine_host_"))

    # Wayland window_symbol -> both _mine_host_window_* and _mine_host_arm64_window_*
    for s in extract_symbol_table_file(repo / "src/platform/wayland.cpp", "_mine_host_window_"):
        if s.startswith("_mine_host_window_"):
            resolved.add(s)
            resolved.add("_mine_host_arm64_" + s.removeprefix("_mine_host_"))

    # UI GPU bridge -> _mine_host_arm64_ui_gpu_*
    for s in extract_symbol_table_file(repo / "src/platform/ui_gpu_bridge.cpp", "_mine_host_ui_gpu_"):
        if s.startswith("_mine_host_ui_gpu_"):
            resolved.add("_mine_host_arm64_" + s.removeprefix("_mine_host_"))

    # OpenGL -> both direct and _arm64_
    for s in extract_symbol_table_file(repo / "src/platform/opengl.cpp", "_mine_host_"):
        if s.startswith("_mine_host_cgl_") or s.startswith("_mine_host_gl_") or s == "_mine_host_glu_proc":
            resolved.add(s)
            resolved.add("_mine_host_arm64_" + s.removeprefix("_mine_host_"))

    # fsevents -> direct
    for s in extract_symbol_table_file(repo / "src/bridge/dispatch_resource.cpp", "_mine_host_"):
        if s.startswith("_mine_host_fsevents_"):
            resolved.add(s)
        if s.startswith("_mine_host_dispatch_resource_"):
            resolved.add("_mine_host_arm64_" + s.removeprefix("_mine_host_"))

    # 3. _mine_host_arm64_<suffix> explicit exports table in native_imports.cpp
    for m in re.finditer(r'\{"([a-zA-Z0-9_]+)",', native_imports):
        resolved.add("_mine_host_arm64_" + m.group(1))
    for m in re.finditer(r'suffix == "([a-zA-Z0-9_]+)"', native_imports):
        resolved.add("_mine_host_arm64_" + m.group(1))

    # 4. native_files.cpp -> _mine_host_arm64_<name>
    for m in re.finditer(r'if \(name == "([a-zA-Z0-9_]+)"\)', native_files):
        resolved.add("_mine_host_arm64_" + m.group(1))

    # 5. native_sound.cpp -> _mine_host_arm64_sound_<name>
    for m in re.finditer(r'\{"([a-zA-Z0-9_]+)",', native_sound):
        resolved.add("_mine_host_arm64_sound_" + m.group(1))
    for m in re.finditer(r'if \(name == "([a-zA-Z0-9_]+)"\)', native_sound):
        resolved.add("_mine_host_arm64_sound_" + m.group(1))

    # 6. All *_symbol tables compiled into libmine_ohos_host.so
    dispatched = [
        ("src/bridge/network_state.cpp", "_mine_host_"),
        ("src/platform/distributed.cpp", "_mine_host_"),
        ("src/platform/pasteboard.cpp", "_mine_host_"),
        ("src/platform/fonts.cpp", "_mine_host_"),
        ("src/bridge/kqueue.cpp", "_mine_host_"),
        ("src/bridge/vm.cpp", "_mine_host_"),
        ("src/bridge/characters.cpp", "_mine_host_"),
        ("src/bridge/locale.cpp", "_mine_host_"),
        ("src/bridge/multibyte.cpp", "_mine_host_"),
        ("src/bridge/calendar.cpp", "_mine_host_"),
        ("src/bridge/streams.cpp", "_mine_host_"),
        ("src/bridge/dispatch_backend.cpp", "_mine_host_"),
        ("src/platform/iokit.cpp", "_mine_host_"),
        ("src/bridge/signals.cpp", "_mine_host_"),
        ("src/bridge/sockets.cpp", "_mine_host_"),
        ("src/platform/http.cpp", "_mine_host_"),
        ("src/bridge/ipc.cpp", "_mine_host_"),
    ]
    for rel, pfx in dispatched:
        for s in extract_symbol_table_file(repo / rel, pfx):
            resolved.add("_mine_host_arm64_" + s.removeprefix("_mine_host_"))

    # Note: native_image.cpp also intercepts some symbols (e.g. unwind_sections / dyld)
    native_image = (ohos_dir / "native_image.cpp").read_text(errors="ignore")
    resolved |= set(re.findall(r'"(_mine_host_[a-zA-Z0-9_]+)"', native_image))

    # XAR has a conditional native build. Compatibility branches recognize
    # its names even when there is no staged engine in the default prefix.
    resolved = {name for name in resolved if not name.startswith("_mine_host_xar_")}
    xar_prefix = repo / ".cache/xar-ohos"
    if all((xar_prefix / leaf).is_file() for leaf in
           ("include/xar.h", "lib/libxar.a", "lib/libxml2.a", "lib/libbz2.a", "lib/liblzma.a")) and (
               repo / ".cache/openssl-ohos/lib/libcrypto.a").is_file():
        xar_bridge = (repo / "src/platform/xar.cpp").read_text(encoding="utf-8")
        resolved.update("_mine_host_" + symbol for symbol in
                        re.findall(r"\bXAR_BRIDGE\((xar_\w+),", xar_bridge))

    return resolved


def inspect_ohos_host(repo: Path, imports: set[str]) -> dict[str, str]:
    resolved = collect_ohos_exports(repo)
    compat = (repo / "src/platform/ohos/native_compat.cpp").read_text(encoding="utf-8")
    full_prefixes = re.findall(r'name\.starts_with\("(_mine_host_[a-zA-Z0-9_]+)"\)', compat)
    arm64 = "_mine_host_arm64_"
    suffix_prefixes = re.findall(r'suffix\.starts_with\("([a-zA-Z0-9_]+)"\)', compat)
    fallback_prefixes = (*full_prefixes, *(arm64 + prefix for prefix in suffix_prefixes))
    explicit_fallbacks = {
        arm64 + name for name in re.findall(r'\{"(\w+)",\s*uintptr_t\(&return\w+\)\}', compat)
    }
    results = {}
    for name in sorted(imports):
        if name in explicit_fallbacks:
            results[name] = "explicit_fallback"
        elif name in resolved:
            results[name] = "registered"
        elif name.startswith(fallback_prefixes):
            results[name] = "family_fallback"
        else:
            results[name] = "unrecognized"
    return results


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", type=Path, required=True)
    ap.add_argument("--runtime", type=Path, required=True)
    ap.add_argument("--nm", default="llvm-nm")
    ap.add_argument("--output", type=Path, default=None)
    args = ap.parse_args()

    imports = collect_runtime_imports(args.runtime, args.nm)
    statuses = inspect_ohos_host(args.repo, set(imports))
    missing = [name for name, state in statuses.items() if state == "unrecognized"]
    registered = sum(state == "registered" for state in statuses.values())
    explicit = sum(state == "explicit_fallback" for state in statuses.values())
    family = sum(state == "family_fallback" for state in statuses.values())

    lines = [
        f"ARM64 runtime unique _mine_host_* imports: {len(imports)}",
        f"Named registrations: {registered}",
        f"Explicit fallback registrations: {explicit}",
        f"Family fallback candidates: {family}",
        f"No resolver match in source audit: {len(missing)}",
    ]
    for description, status in (("Missing", "unrecognized"), ("Explicit fallbacks", "explicit_fallback"),
                                ("Family fallback candidates", "family_fallback")):
        lines.append(f"\n=== {description.upper()} GROUPED BY FRAMEWORK ===")
        by_fw: dict[str, list[str]] = {}
        for symbol, state in statuses.items():
            if state == status:
                by_fw.setdefault(imports[symbol][0], []).append(symbol)
        for framework, symbols in sorted(by_fw.items()):
            lines.append(f"\n[{framework}] ({len(symbols)})")
            lines.extend(f"  - {symbol}" for symbol in symbols)

    report = "\n".join(lines) + "\n"
    if args.output:
        args.output.write_text(report, encoding="utf-8")
        print(f"Wrote {args.output}: total={len(imports)}, registered={registered}, "
              f"fallbacks={explicit + family}, unrecognized={len(missing)}")
    else:
        print(report)
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
