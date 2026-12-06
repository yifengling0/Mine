#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build Mine's ARM64 user-mode libraries with a local Mach-O cross compiler."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

from build_curl import prepare_curl_inputs
from build_frameworks import PRIVATE_FRAMEWORKS
from build_guest import build_cached_object, configure_cxx_headers, guest_compiler_identity
from build_guest import prepare_expat, stage_readpassphrase
from build_guest_veclib import compile_veclib
from build_sysvipc import prepare_sysvipc, SYSVIPC_INSTALL_NAME, SYSVIPC_LINK_OPTIONS
from fetch_sources import apply_patches
from guest_versions import ARM64_DEPLOYMENT_TARGET, SDK_VERSION
from prepare_dispatch import prepare_dispatch
from prepare_libxml2 import prepare_libxml2
from prepare_objc import prepare_objc, rewrite_initializer_sections
from prepare_vision_detector import recipe_for as vision_recipe_for, stage_detector


LIBSYSTEM = "/usr/lib/libSystem.B.dylib"
ICONV = "/usr/lib/libiconv.2.dylib"
DISPATCH_HOST_CALLS = (
    "mach_recv_validate", "mach_recv_open", "mach_recv_close", "mach_send_open", "mach_send_close",
    "proc_open", "proc_close", "resource_open", "resource_read", "resource_close",
)

# The ARM64 framework slice. `frameworks_for()` walks the shared FRAMEWORKS
# dependencies and REEXPORTS. Linking is strict so an incomplete closure
# fails at build time.
ARM64_FRAMEWORK_ROOTS = (
    "Cocoa",              # pulls AppKit + CoreData
    "GSS", "JavaScriptCore", "LDAP",
    "Carbon",             # Breakpad's breakpadUtilities.dylib
    "ApplicationServices", "ExceptionHandling", "Kerberos", "NetFS", "Network",
    "AudioToolbox", "AudioUnit", "CoreAudio",
    "CoreMedia", "MediaPlayer", "MediaToolbox", "VideoDecodeAcceleration", "AVFoundation", "AVKit", "AddressBook", "OpenDirectory", "Security",
    "SystemConfiguration", "CoreImage", "ServiceManagement", "LocalAuthentication", "CoreBluetooth", "IOBluetooth", "CoreMIDI", "MediaAccessibility", "SecurityInterface", "ForceFeedback", "CryptoTokenKit",
    "CoreLocation", "CoreWLAN", "ImageCaptureCore", "AuthenticationServices", "SafariServices", "Vision",
    "ScriptingBridge", "IOKit", "WebKit", "GameController", "AGL", "UserNotifications", "FinderSync",
    "GLKit", "GLUT", "MetalKit", "MetalPerformanceShaders", "MetalPerformanceShadersGraph", "MetalFX",
    "Quartz", "CoreTelephony", "Accelerate", "StoreKit",
    "DeviceCheck", "Speech", "OSLog", "ScreenCaptureKit", "BackgroundAssets",
    "EventKit", "Contacts", "MapKit", "VisionKit",
    "Hypervisor", "SpriteKit", "GameplayKit", "ModelIO",
    "MetricKit", "FileProvider", "CoreHaptics",
    "Cinematic", "CloudKit", "CoreAudioKit", "CoreMediaIO", "iTunesLibrary",
    "MLCompute", "MultipeerConnectivity", "NaturalLanguage", "OpenCL", "PDFKit",
    "PencilKit", "Photos", "QuickLookThumbnailing", "SceneKit",
    "SoundAnalysis", "UniformTypeIdentifiers",
    *sorted(PRIVATE_FRAMEWORKS),
)


def frameworks_for(roots):
    """Closure of `roots` over FRAMEWORKS dependencies and REEXPORTS, ordered."""
    from build_frameworks import FRAMEWORKS, REEXPORTS, framework_build_order
    wanted, stack = set(), list(roots)
    while stack:
        name = stack.pop()
        if name in wanted:
            continue
        wanted.add(name)
        for dependency in FRAMEWORKS[name][1]:
            if dependency in FRAMEWORKS:
                stack.append(dependency)
        for dependency in REEXPORTS.get(name, ()):
            if dependency in FRAMEWORKS:
                stack.append(dependency)
    missing = wanted - set(FRAMEWORKS)
    if missing:
        raise SystemExit("unknown frameworks in the ARM64 closure: " + ", ".join(sorted(missing)))
    return [name for name in framework_build_order() if name in wanted]


def build_arm64_frameworks(*, root, runtime, objects, link, compile_sources, system,
                           objc, dispatch, blocks, icu_source, zlib_source, libxml2_source,
                           cxx_headers, lcms_source, framework_tables, extra_libraries, host_stub, mbedtls_source, log, bootstrap=None, stage_coredata=False, swift_network=False):
    """Compile and strictly link the AppKit/Cocoa framework closure for ARM64.

    The sources, the SDK headers and the link layout are the x86_64 build's:
    `build_frameworks_for_arm64` reads the same FRAMEWORKS manifest, and each
    image is linked with `-undefined error` (ld64.lld's dylib default) so a
    missing dependency fails the build here rather than at load time.
    """
    sys.path.insert(0, str(root / "tools"))
    from build_arm64_frameworks import (build_arm64_frameworks as build_images,
                                        framework_version_letter, framework_install_name)
    from build_frameworks import FRAMEWORKS

    dispatch_headers = objects / "dispatch-source-objc"

    def compile_framework_source(source, name, extra, cxx):
        # compile_sources() takes a list; give it exactly one file.
        produced = compile_sources([source], extra, prefix=name + "-",
                                   header_flags=[*cxx_headers] if cxx else [])
        return produced[0]

    def do_link(install_name, output, arguments):
        # ld64.lld treats an undefined symbol as an error for -dylib, so this is
        # the strict closure check: no -undefined dynamic_lookup anywhere.
        link(install_name, output, arguments)

    names = frameworks_for(ARM64_FRAMEWORK_ROOTS)
    if swift_network:
        names.remove("Network")
    log(f"ARM64 framework closure: {len(names)} images -> {', '.join(names)}")
    built = build_images(
        root=root, runtime=runtime, objects=objects,
        compile=compile_framework_source, link=do_link, host_stub=host_stub, mbedtls_source=mbedtls_source,
        arm_system=system, arm_objc=objc,
        extra_libraries=extra_libraries,
        framework_names=names,
        cxx_headers=cxx_headers,
        icu_common=icu_source / "common", icu_i18n=icu_source / "i18n",
        libxml2_include=libxml2_source / "include",
        zlib_source=zlib_source,
        sqlite_include=objects / "sqlite-source",
        lcms_include=lcms_source / "include",
        dispatch_include=dispatch_headers,
        framework_tables=framework_tables,
        text_include=root / "src/text",
        metal_include=root / "experimental/metal/include",
        bootstrap=bootstrap, stage_coredata=stage_coredata, log=log)
    log(f"ARM64 framework build complete: {len(built)} images")
    return dict(built)


def main():
    if sys.argv[1:] == ["--list-framework-images"]:
        from build_arm64_frameworks import framework_install_name, framework_version_letter
        for name in frameworks_for(ARM64_FRAMEWORK_ROOTS):
            print(framework_install_name(name, framework_version_letter(name)))
        return
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ("clang", "linker", "root", "objects", "runtime", "blocks-source", "libc-source",
                     "libunwind-source", "libcxx-source", "libcxxabi-source", "compiler-rt-source",
                     "objc-source", "dyld-objc-source", "dispatch-source", "trampolines-source",
                     "apple-libc-source", "math-source", "zlib-source", "bzip2-source", "mbedtls-source", "icu-source", "icu-data",
                     "libxml2-source", "curl-source", "expat-source"):
        parser.add_argument("--" + argument, type=Path, required=True)
    parser.add_argument("--stage-swift-frameworks", action="store_true")
    parser.add_argument("--stage-coredata", action="store_true")
    parser.add_argument("--swift-network", action="store_true")
    args = parser.parse_args()
    if args.stage_coredata and not args.stage_swift_frameworks:
        parser.error("--stage-coredata requires --stage-swift-frameworks")
    args.objects.mkdir(parents=True, exist_ok=True)
    hashes = {}
    compiler_identity = guest_compiler_identity(str(args.clang), hashes)
    link_commands = []

    def recipe(name):
        return json.loads((args.root / "third_party/recipes" / (name + ".json")).read_text())

    sources_lock = json.loads((args.root / "third_party/sources.lock.json").read_text())

    blocks = recipe("blocks")
    resource_dir = subprocess.check_output([args.clang, "-print-resource-dir"], text=True).strip()
    sources = [
        args.root / "src/arm64/guest_libsystem.c",
        args.root / "src/arm64/guest_accounts.c",
        args.root / "src/system/group_enum.c",
        args.root / "src/arm64/guest_calendar.c",
        args.root / "src/arm64/guest_directory.c",
        args.root / "src/arm64/guest_filesystem.c",
        args.root / "src/system/realpath_extended.c",
        args.root / "src/arm64/guest_xml.c",
        args.root / "src/arm64/guest_malloc.c",
        args.root / "src/system/purgeable_malloc.c",
        args.root / "src/arm64/guest_mach.c",
        args.root / "src/arm64/guest_mach_bootstrap.c",
        args.root / "src/arm64/guest_locale.c",
        args.root / "src/arm64/guest_schedule.c",
        args.root / "src/arm64/guest_platform.c",
        args.root / "src/arm64/guest_sysctl.c",
        args.root / "src/system/sysctl.c",
        args.root / "src/system/fortify.c",
        args.root / "src/system/fmtcheck.c",
        args.root / "src/system/stdlib_numeric.c",
        args.root / "src/system/random48.c",
        args.root / "src/system/dirname.c",
        args.root / "src/system/runes.c",
        args.root / "src/system/locale_queries.c",
        args.root / "src/system/multibyte.c",
        args.root / "src/system/wide_lines.c",
        args.root / "src/system/wide_printf.c",
        args.root / "src/system/spawn.c",
        args.root / "src/system/qos.c",
        args.root / "src/system/mach_semaphore.c",
        args.root / "src/system/mach_thread_control.c",
        args.root / "src/system/mig.c",
        args.root / "src/system/ndr.c",
        args.root / "src/system/host_exception.c",
        args.root / "src/system/scandir.c",
        args.root / "src/system/syscall.c",
        args.root / "src/system/thread_switch.c",
        args.root / "src/system/guest_identity.c",
        args.root / "src/arm64/guest_lines.c",
        args.root / "src/system/fgetln.c",
        args.root / "src/system/exec_list.c",
        args.root / "src/arm64/guest_workspace.c",
        args.root / "src/system/mounts.c",
        args.root / "src/system/dnssd.c",
        args.root / "src/system/dnssd_nat.c",
        args.root / "src/arm64/guest_arch.c",
        args.root / "src/arm64/guest_sockets.c",
        args.root / "src/system/socket_connections.c",
        args.root / "src/system/host_errors.c",
        args.root / "src/arm64/guest_entry.S",
        args.root / "src/arm64/guest_jump.S",
        args.root / "src/arm64/guest_context.c",
        args.root / "src/arm64/guest_context.S",
        args.root / "src/system/setjmp.c",
        args.root / "src/arm64/guest_pthread.c",
        # guest_stdio.cpp is compiled with the llvm-libc stdio group below,
        # which supplies -I <libc_source>; listing it here as well would try to
        # compile it without that include path.
        args.root / "src/system/aligned_alloc.c",
        args.root / "src/system/arc4random.c",
        args.root / "src/system/random.c",
        args.root / "src/system/uuid.c",
        args.root / "src/system/membership.c",
        args.root / "src/system/catalog.c",
        args.root / "src/system/clocks.c",
        args.root / "src/system/common_digest.c",
        args.root / "src/system/common_sha.c",
        args.root / "src/system/commoncrypto.c",
        args.root / "src/system/crypto_digest.c",
        args.root / "src/system/diagnostics.c",
        args.root / "src/system/dispatch_backend.c",
        args.root / "src/system/dispatch_support.c",
        args.root / "src/system/error_strings.c",
        args.root / "src/system/err.c",
        args.root / "src/system/fcntl.c",
        args.root / "src/system/file_attributes.c",
        args.root / "src/system/file_security.c",
        args.root / "src/system/acl.c",
        args.root / "src/system/file_flags.c",
        args.root / "src/system/file_times.c",
        args.root / "src/system/file_transfer.c",
        args.root / "src/system/fts.c",
        args.root / "src/system/posix_memory.c",
        args.root / "src/system/legacy_services.c",
        args.root / "src/system/ethernet.c",
        args.root / "src/system/process_services.c",
        args.root / "src/system/xattr.c",
        args.root / "src/system/kdebug.c",
        args.root / "src/system/kqueue.c",
        args.root / "src/system/syslog.c",
        args.root / "src/system/mach_time.c",
        args.root / "src/system/markdown.c",
        args.root / "src/system/network_state.c",
        args.root / "src/system/osatomic.c",
        args.root / "src/system/pthread_attr.c",
        args.root / "src/system/pthread_sync.c",
        args.root / "src/system/glob.c",
        args.root / "src/system/raise.c",
        args.root / "src/system/removefile.c",
        args.root / "src/system/searchfs.c",
        args.root / "src/system/semaphore.c",
        args.root / "src/system/signals.c",
        args.root / "src/system/strings.c",
        args.root / "src/system/word_compat.c",
        args.root / "src/system/temp_paths.c",
        args.root / "src/system/thermal.c",
        args.root / "src/system/unfair_lock.c",
        args.root / "src/system/dyld.c",
        # AppKit's platform boundary. These are the same shared implementations
        # the x86_64 guest links (src/system/<name>.c); each one only forwards a
        # fixed-signature mine_host_* import, which the ARM runtime answers with
        # the typed handler of the same name.
        args.root / "src/system/windows.c",
        args.root / "src/system/ui_gpu.c",
        args.root / "src/system/fonts.c",
        args.root / "src/system/font_data.c",
        args.root / "src/system/opengl.c",
        args.root / "src/system/sound.c",
        args.root / "src/system/status.c",
        args.root / "src/system/pdf.c",
        args.root / "src/system/office.c",
        args.root / "src/system/pasteboard.c",
        args.root / "src/system/displays.c",
        args.root / "src/system/app_discovery.c",
        args.root / "src/system/decode.c",
        args.root / "src/system/encode.c",
        args.root / "src/system/capture.c",
        args.root / "src/system/iokit.c",
        args.root / "src/system/power.c",
        args.root / "src/system/local_auth.c",
        args.root / "src/system/bluetooth.c",
        args.root / "src/system/midi.c",
        args.root / "src/system/force_feedback.c",
        args.root / "src/system/token_watcher.c",
        args.root / "src/system/spelling.c",
        args.root / "src/system/gamepad.c",
        args.root / "src/system/terminal.c",
        args.root / "src/system/sandbox.c",
    ]
    # Those shared sources are byte-identical to the x86_64 build, so their
    # mine_host_<name> imports need redirecting to the typed ARM handlers. One
    # generated force-included header does it; the tbd below exports every
    # aliased name so a missing Cpu::hostCall entry fails at load, not silently.
    appkit_names = ("group_enum.c", "file_transfer.c", "posix_memory.c", "process_services.c", "runes.c", "locale_queries.c", "multibyte.c", "spawn.c", "qos.c", "syslog.c", "catalog.c", "commoncrypto.c", "crypto_digest.c", "mach_semaphore.c", "windows.c", "ui_gpu.c", "fonts.c", "font_data.c", "opengl.c", "sound.c",
                    "status.c", "pdf.c", "office.c", "pasteboard.c", "displays.c", "app_discovery.c",
                    "decode.c", "encode.c", "capture.c", "iokit.c", "power.c", "network_state.c", "kqueue.c", "web.c", "local_auth.c", "bluetooth.c", "midi.c", "force_feedback.c", "token_watcher.c", "spelling.c", "gamepad.c", "terminal.c", "sandbox.c")
    appkit_sources = {args.root / "src/system" / name for name in appkit_names}
    appkit_host_symbols = sorted(set(
        re.findall(r"\bmine_host_(?!arm64_)[A-Za-z0-9_]+",
                   "\n".join(source.read_text() for source in appkit_sources))))
    aliases = args.objects / "arm64_host_aliases.h"
    aliases.write_text(
        "/* Generated by tools/build_arm64_runtime.py. The shared src/system\n"
        " * sources compile unmodified; every mine_host_<name> they call is\n"
        " * redirected to the typed ARM handler of the same name. */\n"
        "#define mine_host_hardware_value mine_arm64_hardware_value\n"
        "#define mine_host_guest_identity_copy mine_host_arm64_identity\n"
        "#define mine_host_current_kinfo mine_host_arm64_current_kinfo\n"
        "#define mine_host_kernel_uname mine_host_arm64_kernel_uname\n"
        + "".join(f"#define {name} mine_host_arm64_{name[len('mine_host_'):]}\n"
                  for name in appkit_host_symbols))
    # guest_stdio.cpp is compiled with the llvm-libc stdio group rather than in
    # `sources`, but it still declares mine_host_arm64_stdio_* imports, so the
    # symbol scan has to see it or the tbd would not export its handlers.
    stdio_guest_source = args.root / "src/arm64/guest_stdio.cpp"
    symbols = sorted(set(re.findall(r"\b_?(mine_host_arm64_\w+)",
                                    "\n".join(p.read_text() for p in
                                              [*sources, stdio_guest_source]))))
    symbols += ["mine_host_arm64_identity", "mine_host_arm64_current_kinfo", "mine_host_arm64_kernel_uname",
                "mine_host_arm64_xattr",
                "mine_host_arm64_layout_solve", "mine_host_arm64_layout_equations"]
    # Every shared mine_host_<name> the AppKit sources reach becomes
    # mine_host_arm64_<name> through the generated alias header, so each one
    # must be exported by the tbd (and answered by a Cpu::hostCall entry).
    symbols += ["mine_host_arm64_" + name[len("mine_host_"):] for name in appkit_host_symbols]
    # Every one of these has a Cpu::hostCall entry in src/arm64/runtime.cpp, so
    # they are exported unconditionally: a name without a handler is a load-time
    # missing_symbol, which is exactly the failure this list must not invent.
    # Every name below has a Cpu::hostCall entry in src/arm64/runtime.cpp, so the
    # tbd exports them unconditionally. Exporting a name without a handler would
    # turn into a load-time missing_symbol, which is precisely the failure this
    # list must not invent.
    #
    # Handlers whose import name a framework source uses verbatim (IOSurface's
    # Surface.m, CoreServices, CoreVideo's texture cache) rather than through the
    # src/system/<name>.c wrapper that the alias header rewrites.
    symbols += ["mine_host_window_keyboard_snapshot",
                "mine_host_wifi_interfaces",
                "mine_host_metal_surface_memory_create", "mine_host_metal_surface_memory_wait",
                "mine_host_metal_surface_memory_release"]
    speech_abi = (args.root / 'sdk/include/mine/speech_recognition_abi.h').read_text()
    symbols += sorted(set(re.findall(r'\bmine_host_asr_\w+(?=\()', speech_abi)))
    symbols += ["mine_host_fsevents_open", "mine_host_fsevents_close", "mine_host_fsevents_read",
                "mine_host_fsevents_id", "mine_host_login_items_read",
                "mine_host_login_items_release", "mine_host_login_items_insert",
                "mine_host_login_items_remove", "mine_host_asset_reader_metadata",
                "mine_host_searchfs_set_packages", "mine_host_getmntinfo",
                "mine_host_cgl_cv_texture_write", "mine_host_cgl_cv_texture_import",
                "mine_host_cgl_cv_texture_release",
                "mine_host_font_register_file", "mine_host_font_unregister_file", "mine_host_font_file_fixed_pitch"]
    symbols += ["mine_host_metal_" + name for name in (
        "device_create", "device_create_adapter", "device_info_get", "device_allocated_size", "sample_count_supported",
        "device_sample_timestamps",
        "texture_create", "multisample_texture_create", "sampled_texture_create", "mip_texture_create",
        "texture_from_video", "render_sampler_create", "handle_clone", "stats_get",
        "interop_stats_get", "live_objects", "tensor_create", "tensor_create_format", "half_create",
        "compute_pipeline_create", "compute_pipeline_archive", "archive_create", "archive_data",
        "compute_command", "compute_set_bytes", "compute_dispatch", "compute_barrier", "compute_icb_range",
        "compute_copy", "compute_copy_buffer",
        "compute_copy_texture", "compute_copy_texture_region", "compute_mipmaps",
        "queue_create", "library_create_options", "library_create", "library_count",
        "library_entry", "function_create", "function_create_constants", "function_words", "function_metrics",
        "render_pipeline_create", "render_pipeline_archive", "buffer_create", "buffer_contents", "heap_operation", "command_create",
        "encoder_draw", "command_commit", "command_finish", "command_readback",
        "command_state", "handle_release",
        "binary_library_create", "binary_metadata", "function_link", "argument_buffer_layout", "compute_indirect_bindings",
        "command_output_clone", "command_output_clone_current", "command_readback_surface",
        "queue_marker", "event_create", "event_encode", "event_get_value", "event_set_value", "event_wait_value",
        "pass_fence_create", "pass_fence_encode",
        "shared_event_create", "event_handle_create", "event_handle_encode", "event_handle_decode", "event_handle_open",
        "event_encode_on_device",
        "command_commit_ordered", "command_wait_scheduled",
        "depth_format_supported", "preferred_registry_id", "device_list", "draw_surface_colorspace",
        "encoder_draw_indirect", "encoder_draw_state", "function_input_attributes", "function_color_program",
        "render_append_resolve", "render_pipeline_reflection", "scale_encode", "gaussian_encode", "spatial_scale_encode",
        "temporal_supported", "temporal_create", "temporal_encode",
        "surface_version", "tensor_encode", "tensor_encode_binary", "tensor_encode_rearrange",
        "tensor_readback", "tensor_upload", "texture_sharing", "texture_upload",
    )]

    for header in ("asset_reader_abi.h", "asset_export_abi.h", "capture_abi.h", "screen_capture_abi.h",
                   "secret_abi.h", "trust_abi.h", "loaded_signature.h", "codesign_cms_abi.h",
                   "notification_abi.h", "gss_abi.h", "ycbcr_abi.h"):
        abi = (args.root / "sdk/include/mine" / header).read_text()
        symbols.extend(re.findall(r"\b(mine_host_\w+)\(", abi))

    jsc_exports = (args.root / "sdk/include/mine/jsc_arm64_exports.inc").read_text()
    symbols.extend("mine_host_jsc_" + name for name in re.findall(r"\bMINE_JSC_EXPORT\((\w+)\)", jsc_exports))
    ldap_exports = (args.root / "sdk/include/mine/ldap_arm64_exports.inc").read_text()
    symbols.extend("mine_host_ldap_" + name for name in re.findall(r"\bMINE_LDAP_EXPORT\((\w+)\)", ldap_exports))
    opencl_exports = (args.root / "sdk/include/mine/opencl_exports.inc").read_text()
    symbols.extend("mine_host_opencl_" + name for name in re.findall(r"\bMINE_OPENCL_EXPORT\((\w+)\)", opencl_exports))
    symbols += ["mine_host_hv_" + name for name in (
        "vm_create", "vm_destroy", "vm_map", "vm_unmap", "vm_protect",
        "vcpu_create", "vcpu_destroy", "vcpu_run",
        "vcpu_read_register", "vcpu_write_register", "vcpu_get_exit_reason", "capability",
    )]

    xar_abi = (args.root / "sdk/include/xar/xar.h").read_text()
    symbols.extend("mine_host_" + name for name in re.findall(r"\b(xar_\w+)\(", xar_abi))
    symbols.append("mine_host_sgemm")

    # WebKit's WKWebView reaches the web helper protocol through src/system/web.c.
    symbols.append("mine_host_cc_sha256")
    symbols += ["mine_host_web_render", "mine_host_web_session_open",
                "mine_host_web_session_write", "mine_host_web_session_read",
                "mine_host_web_session_shutdown", "mine_host_web_session_close",
                "mine_host_arm64_web_frame_receive", "mine_host_arm64_web_frame_retain",
                "mine_host_arm64_web_frame_release", "mine_host_arm64_web_frame_draw"]
    symbols += ["mine_host_arm64_dispatch_" + name for name in DISPATCH_HOST_CALLS]
    symbols.append("mine_host_arm64_thread_slots")
    host = args.objects / "libArmHost.tbd"
    host.write_text(
        "--- !tapi-tbd-v3\narchs: [ arm64 ]\nplatform: macosx\n"
        "install-name: '/usr/lib/mine/libArmHost.dylib'\nexports:\n"
        "  - archs: [ arm64 ]\n    symbols: [ " + ", ".join("_" + s for s in symbols) + " ]\n...\n"
    )
    compiler = [
        args.clang, "-target", "arm64-apple-macos" + ARM64_DEPLOYMENT_TARGET, "-nostdinc",
        "-I", args.root / "sdk/include", "-I", args.root / "src/runtime/objc/include",
        "-I", args.blocks_source / "src/BlocksRuntime",
        "-isystem", Path(resource_dir) / "include",
        "-ffreestanding", "-fno-builtin", "-fno-stack-protector",
        # Keep new runtime code within the scalar and load/store instructions
        # currently implemented while full Advanced SIMD is being added.
        "-O2", "-fno-vectorize", "-fno-slp-vectorize",
    ]
    linker = [
        args.linker, "-arch", "arm64", "-platform_version", "macos", ARM64_DEPLOYMENT_TARGET, SDK_VERSION,
        "-Z", "-syslibroot", args.runtime, "-fixup_chains", "-dylib",
    ]

    def compile_sources(inputs, flags=(), prefix="", llvm_stdio=False, header_flags=(), extra_inputs=()):
        stdio_flags = [
            "-std=c++20", "-fno-exceptions", "-fno-rtti", "-DLIBC_NAMESPACE=mine_llvm_libc",
            "-DLIBC_ERRNO_MODE=5", "-DNDEBUG", "-I", args.libc_source,
        ] if llvm_stdio else []

        def compile_source(source):
            obj = args.objects / (prefix + source.name + ".o")
            visibility = ["-fvisibility=hidden"] if llvm_stdio and source.name != "guest_stdio.cpp" else []
            command = [*compiler[:3], *header_flags, *compiler[3:], *flags, *stdio_flags, *visibility]
            command = [str(item) for item in [*command, "-c", source, "-o", obj]]
            result = build_cached_object(command, obj, hashes, compiler_identity, list(extra_inputs))
            return obj, result

        inputs = list(inputs)
        available = len(os.sched_getaffinity(0))
        configured = int(os.environ.get("CMAKE_BUILD_PARALLEL_LEVEL") or "4")
        with ThreadPoolExecutor(max_workers=max(1, min(available, configured, len(inputs)))) as pool:
            objects = []
            failures = []
            for obj, result in pool.map(compile_source, inputs):
                objects.append(obj)
                if result is None:
                    continue
                sys.stdout.buffer.write(result.stdout)
                if result.returncode:
                    failures.append(result)
            if failures:
                failures[0].check_returncode()
            return objects

    def link(install_name, output, inputs):
        output.parent.mkdir(parents=True, exist_ok=True)
        temporary = output.with_suffix(".tmp")
        subprocess.run([*linker, "-install_name", install_name, *inputs, "-o", temporary], check=True)
        temporary.replace(output)
        link_commands.append(list(map(str, [*linker, "-install_name", install_name, *inputs, "-o", output])))
        return output

    stdio_sources = [
        "src/stdio/printf_core/printf_main.cpp",
        "src/stdio/printf_core/writer.cpp",
        "src/stdio/printf_core/converter.cpp",
        "src/stdio/vsnprintf.cpp",
        "src/stdio/vasprintf.cpp",
        "src/errno/libc_errno.cpp",
        "src/__support/StringUtil/error_to_string.cpp",
        "src/stdlib/bsearch.cpp",
        "src/stdlib/qsort.cpp",
    ]
    scan_sources = [
        "src/stdio/vsscanf.cpp",
        "src/stdio/scanf_core/scanf_main.cpp",
        "src/stdio/scanf_core/converter.cpp",
        "src/stdio/scanf_core/float_converter.cpp",
        "src/stdio/scanf_core/int_converter.cpp",
        "src/stdio/scanf_core/ptr_converter.cpp",
        "src/stdio/scanf_core/reader.cpp",
        "src/stdio/scanf_core/string_converter.cpp",
    ]
    # The AppKit-boundary shared sources get the generated alias header forced
    # in; everything else compiles exactly as before.
    plain_sources = [source for source in sources if source.suffix != ".cpp"
                     and source not in appkit_sources]
    from build_cups import regex_inputs, cups_inputs
    regex_source, regex_flags = regex_inputs(args.root, args.libc_source.parent)
    system_objects = compile_sources(regex_source, regex_flags, prefix="system-regex-")
    system_objects += compile_sources(plain_sources, ["-fblocks", "-include", str(aliases)])
    system_objects += compile_sources(sorted(appkit_sources),
                                      ["-fblocks", "-include", str(aliases)])
    system_objects += compile_sources([args.root / "src/arm64/guest_stdio.cpp",
                                       *(args.libc_source / name for name in stdio_sources)],
                                      prefix="stdio-", llvm_stdio=True)
    system_objects += compile_sources([args.root / "src/arm64/guest_sort.cpp"],
                                      ["-fblocks"], prefix="stdio-", llvm_stdio=True)
    scan_stage = args.objects / "libc-scan-source"
    libc = next(entry for entry in sources_lock["components"] if entry["name"] == "llvm-libc-common-utilities")
    staged_files = set(scan_sources)
    staged_files.update(file["path"] for patch in libc["patches"] for file in patch["files"])
    for name in sorted(staged_files):
        destination = scan_stage / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(args.libc_source / name, destination)
    apply_patches(scan_stage, libc["patches"])
    system_objects += compile_sources([scan_stage / name for name in scan_sources], prefix="scan-",
                                      llvm_stdio=True, header_flags=["-I", scan_stage])
    system_objects += compile_sources([args.apple_libc_source / "gen/errlst.c"])
    passphrase = stage_readpassphrase(args.apple_libc_source, args.objects / 'apple-readpassphrase.c')
    system_objects += compile_sources([passphrase])
    bsd_compat = args.root / "src/runtime/bsd"
    system_objects += compile_sources(
        [args.apple_libc_source / "gen/FreeBSD/fmtcheck.c"],
        ["-I", bsd_compat, "-include", bsd_compat / "bsd_compat.h"],
        prefix="system-bsd-")
    system_objects += compile_sources(
        [args.apple_libc_source / "stdlib/FreeBSD" / name
         for name in ("getopt.c", "getopt_long.c")],
        ["-std=gnu17", "-I", bsd_compat, "-include", bsd_compat / "bsd_compat.h"],
        prefix="system-getopt-")
    system_objects += compile_sources(
        [args.apple_libc_source / "stdlib/FreeBSD/random.c"],
        ["-std=gnu17", "-I", bsd_compat, "-include", bsd_compat / "bsd_compat.h",
         *(f"-D{name}=mine_bsd_{name}" for name in ("random", "srandom", "srandomdev", "initstate", "setstate"))],
        prefix="system-bsd-")
    apple_libc = recipe("apple-libc-errors")
    tree_walk_source = "gen/nftw.c"
    system_objects += compile_sources([args.apple_libc_source / tree_walk_source],
                                      apple_libc["source_flags"][tree_walk_source])
    system_objects += compile_sources(
        [args.apple_libc_source / source for source in apple_libc["network_sources"]],
        ["-I", bsd_compat, "-I", args.apple_libc_source / "fbsdcompat", "-include", bsd_compat / "bsd_compat.h"],
        prefix="system-bsd-")
    tree_sources = apple_libc["arm64_tree_sources"]
    system_objects += compile_sources([args.apple_libc_source / source for source in tree_sources],
                                      ["-std=gnu17", "-include", args.root / "src/runtime/bsd/bsd_compat.h"])
    system_objects += compile_sources(
        [args.apple_libc_source / apple_libc["string_hash_source"]],
        [*apple_libc["string_hash_flags"], "-I", args.apple_libc_source / "include",
         "-include", bsd_compat / "bsd_compat.h"],
        prefix="system-")
    math = recipe("openlibm")
    math_flags = [*math["flags"], "-DOPENLIBM_USE_HOST_FENV_H"]
    for directory in ("include", "src"):
        math_flags += ["-I", args.math_source / directory]
    math_objects = compile_sources([args.math_source / name for name in math["sources"]
                                    if not name.startswith(("amd64/", "ld80/")) and name not in
                                    {"src/s_frexpl.c", "src/s_atanl.c", "src/s_sinl.c", "src/s_cosl.c"}],
                                   math_flags, prefix="math-")
    math_objects += compile_sources([args.root / "src/runtime/math" / name for name in
                                     ("darwin_fenv_arm64.c", "darwin_exp10.c", "darwin_long_double.c")],
                                    [flag for flag in math_flags if flag != "-fvisibility=hidden"], prefix="math-")
    x86_exports = {"_FE_DFL_DISABLE_SSE_DENORMS_ENV", "_simd_exp2_f4", "_simd_log2_f4", "_simd_log_f4",
                   "_simd_pow_f4", "_simd_orient_vf2"}
    math_exports = [name for name in math["exports"] if name not in x86_exports and
                    not name.startswith(("__invert_", "matrix_identity_"))]
    math_exports += ["_FE_DFL_DISABLE_DENORMS_ENV", "scalbnl", "__cospi", "__fpclassifyd",
                     "__fpclassifyf", "__isfinited", "ilogbf", "scalbnf"]
    math_name = math["install_name"]
    math_aliases = {**math["aliases"], "powl": "pow", "floorl": "floor",
                    "frexpl": "frexp", "scalbnl": "scalbn", "fmodl": "fmod",
                    "atanl": "atan", "sinl": "sin", "cosl": "cos", "exp2l": "exp2"}
    math_image = link(math_name, args.runtime / math_name.lstrip("/"),
                      [*math_objects, *[flag for alias, target in math_aliases.items()
                                        for flag in ("-alias", "_" + target, "_" + alias)],
                       *[flag for name in math_exports for flag in ("-exported_symbol", "_" + name)]])
    system_inputs = [host, "-reexport_library", math_image]
    # Modern ARM64 binaries use unsuffixed inode-64 entry points. The shared
    # SDK also emits the explicit $INODE64 spelling used by existing callers.
    for name in ("__opendir2", "fdopendir", "fstat", "fstatat", "statfs", "fstatfs", "getfsstat", "getmntinfo",
                 "lstat", "opendir", "readdir", "readdir_r", "rewinddir", "stat"):
        system_inputs += ["-alias", "_" + name + "$INODE64", "_" + name]
    for name in ("fopen", "fdopen"):
        system_inputs += ["-alias", "_" + name, "_" + name + "$DARWIN_EXTSN"]
    bootstrap = link(LIBSYSTEM, args.objects / Path(LIBSYSTEM).name, [*system_objects, *system_inputs])
    blocks_name = blocks["install_name"]
    blocks_objects = compile_sources([args.blocks_source / p for p in blocks["sources"]], blocks["flags"])
    blocks_objects += compile_sources([args.root / "src/blocks/atexit_blocks.c"], ["-fblocks"])
    blocks_image = link(blocks_name, args.runtime / blocks_name.lstrip("/"), [*blocks_objects, bootstrap])

    unwind = recipe("libunwind")
    unwind_headers = ["-I", args.libunwind_source / "include"]
    # Keep the assembly context stubs before the C++ cursor. LLD otherwise
    # folds a zero compact-unwind entry into _Unwind_RaiseException.
    unwind_objects = []
    for suffix, flags in ((".S", []), (".c", unwind["c_flags"]), (".cpp", unwind["cxx_flags"])):
        inputs = [args.libunwind_source / name for name in unwind["sources"] if name.endswith(suffix)]
        inputs.sort(key=lambda path: path.name == "libunwind.cpp")
        unwind_objects += compile_sources(inputs, [*unwind["flags"], *unwind_headers, *flags], prefix="unwind-")
    unwind_image = link(unwind["install_name"], args.runtime / unwind["install_name"].lstrip("/"),
                        [*unwind_objects, bootstrap])

    personality = recipe("compiler-rt-c-personality")
    system_objects += compile_sources([args.compiler_rt_source / name for name in personality["sources"]],
                                      [*personality["flags"], *unwind_headers], prefix="personality-")
    # Clang emits helper calls for 128-bit division and for atomic objects
    # that do not fit an aligned hardware operation. Use the same sourced
    # compiler-rt recipes as the x86_64 runtime.
    integer = recipe("compiler-rt-integer")
    atomic = "lib/builtins/atomic.c"
    system_objects += compile_sources(
        [args.compiler_rt_source / name for name in integer["sources"]
         if name != atomic],
        [*integer["flags"], *unwind_headers], prefix="integer-")
    system_objects += compile_sources(
        [args.compiler_rt_source / atomic],
        [*integer["flags"], *unwind_headers, *integer["source_flags"][atomic]], prefix="integer-")
    system_objects += compile_sources([args.root / "src/system/backtrace.c"],
        ["-D_LIBUNWIND_IS_NATIVE_ONLY", "-funwind-tables", "-fno-omit-frame-pointer",
         "-fno-optimize-sibling-calls", *unwind_headers])
    system_path = args.runtime / LIBSYSTEM.lstrip("/")
    system_inputs = [*system_objects, *system_inputs, "-reexport_library", blocks_image, "-reexport_library", unwind_image]
    system = link(LIBSYSTEM, args.objects / "system-stage" / system_path.name, system_inputs)

    cxx_config = args.objects / "cxx-headers"
    configure_cxx_headers(args.libcxx_source, recipe("libcxx-headers"), cxx_config)
    cxx_headers = [
        "-nostdinc++", "-I", cxx_config, "-I", args.libcxx_source / "include",
        "-I", args.libcxx_source / "src", "-I", args.libcxxabi_source / "include",
    ]
    abi = recipe("libcxxabi")
    abi_objects = compile_sources([args.libcxxabi_source / name for name in abi["sources"]],
                                  [*abi["flags"], *unwind_headers], prefix="abi-", header_flags=cxx_headers)
    crash = compile_sources([args.root / "src/support/crash_annotations.c"])
    abi_image = link(abi["install_name"], args.runtime / abi["install_name"].lstrip("/"),
                     [*abi_objects, *crash, system])
    cxx = recipe("libcxx")
    cxx_sources = [args.libcxx_source / name for name in cxx["sources"]]
    cxx_objects = compile_sources([*cxx_sources, args.root / "src/runtime/cxx/type_descriptor.cpp",
                                  args.root / "src/runtime/cxx/wstring.cpp"],
                                  [*cxx["flags"], "-I", args.libc_source],
                                  prefix="cxx-", header_flags=cxx_headers)
    cxx_image = link(cxx["install_name"], args.runtime / cxx["install_name"].lstrip("/"),
                     [*cxx_objects, *crash, system, "-reexport_library", abi_image])

    objc = recipe("objc4")
    objc_headers = args.objects / "objc-headers"
    dispatch = recipe("libdispatch")
    dispatch_component = next(entry for entry in sources_lock["components"] if entry["name"] == "swift-libdispatch")

    def dispatch_objects(*, objc):
        suffix = "objc" if objc else "c"
        source = prepare_dispatch(args.dispatch_source, args.objects / ("dispatch-source-" + suffix),
                                  dispatch_component, dispatch, objc=objc,
                                  site_config={"HAVE_MALLOC_CREATE_ZONE": "0"})
        includes = ["-I", args.root / "src/runtime/dispatch/include", "-I", objc_headers]
        flags = [*dispatch["flags"], *(flag for path in (source, source / "src", source / "private")
                                      for flag in ("-I", path)),
                 *(f"-Dmine_host_dispatch_{name}=mine_host_arm64_dispatch_{name}"
                   for name in DISPATCH_HOST_CALLS)]
        objects = []
        for extension, language in ((".c", "c_flags"), (".cpp", "cxx_flags"), (".m", "objc_flags")):
            if extension == ".m" and not objc:
                continue
            files = [source / name for name in dispatch["sources"] if name.endswith(extension)]
            objects += compile_sources(files, [*flags, *dispatch[language]], prefix=f"dispatch-{suffix}-",
                                       header_flags=[*includes, *(cxx_headers if extension == ".cpp" else [])])
        return objects

    dispatch_name = dispatch["install_name"]
    dispatch_path = args.runtime / dispatch_name.lstrip("/")
    aliases = [flag for pair in dispatch["aliases"] for flag in ("-alias", *pair)]
    dispatch_bootstrap = link(dispatch_name, args.objects / "dispatch-stage" / dispatch_path.name,
                              [*dispatch_objects(objc=False), system, abi_image, host, *crash, *aliases])

    objc_component = next(entry for entry in sources_lock["components"] if entry["name"] == "apple-objc4")
    objc_source = prepare_objc(args.objc_source, args.dyld_objc_source, args.objects / "objc-source",
                              objc_headers, objc_component, objc, recipe("dyld-objc-header"))
    objc_flags = [*objc["flags"], "-DMINE_TRANSLATED_ARM64=1", "-I", objc_headers,
                  "-I", objc_source / "runtime", "-I", args.dispatch_source, *unwind_headers]
    objc_sources = [objc["arm64_messenger"] if name.endswith("/objc-msg-x86_64.s") else name
                    for name in objc["sources"]]
    objc_sources.extend(objc["mine_sources"])
    ordinary = [name for name in objc_sources if not name.endswith(".s") and
                name not in objc["exception_sources"]]
    objcxx = [*objc_flags, *objc["objcxx_flags"], "-DMINE_ARM64_HOST_THREAD_SLOTS=1",
              "-fno-asynchronous-unwind-tables"]
    objc_objects = compile_sources([objc_source / name for name in objc_sources if name.endswith(".s")],
                                  [*objc_flags, "-x", "assembler-with-cpp"], prefix="objc-")
    objc_objects += compile_sources([args.root / "src/runtime/objc/block_callbacks_arm64.S"], prefix="objc-")
    objc_objects += compile_sources([args.root / name if name in objc["mine_sources"] else objc_source / name
                                    for name in ordinary], [*objcxx, "-fno-exceptions"],
                                   prefix="objc-", header_flags=cxx_headers)
    objc_objects += compile_sources([objc_source / name for name in objc["exception_sources"]],
                                   [*objcxx, "-fexceptions"], prefix="objc-", header_flags=cxx_headers)
    objc_image = link(objc["install_name"], args.runtime / objc["install_name"].lstrip("/"),
                      ["-no_adhoc_codesign",
                       "-unexported_symbols_list", objc_source / "unexported_symbols",
                       *objc_objects, *crash, system, cxx_image, abi_image, dispatch_bootstrap, host])
    rewrite_initializer_sections(objc_image)
    for name, image in (("libc++.dylib", cxx_image), ("libobjc.dylib", objc_image)):
        alias_path = args.runtime / "usr/lib" / name
        alias_path.unlink(missing_ok=True)
        alias_path.symlink_to(image.name)
    dispatch_image = link(dispatch_name, dispatch_path,
                          [*dispatch_objects(objc=True), system, abi_image, objc_image, host, *crash, *aliases,
                           "-order_file", args.objects / "dispatch-source-objc" / dispatch["order_file"]])
    xpc_objects = compile_sources([args.root / "src/runtime/xpc" / file
                                   for file in ("Objects.m", "Wire.m", "Connection.m")],
                                  ["-I", objc_headers, "-I", args.objects / "dispatch-source-objc",
                                   "-fno-objc-arc", "-fblocks"], prefix="xpc-")
    xpc_objects += compile_sources([args.root / "src/frameworks/Foundation/xpc_transport.c"],
                                   ["-fvisibility=hidden"], prefix="xpc-")
    xpc_image = link("/usr/lib/system/libxpc.dylib", args.runtime / "usr/lib/system/libxpc.dylib",
                     [*xpc_objects, objc_image, system, dispatch_image, blocks_image])
    trace_objects = compile_sources(
        [args.root / "src/runtime/oslog/Notify.c"],
        ["-I", args.objects / "dispatch-source-objc", "-fblocks"], prefix="os-notify-")
    trace_objects += compile_sources(
        [args.root / "src/runtime/oslog/Log.m"],
        ["-I", objc_headers, "-fno-objc-arc", "-fblocks", "-fobjc-exceptions", "-fexceptions",
         "-funwind-tables"], prefix="os-log-")
    trace_objects += compile_sources([args.root / "src/runtime/oslog/ASL.c"], prefix="os-asl-")
    trace_image = link("/usr/lib/system/libsystem_trace.dylib",
                       args.runtime / "usr/lib/system/libsystem_trace.dylib",
                       [*trace_objects, system, objc_image, dispatch_image, blocks_image, unwind_image])
    sysvipc_objects = compile_sources([prepare_sysvipc(args.root, args.objects),
                                      args.root / "src/runtime/sysvipc/darwin.c"], prefix="sysvipc-")
    sysvipc_image = link(SYSVIPC_INSTALL_NAME, args.runtime / SYSVIPC_INSTALL_NAME.lstrip("/"),
                         [*SYSVIPC_LINK_OPTIONS, *sysvipc_objects, system])
    system = link(LIBSYSTEM, system_path, [*system_inputs, "-reexport_library", dispatch_image,
                                           "-reexport_library", xpc_image,
                                           "-reexport_library", trace_image,
                                           "-reexport_library", sysvipc_image])
    # Match the x86 runtime's umbrella alias. dnsinfo clients (including
    # Chromium) explicitly dlopen this public name with RTLD_NOLOAD.
    system_alias = system_path.with_name("libSystem.dylib")
    if not system_alias.exists() and not system_alias.is_symlink():
        system_alias.symlink_to(system_path.name)

    trampolines = recipe("objc-trampolines")
    trampoline_objects = compile_sources([args.trampolines_source / trampolines["arm64_source"]],
                                         [*trampolines["flags"], "-I", objc_source / "runtime"],
                                         prefix="trampoline-")
    link(trampolines["install_name"], args.runtime / trampolines["install_name"].lstrip("/"),
         trampoline_objects)
    sandbox_name="/usr/lib/libsandbox.1.dylib"
    link(sandbox_name,args.runtime/sandbox_name.lstrip("/"),["-compatibility_version","1","-current_version","1","-reexport_library",system])
    for name, source, dependencies in (
        ("libbsm.0.dylib", "bsm/AuditToken.c", []),
        ("libpmenergy.dylib", "pmenergy/MachTime.c", [system]),
        ("libpmsample.dylib", "pmsample/ProcessSample.c", [system]),
    ):
        objects = compile_sources([args.root / "src/runtime" / source], prefix=name + "-")
        link("/usr/lib/" + name, args.runtime / "usr/lib" / name,
             ["-compatibility_version", "1.0", "-current_version", "1.0",
              *objects, *dependencies])
    xar_name = "/usr/lib/libxar.1.dylib"
    link(xar_name, args.runtime / xar_name.lstrip("/"), ["-compatibility_version", "1.0",
         *compile_sources([args.root / "src/runtime/xar/xar.c"], prefix="xar-"), host, system])
    resolver_name = "/usr/lib/libresolv.9.dylib"
    resolver_objects = compile_sources([args.root / "src/libraries/resolver/resolver.c"],
        ["-Dmine_host_resolver_snapshot=mine_host_arm64_resolver_snapshot"])
    resolver_path = args.runtime / resolver_name.lstrip("/")
    link(resolver_name, resolver_path, [*resolver_objects, host, system])
    resolver_alias = resolver_path.with_name("libresolv.dylib")
    if not resolver_alias.is_symlink() or resolver_alias.readlink() != Path(resolver_path.name):
        resolver_alias.unlink(missing_ok=True)
        resolver_alias.symlink_to(resolver_path.name)
    for name, directory, flags in (("bzip2", args.bzip2_source, []),
                                   ("zlib", args.zlib_source, ["-DHAVE_UNISTD_H"])):
        component = next(entry for entry in sources_lock["components"] if entry["name"] == name)
        install_name = "/usr/lib/" + Path(component["outputs"][0]).name
        objects = compile_sources([directory / file for file in recipe(name)["sources"]],
                                  flags, prefix=name + "-")
        link(install_name, args.runtime / install_name.lstrip("/"),
             ["-compatibility_version", "1.0", "-current_version", component["version"], *objects, system])
    zlib_image = args.runtime / "usr/lib/libz.1.dylib"
    lzfse_component = next(entry for entry in sources_lock["components"] if entry["name"] == "lzfse")
    lzfse_source = args.root / ".cache/sources" / lzfse_component["source_directory"]
    lzfse_objects = compile_sources([lzfse_source / name for name in recipe("lzfse")["sources"]],
                                    ["-fvisibility=hidden"], prefix="compression-")
    compression_objects = compile_sources([args.root / "src/runtime/compression/compression.c"],
                                          ["-I", args.zlib_source, "-I", lzfse_source / "src"])
    compression_name = "/usr/lib/libcompression.dylib"
    compression_image = link(compression_name, args.runtime / compression_name.lstrip("/"),
                             ["-compatibility_version", "1.0", "-current_version", "1.0",
                              *compression_objects, *lzfse_objects, zlib_image, system])
    icu = recipe("icu")
    icu_source = args.icu_source / icu["source_subdirectory"]
    icu_headers = ["-iquote", icu_source / "common", "-iquote", icu_source / "i18n",
                   "-I", icu_source / "common", "-I", icu_source / "i18n"]
    icu_objects = []
    for family in ("common", "i18n"):
        for extension, language in ((".c", "c_flags"), (".cpp", "cxx_flags")):
            files = [icu_source / name for name in icu["sources"]
                     if name.startswith(family + "/") and name.endswith(extension)]
            flags = [*icu["flags"], *icu[language], *icu_headers,
                     "-I", args.root / "src/runtime/icu/include",
                     "-DU_" + family.upper() + "_IMPLEMENTATION"]
            icu_objects += compile_sources(files, flags, prefix=f"icu-{family}-",
                                           header_flags=cxx_headers if extension == ".cpp" else [])
    icu_data_assembly = args.objects / "icu-data.s"
    icu_data_assembly.write_text(f'.section __TEXT,__const\n.p2align 4\n'
                                 f'.globl {icu["data_symbol"]}\n{icu["data_symbol"]}:\n'
                                 f'.incbin {json.dumps(str(args.icu_data), ensure_ascii=False)}\n')
    icu_objects += compile_sources([icu_data_assembly], extra_inputs=[args.icu_data])
    icu_name = icu["install_name"]
    icu_image = link(icu_name, args.runtime / icu_name.lstrip("/"), [*icu_objects, system, cxx_image])
    iconv_image = link(ICONV, args.runtime / ICONV.lstrip("/"),
         ["-compatibility_version", "7.0", "-current_version", "7.0",
          *compile_sources([args.root / "src/runtime/iconv/iconv.c"], icu_headers, prefix="iconv-"),
          icu_image, system])

    xml = recipe("libxml2-guest")
    xml_component = next(entry for entry in sources_lock["components"] if entry["name"] == "libxml2")
    xml_config = prepare_libxml2(args.root, args.objects, args.libxml2_source, xml_component, xml)
    xml_flags = [*xml["flags"], "-I", xml_config, "-I", args.libxml2_source / "include",
                 "-I", args.zlib_source]
    xml_objects = compile_sources([args.libxml2_source / name for name in xml["sources"]],
                                  xml_flags, prefix="libxml2-")
    xml_name = xml["install_name"]
    link(xml_name, args.runtime / xml_name.lstrip("/"),
         ["-compatibility_version", xml["compatibility_version"], "-current_version", xml["current_version"],
          *xml_objects, zlib_image, iconv_image, system])
    expat_component = next(entry for entry in sources_lock["components"] if entry["name"] == "expat")
    expat_config = args.objects / "expat-config"
    expat = prepare_expat(args.root, args.expat_source, expat_component, expat_config)
    expat_objects = compile_sources([args.expat_source / path for path in expat["sources"]],
                                    [*expat["flags"], "-I", expat_config], prefix="expat-")
    expat_name = expat["install_name"]
    link(expat_name, args.runtime / expat_name.lstrip("/"),
         ["-compatibility_version", expat["compatibility_version"], "-current_version", expat["current_version"],
          "-exported_symbol", "_XML_*", *expat_objects, system])
    # CoreData's SQLite-backed store needs the real amalgamation image. Same
    # locked source, same flags and install name as the x86_64 build.
    sqlite_component = next(entry for entry in sources_lock["components"]
                            if entry["name"] == "sqlite")
    sqlite_recipe = json.loads((args.root / sqlite_component["recipe"]).read_text())
    sqlite_source = args.root / ".cache/sources" / sqlite_component["source_directory"]
    sqlite_headers = args.objects / "sqlite-source"
    sqlite_headers.mkdir(parents=True, exist_ok=True)
    for name in sqlite_recipe["public_headers"]:
        shutil.copyfile(sqlite_source / name, sqlite_headers / name)
    sqlite_objects = compile_sources([sqlite_source / name for name in sqlite_recipe["sources"]],
                                     [*sqlite_recipe["flags"], "-I", sqlite_source], prefix="sqlite-")
    link(sqlite_recipe["install_name"], args.runtime / sqlite_recipe["output"].split("runtime/", 1)[1],
         [*sqlite_objects, system, math_image])
    curl_stage = args.objects / "curl-guest-source"
    curl_recipe, curl_sources, tls_sources, curl_flags, tls_flags, bridge_flags = prepare_curl_inputs(
        args.root, curl_stage, args.curl_source, args.mbedtls_source,
        {entry["name"]: entry for entry in sources_lock["components"]}, subprocess.check_call)
    tls_objects = compile_sources(tls_sources, tls_flags, prefix="guest-tls-")
    curl_objects = compile_sources([curl_stage / "lib" / path for path in curl_sources],
                                   curl_flags, prefix="guest-curl-")
    inet_bridge = compile_sources([args.root / "src/runtime/curl/inet_bridge.c"],
                                  bridge_flags, prefix="guest-curl-")
    curl_name = curl_recipe["install_name"]
    curl_image = link(curl_name, args.runtime / curl_name.lstrip("/"),
                      ["-compatibility_version", curl_recipe["compatibility_version"],
                       "-current_version", curl_recipe["current_version"],
                       *curl_objects, *tls_objects, *inet_bridge, system])
    curl_alias = curl_image.with_name("libcurl.dylib")
    if not curl_alias.is_symlink():
        curl_alias.symlink_to(curl_image.name)
    cups_source, cups_flags = cups_inputs(args.root, args.objects, args.mbedtls_source, args.zlib_source)
    cups_objects = compile_sources(cups_source, cups_flags, prefix="cups-")
    cups_tls_flags = ["-I", args.root / "src/runtime/curl", "-I", args.mbedtls_source/"include",
                      '-DMBEDTLS_CONFIG_FILE="mbedtls_config_guest.h"']
    cups_tls_objects = compile_sources(sorted((args.mbedtls_source / "library").glob("*.c")), cups_tls_flags, prefix="cups-tls-")
    link("/usr/lib/libcups.2.dylib", args.runtime/"usr/lib/libcups.2.dylib", ["-compatibility_version","2.0",
         "-current_version","2.4.20",*cups_objects,*cups_tls_objects,args.runtime/ICONV.lstrip("/"),zlib_image,math_image,system])
    # ColorSync/CoreGraphics share one MIT Little CMS color engine on x86_64,
    # where it is force-loaded as a static archive. The ARM slice gets the same
    # sources as a real image so every framework records one honest dependency.
    lcms_component = next(entry for entry in sources_lock["components"]
                          if entry["name"] == "lcms2")
    lcms_recipe = json.loads((args.root / lcms_component["recipe"]).read_text())
    lcms_source = args.root / ".cache/sources" / lcms_component["source_directory"]
    lcms_objects = compile_sources(
        [lcms_source / name for name in lcms_recipe["sources"]],
        [*lcms_recipe["flags"], "-I", args.root / "src/frameworks/ColorSync/compat",
         "-I", lcms_source / "include"], prefix="lcms2-")
    lcms_image = link("/usr/lib/liblcms2.dylib", args.runtime / "usr/lib/liblcms2.dylib",
                      [*lcms_objects, system])
    # The AppKit/Cocoa closure is part of the ARM runtime: VLC's main image has
    # strong LC_LOAD_DYLIB commands for both. Every host boundary the closure's
    # sources reach has a typed mine_host_arm64_* handler (or one registered
    # under its real import name) in src/arm64/runtime.cpp, so this link is the
    # strict closure check -- there is no -undefined dynamic_lookup escape.
    from build_graphemes import generate as generate_graphemes
    from build_suffixes import generate as generate_suffixes
    generate_graphemes(args.root, args.objects)
    generate_suffixes(args.root, args.objects)
    framework_images = build_arm64_frameworks(
        root=args.root, runtime=args.runtime, objects=args.objects,
        link=link, compile_sources=compile_sources, system=system,
        objc=objc_image, dispatch=dispatch_image, blocks=blocks_image,
        icu_source=icu_source, zlib_source=args.zlib_source,
        libxml2_source=args.libxml2_source, framework_tables=args.objects / "framework-tables",
        cxx_headers=cxx_headers, lcms_source=lcms_source,
        extra_libraries=[args.runtime / "usr/lib/libicucore.A.dylib",
                         args.runtime / "usr/lib/libxml2.2.dylib",
                         args.runtime / "usr/lib/libz.1.dylib", compression_image,
                         args.runtime / "usr/lib/libsqlite3.dylib",
                         args.runtime / "usr/lib/liblcms2.dylib",
                         args.runtime / ICONV.lstrip("/"),
                         args.runtime / "usr/lib/system/libsystem_m.dylib",
                         args.runtime / "usr/lib/system/libsystem_blocks.dylib",
                         args.runtime / "usr/lib/system/libdispatch.dylib"],
        host_stub=host, mbedtls_source=args.mbedtls_source, log=lambda message: print(message, flush=True),
        bootstrap=args.objects / "guest-bootstrap" if args.stage_swift_frameworks else None,
        stage_coredata=args.stage_coredata,
        swift_network=args.swift_network)

    compile_veclib(args.root, args.runtime, args.objects.parent / "veclib-arm64", args.clang, args.linker)

    # Runtime tools share their implementation with x86_64 and link only the
    # matching ARM images. The shell router discovers installed Mach-O tools.
    framework_root = args.runtime / "System/Library/Frameworks"
    vision_recipe = vision_recipe_for(args.root)
    # Both guest slices invoke the same native Linux inference worker.
    shared_inference = (args.runtime.parent / "System/Library/Frameworks/SoundAnalysis.framework/Resources"
                        if args.runtime.name == "arm64" else None)
    vision_detector = stage_detector(args.root, args.runtime, framework_root / "Vision.framework/Versions/A",
                                    vision_recipe, args.root / ".cache/downloads" / vision_recipe["archive"],
                                    shared_inference)
    for name, directory, framework in (("security", "bin", "Security"),
                                       ("hdiutil", "bin", "DiskArbitration"),
                                       ("ioreg", "sbin", "IOKit")):
        tool = args.runtime / "usr" / directory / name
        tool.parent.mkdir(parents=True, exist_ok=True)
        objects = compile_sources([args.root / "src/runtime/tools" / (name + ".m")],
            ["-I", objc_headers, "-fblocks", "-fno-objc-arc"], prefix="tool-" + name + "-")
        temporary = tool.with_suffix(".tmp")
        subprocess.run([*linker[:-1], "-e", "_main", *objects,
            framework_images["Foundation"], framework_images["CoreFoundation"],
            framework_root / (framework + ".framework/Versions/A/" + framework),
            objc_image, system, "-o", temporary], check=True)
        temporary.replace(tool)

    version_tool = args.runtime / "usr/bin/sw_vers"
    version_objects = compile_sources([args.root / "src/runtime/tools/sw_vers.c"], prefix="tool-")
    temporary = version_tool.with_suffix(".tmp")
    subprocess.run([*linker[:-1], "-e", "_main", *version_objects, system, "-o", temporary], check=True)
    temporary.replace(version_tool)

    manifest = {"schema": 1, "architecture": "arm64", "target": "arm64-apple-macos11",
                "runtime_origin": "Mine shared source frameworks and locked OSS runtimes",
                "compiler_resource_directory": str(resource_dir), "commands": link_commands,
                "vision_detector": vision_detector,
                "command_note": "Published link recipes normalize the temporary output to its atomically renamed final path.",
                "bootstrap_staging": str(args.objects / "guest-bootstrap") if args.stage_swift_frameworks else None}
    (args.objects / "build-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")


if __name__ == "__main__":
    main()
