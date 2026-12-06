#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Behavioral tests execute real compiler-produced Mach-O, including errors."""
import argparse
import datetime
from decimal import Decimal, localcontext
import json
import os
import plistlib
import bz2
import gzip
import hashlib
import zlib
import resource
import select
from pathlib import Path
import shutil
import socket
import struct
import subprocess
import tempfile
import time
from wayland_fixture import test_compositor
from archive_fixture import keyed_sample, nib_sample, storyboard_sample
from network_fixture import servers as http_servers

def with_export_trie(original, trie):
    # Replace only the existing export range of a locally built thin 64-bit Mach-O.
    image = bytearray(original)
    pos = 32
    for _ in range(struct.unpack_from('<I', image, 16)[0]):
        kind, size = struct.unpack_from('<II', image, pos)
        if kind in (0x22, 0x80000022, 0x80000033):
            field = pos + (8 if kind == 0x80000033 else 40)
            offset, capacity = struct.unpack_from('<II', image, field)
            if capacity:
                assert len(trie) <= capacity
                image[offset:offset + len(trie)] = trie
                struct.pack_into('<I', image, field + 4, len(trie))
                return image
        pos += size
    raise AssertionError('missing export range in fixture')


def task_after_launcher_replacement(mine, build):
    runtime = build / 'runtime'
    # An executable file descriptor keeps the old launcher available after
    # replacement. The task fixture gives its guest child a fresh environment,
    # so that child can only find the runtime from the launcher's --runtime.
    env = dict(os.environ, MINE_RUNTIME=str(runtime))
    with tempfile.TemporaryDirectory(prefix='mine-task-launcher-', dir=build) as directory:
        launcher = Path(directory) / 'mine'
        shutil.copy2(mine, launcher)
        normalizer = mine.with_name('mine-exec-normalize')
        shutil.copy2(normalizer, launcher.with_name(normalizer.name))
        with launcher.open('rb') as image:
            launcher.unlink()
            fd = image.fileno()
            return subprocess.run([f'/proc/self/fd/{fd}', 'run', '--runtime', runtime,
                                   build / 'probes/foundation_task'], env=env, pass_fds=(fd,),
                                  capture_output=True, text=True, timeout=12)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mine', type=Path, required=True)
    parser.add_argument('--build', type=Path, required=True)
    args = parser.parse_args()
    # Ownership-violation probes deliberately trap; do not leave core files.
    resource.setrlimit(resource.RLIMIT_CORE, (0, resource.getrlimit(resource.RLIMIT_CORE)[1]))
    mine = args.mine.resolve()
    build = args.build.resolve()
    results = []
    def invoke(name, arguments, code=0, output=None, error=None, stderr=None, environment=None):
        start = time.monotonic()
        env = dict(os.environ, MINE_RUNTIME=str(build / 'runtime'))
        env.update(environment or {})
        p = subprocess.run([str(mine), *map(str, arguments)], text=True, capture_output=True, env=env, timeout=12)
        ok = p.returncode == code and (output is None or p.stdout == output)
        if stderr is not None:
            ok = ok and p.stderr == stderr
        if error is not None:
            ok = ok and any(json.loads(line).get('error') == error for line in p.stderr.splitlines() if line.startswith('{'))
        results.append({'name': name, 'passed': ok, 'exit_code': p.returncode, 'stdout': p.stdout,
                        'stderr': p.stderr, 'seconds': round(time.monotonic() - start, 4)})
        if not ok:
            raise AssertionError(f'{name}: expected exit {code}, stdout {output!r}, error {error!r}; got {p.returncode}, {p.stdout!r}, {p.stderr!r}')
        return p
    probe = build / 'probes'
    completed = False
    try:
        doctor = json.loads(invoke('doctor', ['doctor']).stdout)
        assert doctor['syscall_supervision'] and doctor['runtime_present']
        assert doctor['cocoa_frameworks']['Foundation'] and doctor['cocoa_frameworks']['AppKit']
        start = time.monotonic()
        task = task_after_launcher_replacement(mine, build)
        expected_task = 'foundation-task:Mach-O child PID signals exit pipes native helper cwd environment\n'
        ok = task.returncode == 0 and task.stdout == expected_task and not task.stderr
        results.append({'name': 'task_after_launcher_replacement', 'passed': ok, 'exit_code': task.returncode,
                        'stdout': task.stdout, 'stderr': task.stderr, 'seconds': round(time.monotonic() - start, 4)})
        assert ok, f'replaced launcher task failed: {task.returncode}, {task.stdout!r}, {task.stderr!r}'
        cases = {
            'sound_pasteboard': ('sound-pasteboard:unique isolation valid invalid raw-type legacy-write protocol multi-item roundtrip metadata and samples\n', [], 0),
            'status_custom_view': ('custom-row:cache dirty-during-draw exception-retry scaled-flipped-input capture disabled no-view-key fixed-flex-width hierarchy\n', [], 0),
            'files_reference': ('files:3574 checks real80/148/44 ABI volume4 UTF8 symlink-copy rename delete no-read EVTONLY metadata EBADF dedup concurrent canaries explicit limits\n', [], 0),
            'hello': ('Hello from Mach-O\n', ['argument'], 0),
            'linked': ('library:init\nlinked:42\nmain:atexit\nlibrary:fini\n', [], 0),
            'chained': ('library:init\nlinked:42\nmain:atexit\nlibrary:fini\n', [], 0),
            'tls': ('library:init\ntls:isolated\nlibrary:fini\n', [], 0),
            'callback': ('callback:sorted\n', [], 0),
            'weak': ('weak:absent\n', [], 0),
            'dynamic': ('plugin:init\nplugin:fini\ndynamic:73\n', [], 0),
            'errors': ('errno:EBADF\n', [], 0),
            'direct': ('direct:darwin\n', [], 0),
            'unknown_syscall': ('', [], 0),
            'exit': ('exit:atexit\n', [], 37),
            'images': ('images:added-before-init\nplugin:init\nplugin:fini\nimages:enumerated\n', [], 0),
            'reexport_main': ('library:init\nreexport:42\nlibrary:fini\n', [], 0),
            'synchronization': ('sync:1000 timeout:60 recursive:errorcheck\n', [], 0),
            'setjmp_runtime': ('setjmp: 46 checks; Darwin contexts masks nested threads signals and FP state passed\n', [], 0),
            'thread_exit': ('threads:process-exit\n', [], 0),
            'thread_lifecycle': ('thread:identity-gs cleanup:lifo tsd:4-rounds\n', [], 0),
            'thread_keys': ('keys:reuse-cleared capacity:bounded-exhaustion\n', [], 0),
            'main_thread_exit': ('main:cleanup\nmain:tsd\nmain:joined\nprocess:atexit\n', [], 0),
            'thread_once': ('once:8-threads exit:retry\n', [], 0),
            'thread_attributes': ('attrs:stack-guard detach:cleanup\n', [], 0),
            'thread_cancel': ('cancel:condition timed disabled join cleanup\n', [], 0),
            'poll_cancel': (None, [], 0),
            'poll_interrupt': (None, [], 0),
            'network_ifaddrs': (None, [], 0),
            'network_select': (None, [], 0),
            'network_select_unlimited': (None, [], 0),
            'keyed_archive_writer': (None, [], 0),
            'archive_null': ('archive-null:literal nil-marker strings preserve typed values\n', [], 0),
            'guest_identity': (None, [], 0),
            'network_interfaces': (None, [], 0),
            'thread_rwlock': ('rwlock:parallel-readers exclusive-writer attributes:private\n', [], 0),
            'condition_notification': ('condition-notification-ok\n', [], 0),
            'mach_semaphores': ('mach-semaphores:count fifo cross-thread destroy errors\n', [], 0),
            'media_posix': ('media-posix:TCP UDP numeric IPv4 IPv6 errno glob append offsets callbacks cleanup\n', [], 0),
            'audio_converter': ('audio-converter:PCM pull EOF saturation properties layouts size errors unsupported formats\n', [], 0),
            'appkit_event_pump': ('appkit-event-pump:blocks timers autorelease returned-event shared-window-tracking\n', [], 0),
            'event_batch': ('event-batch:ordered text/actions real bitmap paints deferred block timer dispatch stop abort modal-session\n', [], 0),
            'gpu_draw_batch': ('gpu-draw-batch:AppKit1x2x pixels queued with guest CGL preserved; barriers cancel errors windows and owner\n', [], 0),
            'unwind_compact': ('unwind:compact cross-dylib backtrace cursor\n', ['compact'], 0),
            'unwind_dwarf': ('unwind:dwarf cross-dylib backtrace cursor\n', ['dwarf'], 0),
            'backtrace_compact': ('backtrace:compact private-symbols cross-dylib threads bounded-output\n', [], 0),
            'backtrace_dwarf': ('backtrace:dwarf private-symbols cross-dylib threads bounded-output\n', [], 0),
            'diagnostics_runtime': ('diagnostics:image-local annotations pointer-lifetime hidden-archive\n', ['basic'], 0),
            'asl_query': ('diagnostics:ASL queries grouped filters and owned response\n', [], 0),
            'exceptions_compact': ('exceptions:cross-dylib rethrow destructors rtti threads\n', [], 0),
            'exceptions_dwarf': ('exceptions:cross-dylib rethrow destructors rtti threads\n', [], 0),
            'cxx_runtime': ('cxx:static-retry threads aligned-new bad-alloc demangle\nstatic:destroyed\n', [], 0),
            'cxx_exception_lifetime': ('exceptions:primary-refcount cross-thread nested pointer-adjustment\n', [], 0),
            'dynamic_noload': ('plugin:init\nplugin:fini\nnoload:lookup retain unload\n', [], 0),
            'dyld_modules': ('dyld-modules:bundle link private lookup error unload and pin\n',
                             [probe / 'libraries/module-fixture.bundle'], 0),
            'cxx_c_support': ('c-support:alignment errno strings time thread-ports\n', [], 0),
            'locale': ('locale:darwin-layout categories rollback numeric unicode thread-isolation\n', [], 0),
            'rune_mask': ('rune-mask:existing-narrow-wide-difference E9 narrow=0 wide=1 rune=1\nrune-mask:1684 checks 11 class bits ASCII Unicode current/thread locale negative-runes\n', [], 0),
            'playlist_strings': ('playlist-strings:13146 checks bounded overlap NUL guard-page empty fields identity high-byte delimiters\n', [], 0),
            'osatomic_add': ('osatomic-add:100021 checks return-new wrap 4-thread100000unique 10000-publications\n', [], 0),
            'nrand48': ('nrand48:331028 checks host vectors limb-carry oracle caller state bounds errno and independent streams\n', [], 0),
            'multibyte': ('multibyte:utf8-boundaries split-state invalid-sequences byte-locale buffer-limits\n', [], 0),
            'filesystem': ('filesystem:inode64 flags links directory times copy-offsets cleanup\n', [], 0),
            'directory_rewind': ('directory-rewind:SDK INODE64 legacy EOF seek fdopendir independent threads ownership\n', [], 0),
            'streams': ('streams:buffering positioning eof ungetc wide-locale recursive-locks\n', [], 0),
            'stdio_scan': ('stdio-scan: 146 checks; FILE remaining bytes/pipe EOF/va-list/locale and legacy MB_CUR_MAX data passed\n', [], 0),
            'stdio_tempnam': ('tempnam:owned malloc names absent fullprefix directories bounds threads\n', [], 0),
            'file_acl': ('file-acl: UUID roundtrip, fd access ACL, unsupported ACE leaves policy intact\n', [], 0),
            'popen_close': ('popen-close:70 checks real read/write FILE shell status signals environment locale invalid-stream close and reap passed\n', [], 0),
            'system_command': ('system-command:46 checks shell status signals CRT environment concurrent progress and child ownership\n', [], 0),
            'locale_format': ('format:locale-explicit multibyte wide scanf allocation long-double\n', [], 0),
            'process_wait': ('process:stack guard signal delivery wait stop continue termination\n', [], 0),
            'sysctl_hardware': ('sysctl-hardware:nine keys widths host facts MIB coherence atomic short reads NULL queries readonly errors legacy process\n', [], 0),
            'pdf_signals': ('pdf-signals:32 real renders; ignored/no-wait/reaped children; malformed/page errors preserved\n', [], 0),
            'calendar_timegm': ('timegm: 129 checks; UTC epoch/valid minus-one, leap normalization, TZ and locale independence, tm56/offset40 passed\n', [], 0),
            'socket_error': ('socket-error:172 checks ready connect refused clear translated partial null acceptconn\n', [], 0),
            'socket_messages': ('socket-messages:tcp udp vectors peek remaining short-write flags errors unsupported-control eof\n', [], 0),
            'runtime_support': ('support:darwin-errors calendar raw-clock secure-random int128\n', [], 0),
            'math_runtime': ('math:binary64 trig huge-reduction powers rounding signed-zero subnormal ieee-exceptions\n', [], 0),
            'math_finite': ('math-finite:163840 checks external double ABI IEEE754 zero subnormal normal infinity NaN signs and errno\n', [], 0),
            'math_llround': ('llround: 69828 checks; four-mode half-away integer-bit oracle, signed limits/subnormal/NaN/Inf FE_INVALID; upstream-fractional-FE_INEXACT=1\n', [], 0),
            'math_ldexpl': ('ldexpl80:12036 checks 64bit-significand extended-range subnormal signedzero NaN Inf four-rounding flags stack-ABI\n', [], 0),
            'timezone_runtime': ('timezone:globals utc posix-dst local-roundtrip crt-environment bounded-strings\n', [], 0),
            'cf_system_support': ('cf-system:bounded-strings search locale-stream section-records raw-clocks interrupted-wait\n', [], 0),
            'accounts_runtime': ('accounts:darwin-layout caller-storage errors concurrent-borrowed-storage group-enumeration hostname file-owner\n', [], 0),
            'c_cleanup_compact': ('c-cleanup:source-personality dwarf-c cross-dylib normal-return cpp-exception lifo threads\n', [], 0),
            'c_cleanup_dwarf': ('c-cleanup:source-personality dwarf-c cross-dylib normal-return cpp-exception lifo threads\n', [], 0),
            'foundation_pool': ('foundation-pool:objc4 nested-scopes explicit-receiver repeated-release weak thread-exit\n', [], 0),
            'foundation_strings': ('foundation-strings:literals utf16 utf8 embedded-nul mutation subclass exceptions\n', [], 0),
            'foundation_values': ('foundation-values:darwin-types aggregate-layout struct-return hit-edges boxed-bytes bounds\n', [], 0),
            'appkit_events': ('appkit-events:custom mouse tracking key payload-lifetime responder invalid-kind\n', [], 0),
            'appkit_application': ('appkit-application:launch dispatch-main masks peek action flipped-hit resize detach stop\n', [], 0),
            'objc_cocoa_forward': ('objc-cocoa-forward:class instance registers stack varargs stret signatures exception\n', [], 0),
            'foundation_thread': ('foundation-thread:worker-first main-identity tsd selector-target block-lifetime sleep\n', [], 0),
            'mutable_array_sort': ('mutable-array-sort:selector stable duplicates identity empty ownership throw-atomicity\n', [], 0),
            'foundation_collections': ('foundation-collections:literals key-copy enumeration mutation snapshots thread-dictionary\n', [], 0),
            'cf_proxy_snapshot': ('proxy snapshot: independent copies, borrowed values, explicit retain and UTF-8 bounds\n', [], 0),
            'coreaudio': ('coreaudio:default device property metadata\n', [], 0),
            'opengl_context': ('opengl-context:real RGBA framebuffer shared texture thread isolation locks profiles and errors\n', [], 0),
            'opengl_surface': ('opengl-surface:nv12 padded Y/UV pixels retained surface unpack-state errors\n', [], 0),
            'display_link': ('display:geometry gray color and display link ABI\n', [], 0),
            'status_item': ('status:item visibility menu and lifetime\n', [], 0),
            'toolbar': ('toolbar:delegate items window layout selection validation actions and stepper bounds\n', [], 0),
            'window_toolbar_semantics': ('toolbar-native-semantics:empty image absent-image custom metrics top-edge descriptor restore visibility fullsize\n', [], 0),
            'control_content_layout': ('content-layout:string cell-object attributed numeric shrink neighbour reflow copied values\n', [], 0),
            'view_reparent_layout': ('reparent-layout:pending intrinsic content preserved at clean parent attachment\n', [], 0),
            'secure_shadow': ('drawing:masked password editor and clipped shadow state\n', [], 0),
            'desktop_services': ('desktop:process identity and sound category\n', [], 0),
            'pasteboard': ('pasteboard:declared types data and ownership\n', [], 0),
            'outline': ('outline:playlist hierarchy selection disclosure and view cells\n', [], 0),
            'text_layout': ('text:wrap glyph mapping containers edits and paragraph alignment\n', [], 0),
            'cocoa_compatibility': ('cocoa-compatibility: split resize and scroll geometry, text input coordinates and edit validation\n', [], 0),
            'perf_text_preparation': ('text-preparation: font key distinctions, live popup captions, inline/overflow clusters, replacements, attachments, edits, options; fingerprint=e847b7ee8851d61a\n', ['check'], 0),
            'textview_wrapping': ('textview-wrap:44037 checks content wrapping pixels 1x2x archive text web resize edits caret field-editor and lifetime\n', [], 0),
            'appkit_image': ('image:focus drawing independence crop and image view\n', [], 0),
            'appkit_hidpi': ('appkit-hidpi:physical 1x/2x canvas clip flipped image group-alpha logical input\n', [], 0),
            'tab_nib': ('tab-nib:cyclic owners item-first selected content font type focus layout\n', [], 0),
            'nib_awake_identity': ('nib-awake-identity:aliases equal-distinct owner-present-absent order snapshot lifetime skips\n', [], 0),
            'control_input': ('control-input:label and transparent row forward without drag; editable/selectable retain editor; background drag; logical 1x/2x resized\n', [], 0),
            'number_formatter_archive': ('number-formatter-archive:modern nib fields ICU patterns symbols bounds integer parsing and copy\n', [], 0),
            'legacy_formatter': ('legacy-formatter:1000 default zero positive negative format archive copy parse;1040 percent unchanged\n', [], 0),
            'key_view': ('key-view:nonretaining links reverse hidden disabled cycles and detached views\n', [], 0),
            'nib_bindings': ('nib-bindings:archived connectors owner initial two-way transform continuous formatter validation unbind\n', [], 0),
            'array_controller': ('array-controller:ordered content selection editor-veto child-KVO old-new detach lifetime column values and archived bindings\n', [], 0),
            'popup_archive': ('popup-archive:169 checks menu identity selected item legacy index pullsDown flags and tracked action\n', [], 0),
            'matrix_archive': ('matrix-archive:9 authored archives modes selection identity geometry and radio pointer actions\n', [], 0),
            'matrix_replace': ('matrix-replace:52 checks row insertion slot identity selection ownership redraw and tracking cancellation\n', [], 0),
            'action_cell_archive': ('action-cell-archive:102 checks tagged action subclasses signed defaults copy and matrix selection identity\n', [], 0),
            'box_title': ('box-title:preserve solved content for same-height title/font; empty reserve font-height frame and title-position update geometry\n', [], 0),
            'window_chrome': ('window-chrome:titlebar native height 1x/2x title traffic lights content coordinates actions style fullscreen\n', [], 0),
            'box_paint': ('box-paint:clear preserves parent translucent source-over rounded corners 1x/2x\n', [], 0),
            'tab_geometry': ('tab-geometry:native bezel insets centered hit regions sizes transparent borderless and stable layout\n', [], 0),
            'button_cells': ('button-cells:archived flags types state copy; 1x/2x checkbox radio rounded borderless disabled image pixels; toggle mixed radio actions; control-size alignment baselines\n', [], 0),
            'alert_geometry': ('alert-geometry:public native size-zero-insets baselines footer short-horizontal long-vertical font-preserved layout-idempotent generic-unchanged\n', [], 0),
            'button_attributed_title': ('button-attributed-title:copy attributes font color single-underline size alternate plain-reset lifetime 1x2x flipped\n', [], 0),
            'disclosure_buttons': ('disclosure:192 pixel renders off-on LTR-RTL flipped 1x2x placeholder real alternate images disabled borderless transparent toggle actions\n', [], 0),
            'button_image_scaling': ('button-image-scaling-layout:archive copy runtime redraw text positions; 128 exact existing-image-cell pixel oracles 1x/2x CPU/GPU four modes tiny large aspect flipped\n', [], 0),
            'menu_archive': ('status-menu-metadata:authored identity real view outlet separators copy autoenable and explicit disabled preserved\n', [], 0),
            'status_menu_popup': ('status-menu-popup:real original view buttons mouse actions repeated tracking hierarchy frame root-window replacement removal lifetime\n', [], 0),
            'alignment_rect': ('alignment-rect:default insets inverse frame conversion parent orientation bounds independence negative fractional\n', [], 0),
            'layout_spacing': ('layout-spacing:archived symbolic sibling8 container20 required duplicate and explicit override\n', [], 0),
            'combo_box': ('combo-box:archive items copy datasource editable completion keyboard mouse menu notifications target action\n', [], 0),
            'layout_alignment': ('layout-alignment:frame insets intrinsic dimensions centers first last baselines bounds scaling\n', [], 0),
            'image_uniform': ('image-uniform:1512 exact all255-mask comparisons fractional dst/transform opaque/translucent/clear stretch cap tile flips clips copy over half-alpha 1x/2x; nonuniform preserved\n', [], 0),
            'gradient': ('gradient:stops linear path clipping and offset radial fill\n', [], 0),
            'font_panel': ('fonts:traits families and panel action\n', [], 0),
            'animation_context': ('animation:group timing replacement and opacity\n', [], 0),
            'view_animation': ('view-animation:timed fade pixels frame chaining stop progress delegate and blocking loop\n', [], 0),
            'workspace': ('workspace:volume metadata application lookup and desktop service contracts\n', [], 0),
            'calendar_allocator': ('calendar:ICU leap year timezone day ordinals and real CF system allocations\n', [], 0),
            'foundation_services': ('foundation-services:hex scanning assertion failure literal commands and explicit OSA unavailability\n', [], 0),
            'defaults_controller': ('defaults-controller:Sparkle KVO binding persistence staged save revert and editor veto\n', [], 0),
            'legacy_download': ('download:owner-thread file lifecycle destination and cancellation\n', [], 0),
            'xml_document': ('xml:Sparkle appcast XPath namespaces attributes immutable DOM lifetime and parse errors\n', [], 0),
            'invocation': ('invocation:Sparkle BOOL calls scalar registers stack floats retained arguments blocks and exceptions\n', [], 0),
            'sparkle_support': ('sparkle-support:CF forwarding bundle UTI constants preferences persistence and Finder alias metadata\n', [], 0),
            'layer_tree': ('quartz:hosted layer hierarchy nested display transaction\n', [], 0),
            'script_target': ('scripting:lookup and process state\n', [], 0),
            'webview': ('webview:frame ownership document replacement\n', [], 0),
            'web_archive': ('web archive: resources, nested frames, and keyed coding\n', [], 0),
            'security_encoding': ('security encoding: Base32 and Base64 round trips\n', [], 0),
            'keychain_callbacks': ('keychain callbacks: registration run loop, ordering, masks and removal\n', [], 0),
            'accessibility_client': ('accessibility client: AppKit tree, coordinates, attribute reads and writes\n', [], 0),
            'finder_sync': ('finder sync: scoped menu, action delivery, and selection cleanup\n', [], 0),
            'iokit_matching': ('iokit:retained matching dictionaries and MacRoman BSD names\n', [], 0),
            'iokit_registry': ('iokit-registry:live sysfs matches properties iterator ownership Mach rights and unsupported clients\n', [], 0),
            'power_assertions': ('power:validation inactive assertions and ownership\n', [], 0),
            'cf_bundle_version': ('cf-bundle:real plist versions BCD stages numeric values and invalid formats\n', [], 0),
            'capture_devices': ('capture:enumerated input endpoints and default\n', [], 0),
            'carbon_load': ('carbon:strong dependency loaded; unknown symbol rejected\n', [], 0),
            'cocoa_umbrella': ('cocoa-umbrella:AppKit Foundation reexports and client calls\n', [], 0),
            'cf_constant_strings': ('cfstrings:shared class ascii utf16 embedded-nul retain utf8\n', [], 0),
            'cf_nsrunloop': ('cf-nsrunloop:identity delivery coalescing nested-stop timeout invalidation\n', [], 0),
            'cf_text_values': ('CF subtitles:number/string/UTF32/NoCopy/URL/attributed checks=95\n', [], 0),
            'cf_dictionary': ('cf-dictionary: 79 checks; raw/custom ownership, copies and Foundation interoperability passed\n', [], 0),
            'cf_number_cache': ('cfnumber-cache: signed -1..12 cross-type identity/ownership/threads, uncached boundaries and distinct float storage passed\n', [], 0),
            'cg_font_data': ('CG font data:checks=35 real provider font/table/name/owned face and transformed path callbacks\n', [], 0),
            'iosurface_storage_contract': ('{\"checks\":2084,\"failures\":0,\"GPU_device_created\":false,\"formats\":[\"BGRA\",\"RGBA\",\"NV12\"]}\n', [], 0),
            'pixel_transfer': ('pixel-transfer:2361 checks same-size NV12 planes odd sizes padding metadata snapshot alias invalid lifecycle passed\n', [], 0),
            'runloop_fairness': ('runloop-fairness:mode-isolation source0-order returnAfterSource observer-wait-pairs stop oneshot-rearm\n', [], 0),
            'runloop_dispatch_wake': (None, ['idle'], 0),
            'cf_file_descriptor': ('cf-file-descriptor: readiness, rearm, cancellation and ownership\n', [], 0),
            'cf_message_port': ('cf-message-port: request, out-of-line reply, dispatch and invalidation\n', [], 0),
            'apple_event_build': ('apple-event-build: typed records, FSRef alias, substitutions and syntax rollback\n', [], 0),
            'runloop_dispatch_nested': (None, [], 0),
            'cfrunloop_probe': (None, [], 0),
            'foundation_runloop': ('foundation-runloop:number-precision date modes timers delayed-cancel cross-thread-wake\n', [], 0),
            'foundation_notifications': ('foundation-notifications:weak filters reentrant-removal queued-delivery dependencies main-queue\n', [], 0),
            'foundation_storage': ('foundation-storage:overlap base64 atomic-file errors sets ranges enumerators sort\n', [], 0),
            'foundation_observing': ('foundation-observing:typed-kvc nested-rebind dependent prior initial indexed teardown\n', [], 0),
            'foundation_text': ('foundation-text:unicode formats regex locale uuid root-proxy\n', [], 0),
            'foundation_serialization': ('foundation-serialization:json plist binary XML openstep cycles numbers unicode\n', [], 0),
            'appkit_controls': ('appkit-controls:binding feedback transformation menu action shaped-font\n', [], 0),
            'appkit_layout': ('appkit-layout:anchors inequalities priorities resize fitting visual-format ownership; generated required-constraint conflict recovery; 768 translated spring/strut oracle comparisons; callback invalidations and exception retry\n', [], 0),
            'scroll_autohide': ('scroll-autohide:12 scenarios flexible fixed overlay header scaled-bounds changes and stable layout\n', [], 0),
            'scroll_coordinate_semantics': ('scroll-coordinate-semantics:native frame resizing bounds scaling reset clip clamp origin flipped and deferred autohide\n', [], 0),
            'foundation_netservices': ('foundation-netservices:TXT binary defaults copied identity array broadcasts\n', [], 0),
            'inet_ntop_cxx': ('inet-ntop-cxx:Darwin IPv4 IPv6 errors C linkage\n', [], 0),
            'foundation_urls': ('foundation-urls:unicode planes paths RFC3986 relatives percent query-items file-urls\n', [], 0),
            'foundation_archive': ('foundation-archive:class filtering identity cyclic references invalid archives\n', [], 0),
            'decimal_archive': ('decimal-archive:exact limbs endian exponent sign compact secure alias malformed data\n', [], 0),
            'locale_archive': ('locale-archive:exact empty identifiers canonical ICU fields formatter secure malformed archives\n', [], 0),
            'foundation_attributes': ('foundation-attributes:utf16 runs mutable proxy edits longest ranges descriptor sorting\n', [], 0),
            'attributed_archive': ('attributed-archive:keyed unicode mutable styled runs varints copy secure malformed original attributes\n', [], 0),
            'html_import': ('html-import:paragraphs unicode whitespace styled runs fonts colors links underline mutable encoding metadata lifetime\n', [], 0),
            'text_hard_breaks': ('text-hard-breaks:LF line-separator paragraph-separator sizing 1x2x pixels field view caret indexing\n', [], 0),
            'foundation_predicate': ('foundation-predicate:typed substitutions Unicode comparisons quantifiers regex short-circuit\n', [], 0),
            'foundation_formatters': ('foundation-formatters:decimal ABI exact arithmetic rounding ICU numbers dates zones DST\n', [], 0),
            'foundation_graphemes': ('foundation-graphemes:emoji ZWJ flags combining marks UTF16 boundaries\n', [], 0),
            'foundation_task': ('foundation-task:Mach-O child PID signals exit pipes native helper cwd environment\n', [], 0),
            'foundation_network': ('foundation-network:request snapshots headers cookies public suffixes file transport\n', [], 0),
            'foundation_appleevent': ('foundation-appleevent:typed descriptors nested lists records dispatch suspension replies\n', [], 0),
            'foundation_distributed': ('foundation-distributed:peer process session filters queue suspension coalescing flush\n', [], 0),
            'foundation_streams': ('foundation-streams:short JSON writes buffers files plist errors C strings local URL scope\n', [], 0),
            'hud_window': ('hud-window:15391 checks native defaults context-specific clear and table source-over CPU 1x2x maxerror0\n', [], 0),
            'table_alternating_appearance': ('table-alternating:13378 checks light/dark/vibrant literal text contrast 1x2x context selection transparent base CPU\n', [], 0),
            'segmented_layout': ('segmented-layout:6720 checks preferred content widths explicit mix text pixels tracking and intrinsic invalidation 1x2x\n', [], 0),
            'appkit_nib': ('appkit-nib:keyed nib real controls outlets actions awakening independent instances\n', [], 0),
            'main_menu_presentation': ('main-menu: 171 checks; authored headless nested/model/events/actions/drawing/modal/lifetime passed; host popup not exercised\n', [], 0),
            'view_focus_ring': ('view-focus-ring: 2899 checks; state, table/outline inheritance, geometry and None pixels 1x/2x passed; Exterior renderer outside scope\n', [], 0),
            'segmented_archive': ('segmented-archive:171 checks labels width tag enabled selection tracking style copy and real control actions\n', [], 0),
            'tab_action': ('tab-action:22 checks native sender priority real action and content switch\n', [], 0),
            'slider_keys': ('slider-keys:1280 checks native-backed keyboard values actions modifiers orientation and alt increment\n', [], 0),
            'slider_archive': ('slider-archive:vertical ticks snapping continuous actions and superclass enabled-size-tag survive decode and copy\n', [], 0),
            'slider_metrics': ('slider-metrics:16 native size orientation tick groups preserve natural thickness and unconstrained travel\n', [], 0),
            'main_menu_nib': ('help-menu:retain replace self-assignment nil dealloc independent-main localized-archive-role outlet-before-awake real-action\n'
                              'main-menu-nib:named registration before awake retained menu ordinary isolation key dispatch validation\n', [], 0),
            'nib_resources': ('nib-resources:ICNS PNG RGB masks standard symbols bundle scope and checkbox radio sources\n', [], 0),
            'nib_layout': ('nib-layout:archived constraints V2 attributes multiplier priorities ownership and solved frames\n', [], 0),
            'table_templates': ('table-templates:embedded nib factory distinct outlets actions constraints parent bundle and reuse\n', [], 0),
            'table_collaborators': ('table-collaborators:record defaults then explicit outlets before awake real datasource rows and values\n', [], 0),
            'table_header': ('table-header:56 checks real column tracking delegate model reorder indicators and highlight pixels 1x2x\n', [], 0),
            'sort_indicators': ('sort-indicators:34 checks named owned symbols up down and header switch pixels 1x2x\n', [], 0),
            'open_control_metrics': ('open-control-metrics:tab top12 other margins20 native alignment regular disclosure13 empty-title image-state invariance\n', [], 0),
            'table_corner': ('table-corner:default header drawing archived shared identity legacy overlay hidden replace cleanup\n', [], 0),
            'search_field': ('search-field:shared editor immediate delayed whole-string cancel buttons direction and drag type metadata\n', [], 0),
            'window_state': ('window-state:restoration opt-out real autosave collision menu lifecycle and mouse motion policy\n', [], 0),
            'window_validation': ('window-validation:21 checks inherited default validation target resolution and unavailable undo redo\n', [], 0),
            'window_template_flags': ('window-template-flags:present missing release bit runtime setter strong outlet top-level close lifetime\n', [], 0),
            'window_layout': ('window-layout:14 native priority phases translated independent roots intrinsic sizes archived axis priorities\n', [], 0),
            'appkit_appearance': ('appearance:inheritance named matching tint mask and active state\n', [], 0),
            'appkit_controllers': ('appkit-controllers:lazy nib window ownership view loading responder layout\n', [], 0),
            'window_controller_autosave': ('controller-autosave:44 checks lazy copy replacement handoff persistence clear lifetime\n', [], 0),
            'appkit_widgets': ('appkit-widgets:slider tracking segments stack constraints visibility box progress\n', [], 0),
            'appkit_editing': ('appkit-editing:field editor composition graphemes validation actions notifications\n', [], 0),
            'textfield_rich_policy': ('textfield-rich-policy:copy flag rich selection insertion continuous commit validation abort formatter plain reuse\n', [], 0),
            'appkit_popup': ('appkit-popup:menu model keyboard selection disabled items cancel close\n', [], 0),
            'appkit_paths': ('appkit-paths:cubic extrema affine inversion flatten winding dashed path copying\n', [], 0),
            'appkit_table': ('appkit-table:scroll geometry visible row reuse headers selection cell drawing\n', [], 0),
            'panel_table_actions': ('panel-table-actions:56 checks location Return commits/navigates before default Save; row selection action/filter/veto/notification/outline and archived flags passed\n', [], 0),
            'appkit_views': ('appkit-views:tab delegates content focus split dragging matrix identity selection actions\n', [], 0),
            'foundation_files': ('foundation-files:descriptors pipe tree symlink no-overwrite move attributes\n', [], 0),
            'foundation_bundle': ('foundation-bundle:metadata localized-strings main-image XDG defaults suites persistence\n', [], 0),
            'appkit_responder': ('appkit-responder:nonowning-chain override action-command mouse forwarding swizzle control/menu equivalents ordinary-key fallback\n', [], 0),
            'cxx_library': ('libcxx:containers exceptions charconv format regex locale random chrono\n', [], 0),
            'cxx_threads': ('libcxx:threads barrier atomic-wait futures exceptions stop-token timeout\n', [], 0),
            'unfair_lock': ('unfair:contention inline-owner recursive try-unlock errno\n', [], 0),
            'allocation': ('allocation:ownership alignment zones statistics custom-callbacks concurrent-lifetime\n', [], 0),
            'mach_threads': ('mach:live-registers concurrent-sampling sleep port-references dead-names task-list\n', [], 0),
            'mach_vm': ('mach-vm:zero-fill fixed-collision overwrite partial-release concurrency boundaries\n', [], 0),
            'vm_remap': ('vm-remap:shared-alias copy-isolation permissions offsets executable-text concurrent-syscalls\n', [], 0),
            'dyld_metadata': ('dyld:sections slide address-ownership readonly-vm sdk no-shared-cache\n', [], 0),
            'dyld_metadata_modern': ('dyld:sections slide address-ownership readonly-vm sdk no-shared-cache\n', ['modern'], 0),
            'dyld_visibility': ('dyld:local visibility promotion first-handles reexports weak-coalescing\n', [], 0),
            'blocks': ('blocks:stack global heap-copy nested byref-forwarding signature stret allocation-failure\n', [], 0),
            'blocks_ownership': ('blocks:cross-dylib cpp-captures exceptions rr2-ownership concurrent-last-release\n', [], 0),
            'block_trampolines': ('block-trampolines:upstream-assembly remapped-text independent-data registers stack stret\n', [], 0),
            'thread_names': ('threads:names63 truncation kernel-name identity ever-threaded\n', [], 0),
            'signals_semaphores': ('signals:darwin-numbers mask-inheritance thread-relay semaphores timeouts cancel errors\n', [], 0),
            'dispatch_ownership': ('dispatch:cpp-capture last-release worker-tlv local-exception\n', [], 0),
            'objc_runtime': ('objc:classes categories protocols dispatch-abi swizzle resolve forward dynamic-class dlopen\n', [], 0),
            'objc_arc': ('objc:arc weak cxx-destruct exception finally weak-table-growth\n', [], 0),
            'objc_threads': ('objc:threads initialize-once recursive-synchronized exception-unlock autorelease-tsd\n', [], 0),
            'objc_exceptions_compact': ('objc:exceptions cross-dylib typed-catch rethrow finally cpp-destructors mixed-unwind\n', [], 0),
            'objc_exceptions_dwarf': ('objc:exceptions cross-dylib typed-catch rethrow finally cpp-destructors mixed-unwind\n', [], 0),
            'objc_blocks_mrc': ('objc-block:manual early-load concrete-storage stack-global heap-copy association autorelease\n', [], 0),
            'objc_blocks_arc': ('objc-block:arc captures copy-property weak-block byref strong-weak nested destruction\n', [], 0),
            'objc_blocks_threads': ('objc-block:concurrent-weak last-owner dispatch-captures worker-autorelease\n', [], 0),
            'objc_block_imp': ('objc-block:imp captured-object method-message lookup removal multipage-reuse register-stack stret\n', [], 0),
            'dispatch_objc_arc': ('dispatch-objc:early-load arc queue-group-semaphore-data weak lifetime work-item-pools\n', [], 0),
            'dispatch_objc_mrc': ('dispatch-objc:mrc shared-c-objc-count data-map associations weak autorelease globals\n', [], 0),
            'dispatch_objc_source': ('dispatch-objc:source weak-handler object-captures cancel association finalizer\n', [], 0),
        }
        with tempfile.TemporaryDirectory(prefix='mine-plist-') as exchange_dir:
            exchange = Path(exchange_dir)
            expected = dict(title='桥<&😀', data=b'x\0z', date=datetime.datetime(2001, 1, 1, 0, 0, 36),
                            items=[False, 18446744073709551614, -37, 4.125])
            for suffix, format in [('xml', plistlib.FMT_XML), ('bin', plistlib.FMT_BINARY)]:
                (exchange / ('input.' + suffix)).write_bytes(plistlib.dumps(expected, fmt=format))
            invoke('foundation_interchange', ['run', probe / 'foundation_serialization', exchange],
                   output='foundation-interchange:python-plistlib XML and binary both directions\n')
            for suffix in ('xml', 'bin'):
                assert plistlib.loads((exchange / ('output.' + suffix)).read_bytes()) == expected
        with test_compositor(build / 'bin/mine-wayland-fixture') as display_env:
            invoke('appkit_wayland', ['run', probe / 'appkit_wayland'],
                   output='appkit-wayland:xdg-configure shm-pixels resize hit drag keyboard close\n',
                   environment=display_env)
        with test_compositor(build / 'bin/mine-wayland-fixture', '--alpha') as display_env:
            invoke('window_alpha', ['run', probe / 'window_alpha'],
                   output='window-alpha:initial zero preserves visible layout draw without mapping; first positive mapped-zero and reopen lifecycle\n',
                   environment=display_env)
        with test_compositor(build / 'bin/mine-opengl-fixture') as display_env:
            invoke('opengl_view',['run',probe/'opengl_view'],
                   output='opengl-view:GLSL window pixels resize worker swap and GL state preservation\n',environment=display_env)
        with test_compositor(build / 'bin/mine-dialog-fixture') as dialog_env:
            invoke('appkit_dialogs', ['run',probe/'appkit_dialogs'],
                   output='appkit-dialogs:xdg parents sheet queue critical priority nested modal return alert keyboard legacy delegate context lifetime native DocModal geometry\n',
                   environment=dialog_env)
        with test_compositor(build / 'bin/mine-activation-fixture', '--auto') as activation_env:
            invoke('window_deactivate', ['run',probe/'window_deactivate'],
                   output='window-deactivate:WindowNO PanelYES focus-transfer hide restore explicit-orderOut-close never-shown parent-pending restore queue isolation\n',
                   environment=dict(activation_env, MINE_GPU_UI='0'))
        with test_compositor(build / 'bin/mine-closed-key-fixture', '--auto') as closed_key_env:
            invoke('closed_window_keys', ['run',probe/'closed_window_keys'],
                   output='queued-close: app command=1 orphan-down=2 up=2 flags=2 regular-window-delivery=0; refocus ordinary-key=1\n',
                   environment=dict(closed_key_env, MINE_GPU_UI='0'))
        with http_servers() as endpoints:
            invoke('foundation_network_transfer',['run',probe/'foundation_network',*endpoints],
                   output='foundation-network:HTTP HTTPS trust redirects cookies download cancellation timeout\n')
            invoke('legacy_download_transfer',['run',probe/'legacy_download',*endpoints],
                   output='download:HTTP streaming redirect cookies TLS failure cleanup and in-flight cancellation\n')
        with tempfile.TemporaryDirectory(prefix='mine-finder-alias-') as directory:
            alias=Path(directory)/'alias';alias.write_bytes(b'Finder alias fixture')
            metadata=bytearray(32);metadata[8]=0x80
            os.setxattr(alias,'user.com.apple.FinderInfo',metadata)
            invoke('sparkle_alias_metadata',['run',probe/'sparkle_support',alias],
                   output='sparkle-support:CF forwarding bundle UTI constants preferences persistence and Finder alias metadata\n')
        with tempfile.TemporaryDirectory(prefix='mine-archive-') as directory:
            corpus = Path(__file__).resolve().parents[2] / 'third_party/unicode-graphemes/GraphemeBreakTest.txt'
            invoke('foundation_grapheme_conformance', ['run', probe/'foundation_graphemes',corpus],
                   output='foundation-graphemes:1093 Unicode 16 conformance vectors\n')
            for name, data, expected in (
                ('foundation_archive', keyed_sample(), 'foundation-archive:independent binary UIDs shared and cyclic objects'),
                ('appkit_nib', nib_sample(), 'appkit-nib:independent v1 tables owner outlet action and views')):
                fixture = Path(directory) / name
                fixture.write_bytes(data)
                invoke(name + '_interchange', ['run', probe / name, fixture], output=expected+'\n')
            storyboard_bundle = Path(directory) / 'StoryboardFixture.app'
            storyboard_sample(storyboard_bundle)
            invoke('appkit_storyboard', ['run', probe / 'appkit_nib', '--storyboard', storyboard_bundle],
                   output='appkit-storyboard:initial and named scenes, custom creator, lazy view outlets\n')
            executable = storyboard_bundle / 'Contents/MacOS/StoryboardFixture'
            executable.parent.mkdir()
            executable.write_bytes((probe / 'appkit_nib').read_bytes())
            executable.chmod(0o755)
            invoke('appkit_storyboard_startup', ['run', storyboard_bundle, '--storyboard-startup'],
                   output='appkit-storyboard:startup resolves the main menu through the app bundle\n')
            launch_bundle = Path(directory) / 'DocumentLaunch.app'
            executable = launch_bundle / 'Contents/MacOS/DocumentLaunch'
            executable.parent.mkdir(parents=True)
            executable.write_bytes((probe / 'document_types').read_bytes())
            executable.chmod(0o755)
            (launch_bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps({
                'CFBundleIdentifier': 'org.mine.document-launch-fixture',
                'CFBundleExecutable': 'DocumentLaunch',
                'CFBundlePackageType': 'APPL',
                'CFBundleDocumentTypes': [{
                    'CFBundleTypeName': 'Plain text', 'CFBundleTypeRole': 'Editor',
                    'LSItemContentTypes': ['public.plain-text'], 'NSDocumentClass': 'PlainTextDocument',
                }],
            }))
            document = Path(directory) / 'document.txt'
            document.write_text('reference document', encoding='utf-8')
            invoke('appkit_document_launch', ['run', launch_bundle, document],
                   output='documents:launch opens the document through the declared controller\n')
            source, dest = Path(directory)/'decimal-in.json', Path(directory)/'decimal-out.json'
            rows = [('add','9999999999999999999999999999999.99','0.01',0),
                    ('add','-0.000000000000000000000000001','0.0000000000000000000000000007',0),
                    ('multiply','1046875234567.81','-987654321.1234',0),
                    ('divide','19780352.111','7.25',11),('divide','-29.05','2',2)]
            source.write_text(json.dumps(rows))
            invoke('foundation_decimal_interchange',['run',probe/'foundation_formatters',source,dest],
                   output='foundation-formatters:independent decimal JSON exchange\n')
            with localcontext() as context:
                context.prec = 80
                expected = []
                for op, left, right, scale in rows:
                    a, b = Decimal(left), Decimal(right)
                    expected.append(a+b if op=='add' else a*b if op=='multiply' else (a/b).quantize(Decimal(1).scaleb(-scale)))
                assert json.loads(dest.read_text(),parse_float=Decimal,parse_int=Decimal) == expected
        with tempfile.TemporaryDirectory(prefix='mine-archives-') as directory:
            files = Path(directory)
            payload = b'testpayload'
            (files/'sample.bz2').write_bytes(bz2.compress(payload))
            (files/'sample.gz').write_bytes(gzip.compress(payload))
            xml = (b'<xar><subdoc subdoc_name="delta"><major-version>2</major-version></subdoc><toc>'
                   b'<checksum style="sha1"><size>20</size><offset>0</offset></checksum>'
                   b'<file id="1"><name>payload</name><type>file</type><mode>0600</mode>'
                   b'<data><size>11</size><offset>20</offset><length>11</length>'
                   b'<encoding style="application/octet-stream"/></data></file></toc></xar>')
            toc = zlib.compress(xml)
            (files/'sample.xar').write_bytes(struct.pack('>4sHHQQI', b'xar!', 28, 1, len(toc), len(xml), 1)
                                             + toc + hashlib.sha1(toc).digest() + payload)
            invoke('vlc_archives', ['run', probe/'vlc_archives', files/'sample.bz2', files/'sample.gz',
                                    files/'sample.xar', files/'extracted'],
                   output='archives:bzip2 gzip xar metadata and extraction\n')
            assert (files/'extracted').read_bytes() == payload
        with tempfile.TemporaryDirectory(prefix='mine-defaults-') as directory:
            for mode in ('write', 'read'):
                invoke('recent_documents_' + mode, ['run', probe/'recent_documents', mode],
                       output='documents:recent controller\n', environment={'XDG_DATA_HOME': str(Path(directory)/'recent')})
            app = Path(directory) / 'Preferences.app/Contents'
            (app / 'MacOS').mkdir(parents=True)
            shutil.copy2(probe / 'cf_constant_strings', app / 'MacOS/Preferences')
            (app / 'Info.plist').write_bytes(plistlib.dumps({
                'CFBundleExecutable': 'Preferences', 'CFBundleIdentifier': 'org.mine.cf.prefs'}))
            prefs = Path(directory) / 'mine/preferences'
            prefs.mkdir(parents=True)
            (prefs / 'org.mine.cf.prefs.plist').write_bytes(plistlib.dumps({'language': '中文'}))
            invoke('cf_preferences_app', ['run', app.parent, 'read'],
                   output='preferences:bundle language fallback missing\n',
                   environment={'XDG_DATA_HOME': directory})
            app = Path(directory) / 'Applications/Target.app'
            target = app / 'Contents/MacOS/Target'
            target.parent.mkdir(parents=True)
            shutil.copy2(probe / 'script_target', target)
            (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({
                'CFBundleExecutable': 'Target', 'CFBundleIdentifier': 'org.mine.script-target',
                'NSAppleScriptEnabled': True}))
            environment = {'HOME': directory}
            invoke('scripting_dormant', ['run', probe / 'script_target', 'dormant'],
                   output='scripting:lookup and process state\n', environment=environment)
            with subprocess.Popen([mine, 'run', app, 'hold'], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, text=True, env=dict(os.environ, **environment)) as child:
                try:
                    assert select.select([child.stdout], [], [], 8)[0] and child.stdout.readline() == 'ready\n'
                    invoke('scripting_peer', ['run', probe / 'script_target', 'running'],
                           output='scripting:lookup and process state\n', environment=environment)
                finally:
                    child.stdin.close()
                    child.wait(timeout=8)
            plugin = Path(directory) / 'Sample.bundle'
            executable = plugin / 'Contents/MacOS/Sample'
            executable.parent.mkdir(parents=True)
            shutil.copy2(probe / 'libraries/libobjc_object_plugin.dylib', executable)
            executable.chmod(0o755)
            (plugin / 'Contents/Info.plist').write_bytes(plistlib.dumps({
                'CFBundleExecutable':'Sample', 'CFBundleIdentifier':'org.mine.test.plugin', 'NSPrincipalClass':'MinePlugin'}))
            invoke('foundation_bundle_plugin', ['run',probe/'foundation_bundle',plugin],
                   output='foundation-bundle:guest plugin load class ownership notification\n')
            args = [str(mine), 'run', str(probe / 'foundation_bundle'), directory]
            first = subprocess.Popen(args + ['a', '16'], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                     env=dict(os.environ, MINE_RUNTIME=str(build / 'runtime')))
            try:
                invoke('foundation_defaults_writers', args[1:] + ['b', '16'],
                       output='foundation-bundle:persisted writer keys\n')
                out, err = first.communicate(timeout=10)
                assert first.returncode == 0 and out == b'foundation-bundle:persisted writer keys\n', (out, err)
                store = Path(directory) / 'mine/preferences/writers.plist'
                assert plistlib.loads(store.read_bytes()) == {f'{prefix}{i}': i for prefix in 'ab' for i in range(16)}
            finally:
                if first.poll() is None:
                    first.kill()
                    first.wait()
        for case, setting, arguments, expected in (
            ('explicit_off', '', [], 'snapshot=present enable=0 host=(absent) port=-1\nvlc=none\n'),
            ('manual', 'http://proxy.example.test:3128',
             [],
             'snapshot=present enable=1 host=proxy.example.test port=3128\nvlc=http://proxy.example.test:3128\n'),
            ('default_port', 'proxy.example.test',
             [],
             'snapshot=present enable=1 host=proxy.example.test port=80\nvlc=http://proxy.example.test:80\n'),
            ('ipv6', 'http://[::1]:8080/',
             [],
             'snapshot=present enable=1 host=[::1] port=8080\nvlc=http://[::1]:8080\n'),
            ('invalid_port', 'http://proxy.example.test:65536',
             ['invalid-port'], 'snapshot=unavailable, Mine proxy configuration error\n'),
            ('wrong_scheme', 'socks5://proxy.example.test:1080',
             ['unsupported-protocol'], 'snapshot=unavailable, Mine proxy configuration error\n'),
        ):
            invoke('cf_proxy_' + case, ['run', probe / 'cf_proxy_settings', *arguments], output=expected,
                   stderr='', environment={'http_proxy': setting})
        # A direct Foundation dependency would mask the install-name contract exercised by VLC.
        cf_image = json.loads(invoke('cf_constant_string_ordinal', ['inspect', probe / 'cf_constant_strings']).stdout)
        framework_paths = [d['name'] for d in cf_image['dependencies'] if '.framework/' in d['name']]
        cf_path = '/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation'
        assert framework_paths == [cf_path]
        ref = next(i for i in cf_image['imports'] if i['name'] == '___CFConstantStringClassReference')
        assert ref['ordinal'] > 0 and cf_image['dependencies'][ref['ordinal'] - 1]['name'] == cf_path

        invoke('stack_guard_failure', ['run', probe / 'process_wait', 'change'],
               code=134, error='guest_signal')
        for name, (output, extra, code) in cases.items():
            # This suite is the CPU raster/ABI oracle: several probes read
            # mineCanvas.pixels, which a GPU canvas intentionally does not
            # expose. GPU rendering has its own tests (ui_gpu_*), so pin the
            # CPU path here instead of relying on host EGL availability.
            profile = ['--guest-target', '10.13'] if name in ('guest_identity', 'cf_constant_strings') else []
            invoke(name, ['run', *profile, probe / name, *extra], code, output,
                   environment={'MINE_GPU_UI': '0'})
        invoke('runloop_dispatch_wake_concurrent',
               ['run', probe / 'runloop_dispatch_wake', 'concurrent'])
        with tempfile.TemporaryDirectory(prefix='mine-window-state-') as directory:
            env={'HOME':directory,'XDG_DATA_HOME':directory+'/data','XDG_CONFIG_HOME':directory+'/config'}
            invoke('window_frame_writer',['run',probe/'window_state','write'],environment=env,
                   output='window-state:persisted frame writer\n')
            invoke('window_frame_reader',['run',probe/'window_state','read'],environment=env,
                   output='window-state:persisted frame reader\n')
        for name, output in {
            'iconv_runtime': (Path(__file__).resolve().parents[1] /
                              'integration/iconv-tahoe-x86_64.txt').read_text(),
            'icu_unicode': 'icu:embedded-data utf16 normalization casing converters collation thai-break regex apple-locale\n',
            'icu_format': 'icu-format:decimal currency localized-parse timezone calendar historical-dst\n',
            'icu_threads': 'icu-threads:concurrent-first-use converters formats normalization cleanup-reinitialize\n',
        }.items():
            invoke(name, ['run', probe / name], output=output, stderr='',
                   environment={'ICU_DATA': '/mine-no-external-icu-data', 'TZ': 'UTC0'})
        for mode, output in {
            'queues': 'dispatch:serial concurrent barriers groups targets specifics once block-cancel ownership\n',
            'events': 'dispatch:uptime wall-timer after pipe-read custom-data signal cancellation\n',
            'data-io': 'dispatch:data slices map shared-destructor async-io sparse64 offsets cleanup\n',
            'main': 'dispatch:main-queue pthread-exit lifecycle\n',
        }.items():
            invoke('dispatch_' + mode, ['run', probe / 'dispatch', mode], output=output)
        invoke('dispatch_recursive_sync', ['run', probe / 'dispatch', 'misuse'],
               code=132, output='', error='guest_signal')
        invoke('dispatch_objc_exceptions_caught', ['run', probe / 'dispatch_objc_exceptions', 'caught'],
               output='dispatch-objc:client typed-catch finally cpp-catch pool-destruction\n', stderr='')
        for mode in ('objc', 'cpp'):
            invoke('dispatch_objc_uncaught_' + mode, ['run', probe / 'dispatch_objc_exceptions', mode],
                   code=73, output='dispatch-objc:uncaught terminates-before-host\n', stderr='')
        for mode, signal in (('default-usr1', 30), ('default-bus', 10)):
            result = invoke('signal_' + mode, ['run', probe / 'signals_semaphores', mode],
                            code=128 + signal, output='', error='guest_signal')
            assert json.loads(result.stderr)['signal'] == signal
        invoke('process_runtime', ['run', probe / 'process_runtime', 'argument'],
               output='process:crt constructors environment identity pread64 clocks libc-ownership\n',
               environment={'MINE_CRT_INITIAL': 'present'})
        invoke('process_immediate_exit', ['run', probe / 'process_runtime', '_Exit'],
               code=29, output='', stderr='', environment={'MINE_CRT_INITIAL': 'present'})
        with tempfile.TemporaryDirectory(prefix='mine-log-') as directory:
            address = str(Path(directory) / 'syslog')
            with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as receiver:
                receiver.bind(address)
                receiver.settimeout(1)
                log_environment = {'MINE_SYSLOG_SOCKET': address, 'ASL_DISABLE': '0'}
                invoke('diagnostics_syslog', ['run', probe / 'diagnostics_runtime', 'log'],
                       output='diagnostics:log-call errno descriptors\n', stderr='', environment=log_environment)
                packet = receiver.recv(8192).decode()
                assert packet.startswith('<11>') and 'diagnostics_runtime[' in packet
                assert packet.endswith(']: [Mine.probe] literal %n message')
                invoke('diagnostics_log_disabled', ['run', probe / 'diagnostics_runtime', 'log'],
                       output='diagnostics:log-call errno descriptors\n', stderr='',
                       environment={**log_environment, 'ASL_DISABLE': '1'})
                receiver.settimeout(0.1)
                try:
                    receiver.recv(8192)
                    raise AssertionError('ASL_DISABLE must suppress delivery')
                except TimeoutError:
                    pass
            invoke('diagnostics_log_unavailable', ['run', probe / 'diagnostics_runtime', 'log'],
                   output='diagnostics:log-call errno descriptors\n', stderr='',
                   environment={**log_environment, 'MINE_SYSLOG_SOCKET': address + '-absent'})
        for mode in ('plain', 'reason', 'no-report', 'bad-message', 'long-message'):
            result = invoke('diagnostics_abort_' + mode, ['run', probe / 'diagnostics_runtime', mode],
                            code=134, output='', error='guest_signal')
            events = [json.loads(line) for line in result.stderr.splitlines() if line.startswith('{')]
            reasons = [event for event in events if event.get('event') == 'abort_reason']
            annotations = {Path(event['image']).name: event for event in events
                           if event.get('event') == 'crash_annotation'}
            if mode == 'no-report':
                assert not annotations and len(reasons) == 1
                assert (reasons[0]['namespace'], reasons[0]['code'], reasons[0]['flags']) == (5, 7, 1)
                assert reasons[0]['message'] == 'no report'
                continue
            assert set(annotations) == {'diagnostics_runtime', 'libdiagnostics_fixture.dylib'}
            main_annotation = annotations['diagnostics_runtime']
            assert main_annotation['version'] == 5 and main_annotation['abort_cause'] == 0x100000004
            assert main_annotation['message2'] == 'auxiliary message'
            assert annotations['libdiagnostics_fixture.dylib']['message'] == 'fixture:crash'
            assert main_annotation['message_unreadable'] == (mode == 'bad-message')
            assert main_annotation['message_truncated'] == (mode == 'long-message')
            assert main_annotation['message'] == ('' if mode == 'bad-message' else
                                                 'x' * 4096 if mode == 'long-message' else 'main:crash')
            if mode == 'reason':
                assert len(reasons) == 1 and reasons[0]['namespace'] == 8
                assert reasons[0]['code'] == 0x123456789abcdef0 and reasons[0]['flags'] == 0x80
                assert reasons[0]['message'] == 'reason:"quoted"\nsecond line'
            else:
                assert not reasons
        result = invoke('cxx_crash_annotations', ['run', probe / 'cxx_crash_annotations'],
                        code=134, output='', error='guest_signal')
        annotations = [json.loads(line) for line in result.stderr.splitlines() if line.startswith('{')]
        assert any(event.get('event') == 'crash_annotation' and
                   Path(event['image']).name == 'libc++abi.dylib' and
                   'terminating' in event['message'] for event in annotations)
        invoke('varargs', ['run', probe / 'varargs'], output='stdio:darwin varargs:24\n', stderr='diagnostic:7\n')
        invoke('allocation_cross_zone', ['run', probe / 'allocation', 'cross-zone'],
               code=134, output='', error='guest_signal')
        invoke('mach_vm_unmapped', ['run', probe / 'mach_vm', 'unmapped'],
               code=139, output='', error='guest_signal')
        for violation in ('write-readonly', 'execute-disabled'):
            invoke('vm_remap_' + violation, ['run', probe / 'vm_remap', violation],
                   code=139, output='', error='guest_signal')
        invoke('vm_remap_boundary', ['run', probe / 'vm_remap', 'syscall-boundary'],
               code=139, output='vm-remap:boundary\n', error='guest_signal')
        invoke('vm_remap_descriptors', ['run', probe / 'vm_remap', 'descriptors'],
               output='vm-remap:descriptors\n')
        invoke('dyld_private_release_set', ['run', probe / 'dyld_metadata', 'release-set'],
               code=125, output='', error='dyld_version_set')
        with tempfile.TemporaryDirectory(prefix='mine-dyld-gap-') as directory:
            data = bytearray((probe / 'dyld_metadata').read_bytes())
            offset, shifted = 32, False
            for _ in range(struct.unpack_from('<I', data, 16)[0]):
                command, size = struct.unpack_from('<II', data, offset)
                if command == 0x19 and data[offset + 8:offset + 24].rstrip(b'\0') == b'__LINKEDIT':
                    address = struct.unpack_from('<Q', data, offset + 24)[0]
                    struct.pack_into('<Q', data, offset + 24, address + 8192)
                    shifted = True
                offset += size
            assert shifted
            path = Path(directory) / 'image-with-gap'
            path.write_bytes(data)
            invoke('dyld_segment_gap', ['run', path, 'gap'],
                   output='dyld:sections slide address-ownership readonly-vm sdk no-shared-cache\n')
        with tempfile.TemporaryDirectory(prefix='mine-rebase-eof-') as directory:
            fixture = Path(directory)
            shutil.copyfile(probe / 'linked', fixture / 'linked')
            (fixture / 'libraries').mkdir()
            original = (probe / 'libraries/libfixture.dylib').read_bytes()
            offset, rebase_field = 32, None
            for _ in range(struct.unpack_from('<I', original, 16)[0]):
                command, size = struct.unpack_from('<II', original, offset)
                if command in (0x22, 0x80000022):
                    rebase_field = offset + 8
                    break
                offset += size
            assert rebase_field is not None
            stream_offset, capacity = struct.unpack_from('<II', original, rebase_field)
            complete = original[stream_offset:stream_offset + capacity].rstrip(b'\0')
            assert complete and complete[-1] & 0xf0 == 0x50
            for name, stream, error in (
                ('complete', complete, None),
                ('truncated_uleb', complete + b'\x30\x80', 'invalid_macho'),
                ('unknown_opcode', complete + b'\x90', 'rebase_opcode'),
            ):
                assert len(stream) <= capacity
                image = bytearray(original)
                image[stream_offset:stream_offset + len(stream)] = stream
                struct.pack_into('<I', image, rebase_field + 4, len(stream))
                (fixture / 'libraries/libfixture.dylib').write_bytes(image)
                invoke('rebase_eof_' + name, ['run', fixture / 'linked'],
                       code=125 if error else 0,
                       output='' if error else 'library:init\nlinked:42\nmain:atexit\nlibrary:fini\n',
                       error=error)
        with tempfile.TemporaryDirectory(prefix='mine-bind-eof-') as directory:
            fixture = Path(directory)
            for name in ('linked', 'tls'):
                shutil.copyfile(probe / name, fixture / name)
            (fixture / 'libraries').mkdir()
            original = (probe / 'libraries/libfixture.dylib').read_bytes()
            offset, bind_field = 32, None
            for _ in range(struct.unpack_from('<I', original, 16)[0]):
                command, size = struct.unpack_from('<II', original, offset)
                if command in (0x22, 0x80000022):
                    bind_field = offset + 16
                    break
                offset += size
            assert bind_field is not None
            stream_offset, capacity = struct.unpack_from('<II', original, bind_field)
            complete = original[stream_offset:stream_offset + capacity].rstrip(b'\0')
            assert complete and complete[-1] == 0x90  # final real DO_BIND, not a DONE
            for name, stream, error in (
                ('complete', complete, None),
                ('truncated_uleb', complete + b'\x80\x80', 'invalid_macho'),
                ('truncated_sleb', complete + b'\x60\x80', 'invalid_macho'),
                ('unterminated_symbol', complete + b'\x40x', 'invalid_macho'),
                ('unknown_opcode', complete + b'\xe0', 'bind_opcode'),
                ('invalid_segment', complete + b'\x7f\x00\x90', 'invalid_macho'),
            ):
                assert len(stream) <= capacity
                image = bytearray(original)
                image[stream_offset:stream_offset + len(stream)] = stream
                struct.pack_into('<I', image, bind_field + 4, len(stream))
                (fixture / 'libraries/libfixture.dylib').write_bytes(image)
                invoke('bind_eof_' + name, ['run', fixture / 'linked'],
                       code=125 if error else 0,
                       output='' if error else 'library:init\nlinked:42\nmain:atexit\nlibrary:fini\n',
                       error=error)
                if error is None:
                    # The final binding is __tlv_bootstrap: use it on two threads,
                    # proving EOF acceptance did not skip that last pointer write.
                    invoke('bind_eof_tls', ['run', fixture / 'tls'],
                           output='library:init\ntls:isolated\nlibrary:fini\n')
        with tempfile.TemporaryDirectory(prefix='mine-objc-bootstrap-') as directory:
            runtime = Path(directory) / 'runtime'
            shutil.copytree(build / 'runtime', runtime, symlinks=True)
            # Production dispatch, XPC and tracing bring in libobjc early.
            # The initial libSystem and C dispatch images exercise registration
            # before the Objective-C runtime exists in this test namespace.
            shutil.copyfile(probe / 'libraries/libSystem_c_fixture.dylib',
                            runtime / 'usr/lib/libSystem.B.dylib')
            shutil.copyfile(probe / 'libraries/libdispatch_c_fixture.dylib',
                            runtime / 'usr/lib/system/libdispatch.dylib')
            invoke('objc_notify_late', ['run', probe / 'objc_notify_late'],
                   output='objc-loader:late-registration initialized-replay recursive-batch no-duplicates\n',
                   environment={'MINE_RUNTIME': str(runtime)})
            invoke('objc_blocks_late', ['run', probe / 'objc_blocks_late'],
                   output='objc-block:late-runtime in-place-class existing-c-blocks shared-storage pinned-lifecycle\n',
                   environment={'MINE_RUNTIME': str(runtime)})
            shutil.copyfile(probe / 'libraries/libobjc_observer.dylib', runtime / 'usr/lib/libobjc.A.dylib')
            invoke('objc_bootstrap_notifications', ['run', probe / 'objc_notifications'],
                   output='objc-loader:bootstrap mapped-batches recursive-load dependency-init constructors pinned\n',
                   environment={'MINE_RUNTIME': str(runtime)})
        for violation in ('unowned', 'foreign', 'recursive', 'assert-owner', 'assert-not-owner', 'options'):
            invoke('unfair_lock_' + violation, ['run', probe / 'unfair_lock', violation],
                   code=132, output='', error='guest_signal')
        for kind in ('noexcept', 'uncaught'):
            invoke('terminate_' + kind, ['run', probe / 'cxx_terminate', kind], 73, 'terminate:handler\n', stderr='')
        inspected = json.loads(invoke('inspect', ['inspect', probe / 'linked']).stdout)
        assert inspected['architecture'] == 'x86_64' and inspected['entry_offset'] is not None
        assert inspected['minimum_os'] == '10.13.0'
        assert any(d['name'] == '@rpath/libfixture.dylib' for d in inspected['dependencies'])
        with tempfile.TemporaryDirectory(prefix='mine-probes-', dir=build) as tmp:
            tmp = Path(tmp)
            invoke('cxx_filesystem', ['run', probe / 'cxx_filesystem', tmp / 'cxx-files'],
                   output='libcxx:fstream unicode filesystem links iteration timestamps errors\n')
            for mode in ('return', 'exit', '_exit'):
                destination = tmp / ('stdio-' + mode)
                invoke('stdio_' + mode, ['run', probe / 'stdio_lifecycle', destination, mode], output='')
                assert destination.read_bytes() == (b'' if mode == '_exit' else b'buffered'), mode
            # Darwin gencat uses network-order *nazgul*, not glibc's catalog format.
            # Include invalid/tombstoned sets and messages between live records.
            catalog = bytearray(235)
            struct.pack_into('>8sIIIIQ', catalog, 0, b'*nazgul*', 1, 0, 1, 2, 32)
            struct.pack_into('>IQQQIII', catalog, 32, 1, 72, 152, 200, 13, 2, 0)
            struct.pack_into('>IQQQIII', catalog, 72, 999, 112, 0, 0, 0, 0, 1)
            struct.pack_into('>IQQQIII', catalog, 112, 3, 0, 213, 229, 6, 1, 0)
            struct.pack_into('>IQI', catalog, 152, 1, 0, 0)
            struct.pack_into('>IQI', catalog, 168, 9, 0, 1)
            struct.pack_into('>IQI', catalog, 184, 7, 6, 0)
            catalog[200:213] = b'hello\0' + '中文'.encode() + b'\0'
            struct.pack_into('>IQI', catalog, 213, 2, 0, 0)
            catalog[229:235] = b'other\0'
            catalog_path = tmp / 'C.UTF-8/sample.cat'
            catalog_path.parent.mkdir()
            catalog_path.write_bytes(catalog)
            invoke('cxx_messages', ['run', probe / 'cxx_messages', catalog_path],
                   output='libcxx:messages darwin-catalog unicode fallback\n')
            invoke('catalog', ['run', probe / 'catalog', catalog_path],
                   output='catalog:darwin-format search unicode fallback\n',
                   environment={'NLSPATH': f'{tmp}/absent/%N:{tmp}/%L/%N.cat'})
            damaged_catalogs = [('truncated', catalog[:24])]
            wrong_version = bytearray(catalog)
            struct.pack_into('<I', wrong_version, 8, 1)
            damaged_catalogs.append(('version', wrong_version))
            cycle = bytearray(catalog)
            struct.pack_into('>Q', cycle, 36, 32)
            struct.pack_into('>I', cycle, 68, 1)
            damaged_catalogs.append(('set_cycle', cycle))
            bad_offset = bytearray(catalog)
            struct.pack_into('>Q', bad_offset, 156, 1 << 63)
            damaged_catalogs.append(('message_offset', bad_offset))
            missing_nul = bytearray(catalog)
            missing_nul[-1] = ord('x')
            damaged_catalogs.append(('message_termination', missing_nul))
            for name, data in damaged_catalogs:
                path = tmp / ('bad-catalog-' + name)
                path.write_bytes(data)
                invoke('catalog_' + name, ['run', probe / 'catalog', path, 'invalid'],
                       output='catalog:rejected\n')
            legacy = probe / 'legacy-probe'
            info = json.loads(invoke('unixthread_inspect', ['inspect', legacy]).stdout)
            assert info['entry_offset'] is None and info['unixthread_pc'] > 0
            invoke('unixthread_start', ['run', legacy, 'two words', ''], 23,
                   'legacy:argc=3 args=ok env=ok apple=ok init=ok spmod16=0 argv_identity=1\nlegacy:atexit\n',
                   environment={'MINE_LEGACY_TEST': 'marker'})
            invoke('unixthread_main_retire', ['run', probe / 'legacy-retire', 'after-exit'],
                   output='legacy:worker sees argv\nlegacy:finalizer sees argv\n')
            state = next(c['offset'] for c in info['load_commands'] if c['command'] == 5)
            uuid = next(c['offset'] for c in info['load_commands'] if c['command'] == 0x1b)
            nonexec = next(s['address'] for s in info['segments'] if s['name'] == '__DATA')
            for case, offset, fmt, value, error in [
                    ('wrong_count', state + 12, '<I', 40, 'invalid_macho'),
                    ('short_state', state + 12, '<I', 44, 'invalid_macho'),
                    ('unknown_flavor', state + 8, '<I', 99, 'entry_state'),
                    ('custom_stack', state + 16 + 7*8, '<Q', 0x1000, 'entry_state'),
                    ('nonexec_pc', state + 16 + 16*8, '<Q', nonexec, 'invalid_macho'),
                    ('conflicting_main', uuid, '<I', 0x80000028, 'invalid_macho')]:
                data = bytearray(legacy.read_bytes())
                struct.pack_into(fmt, data, offset, value)
                path = tmp / ('unixthread-' + case)
                path.write_bytes(data)
                invoke('unixthread_' + case, ['run', path], 125, output='', error=error)
            original = (probe / 'hello').read_bytes()
            # "_a" has two children. The empty edge exports "_a"; "b" exports "_ab".
            root = b'\x00\x01_a\x00\x06'
            short_leaf = bytes([2, 2, 17, 0])
            long_leaf = bytes([2, 2, 34, 0])
            branches = bytes([0, 2, 0, 13, ord('b'), 0, 17])
            trie = root + branches + short_leaf + long_leaf
            plugin = (probe / 'libraries/libplugin.dylib').read_bytes()
            prefix_dylib = tmp / 'prefix.dylib'
            prefix_dylib.write_bytes(with_export_trie(plugin, trie))
            invoke('empty_edge_distinct_exports', ['run', probe / 'export_prefix', prefix_dylib],
                   output='plugin:init\nexports:prefix and extension\nplugin:fini\n')
            for case, invalid, reason in [
                ('cycle', root + bytes([0, 1, 0, 6]), 'cyclic export trie'),
                ('bounds', root + bytes([0, 1, 0, 127]), 'file range exceeds input'),
                ('duplicate', root + bytes([0, 2, 0, 12, 0, 16]) + short_leaf + long_leaf,
                 'duplicate export in trie'),
                ('unnamed', bytes([0, 1, 0, 4]) + short_leaf, 'empty export name'),
            ]:
                target = tmp / ('export-' + case)
                target.write_bytes(with_export_trie(original, invalid))
                failure = invoke('empty_edge_' + case, ['run', target], 125, error='invalid_macho')
                assert reason in json.loads(failure.stderr)['message']
            # Truncated commands, oversized counts, out-of-bounds segments.
            damaged = [('truncated', original[:20]), ('command_size', original[:36] + struct.pack('<I', 0) + original[40:])]
            huge = bytearray(original)
            struct.pack_into('<I', huge, 16, 0xffffffff)
            damaged.append(('command_count', huge))
            for name, data in damaged:
                file = tmp / name
                file.write_bytes(data)
                invoke(name, ['inspect', file], 125, error='invalid_macho')
            # Universal binaries prefer x86_64 on this host unless overridden.
            arm = bytearray(original)
            struct.pack_into('<I', arm, 4, 0x100000c)
            struct.pack_into('<I', arm, 8, 0)
            arm_path = tmp / 'arm64'
            arm_path.write_bytes(arm)
            invoke('explicit_x86_slice_missing', ['run', '--arch', 'x86_64', arm_path], 125, error='architecture')
            arm_offset = 4096
            x86_offset = (arm_offset + len(arm) + 4095) & ~4095
            fat = bytearray(x86_offset + len(original))
            struct.pack_into('>II', fat, 0, 0xcafebabe, 2)
            struct.pack_into('>IIIII', fat, 8, 0x100000c, 0, arm_offset, len(arm), 12)
            struct.pack_into('>IIIII', fat, 28, 0x1000007, 3, x86_offset, len(original), 12)
            fat[arm_offset:arm_offset + len(arm)] = arm
            fat[x86_offset:] = original
            fat_path = tmp / 'universal'
            fat_path.write_bytes(fat)
            invoke('fat_selection', ['run', fat_path, 'argument'], output='Hello from Mach-O\n')
            selected = invoke('fat_explicit_arm64', ['inspect', '--arch', 'arm64', fat_path])
            assert json.loads(selected.stdout)['architecture'] == 'arm64'
            # Original executable alone must not find test dylibs in cwd or host.
            missing = tmp / 'linked'
            shutil.copyfile(probe / 'linked', missing)
            invoke('missing_dependency', ['run', missing], 125, error='missing_library')
            # Change an import's spelling without changing stream size.
            weak_data = bytearray((probe / 'callback').read_bytes())
            assert b'_qsort\0' in weak_data
            weak_data = weak_data.replace(b'_qsort\0', b'_zzzzz\0')
            unused = tmp / 'unused-lazy'
            unused.write_bytes((probe / 'hello').read_bytes().replace(b'_puts\0', b'_zzzz\0'))
            invoke('lazy_unused', ['run', unused], 10, output='', stderr='')
            first_call = invoke('lazy_called', ['run', unused, 'argument'], 125, error='missing_symbol')
            assert '_zzzz (ordinal' in first_call.stderr
            missing_symbol = tmp / 'missing-symbol'
            missing_symbol.write_bytes(weak_data)
            invoke('missing_symbol', ['run', missing_symbol], 125, error='missing_symbol')
            # Backward ULEB binding deltas are valid, but the resulting write
            # must still be inside the selected mapped segment.
            invalid_bind = bytearray((probe / 'callback').read_bytes())
            command = 32
            bind_offset = bind_size = None
            for _ in range(struct.unpack_from('<I', invalid_bind, 16)[0]):
                kind, size = struct.unpack_from('<II', invalid_bind, command)
                if kind in (0x22, 0x80000022):
                    bind_offset, bind_size = struct.unpack_from('<II', invalid_bind, command + 16)
                command += size
            stream = b'\x11\x51\x40_puts\0\x72\x08\x80' + b'\xf0' + b'\xff' * 8 + b'\x01\x90\x00'
            assert bind_offset and len(stream) <= bind_size
            invalid_bind[bind_offset:bind_offset + bind_size] = stream.ljust(bind_size, b'\0')
            broken_bind = tmp / 'bad-bind'
            broken_bind.write_bytes(invalid_bind)
            invoke('bind_delta_bounds', ['run', broken_bind], 125, error='invalid_macho')
            broken = tmp / 'libbroken.dylib'
            plugin = (probe / 'libraries/libplugin.dylib').read_bytes()
            assert b'/usr/lib/libSystem.B.dylib' in plugin
            broken.write_bytes(plugin.replace(b'/usr/lib/libSystem.B.dylib', b'/usr/lib/libAbsent.B.dylib'))
            invoke('dlopen_dependency_rollback', ['run', probe / 'dynamic_failure', broken], output='dynamic:rollback\n')
            assert b'_puts\0' in plugin
            broken.write_bytes(plugin.replace(b'_puts\0', b'_zzzz\0'))
            invoke('dlopen_binding_rollback', ['run', probe / 'dynamic_failure', broken], output='dynamic:rollback\n')
            app = tmp / 'Example.app'
            (app / 'Contents/MacOS').mkdir(parents=True)
            (app / 'Contents/Info.plist').write_text('<plist><dict><key>CFBundleExecutable</key><string>Example</string></dict></plist>')
            shutil.copyfile(probe / 'hello', app / 'Contents/MacOS/Example')
            invoke('bundle_entry', ['run', app, 'argument'], output='Hello from Mach-O\n')
            (app / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable': 'Example', 'CFBundleName': 'Probe'}, fmt=plistlib.FMT_BINARY))
            invoke('binary_bundle_entry', ['run', app, 'argument'], output='Hello from Mach-O\n')
            (app / 'Contents/Info.plist').write_bytes(b'bplist00' + bytes(32))
            invoke('binary_bundle_malformed', ['run', app], 125, error='bundle_metadata')
        # Repeated launches exercise cleanup/ASLR and preserve fixture input bytes.
        for i in range(5):
            invoke(f'repeat_{i}', ['run', probe / 'tls'], output=cases['tls'][0])
        for i in range(20):
            invoke(f'thread_exit_race_{i}', ['run', probe / 'thread_exit'], output=cases['thread_exit'][0])
        completed = True
    finally:
        report = build / 'test-results.json'
        report.write_text(json.dumps({'schema': 1, 'tests': results, 'passed': completed and all(r['passed'] for r in results)}, indent=2) + '\n')
    print(f'{len(results)} checks passed; real Mach-O execution, host/guest ABI and failure paths')

if __name__ == '__main__':
    main()
