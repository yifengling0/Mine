# Mine architecture

## Runtime overview

Mine shares Mach-O loading, guest ABI definitions and source-built frameworks
across its Linux and HarmonyOS hosts. The execution engine and system-service
adapters are selected by the host and guest architecture.

### Linux execution

![Mine runtime architecture from Mach-O loading through x86_64 native execution and ARM64 translation to Linux backends](media/mine-runtime-architecture.png)

The Linux `mine` launcher selects a Mach-O architecture. The shared loader
loads the application and its architecture-matched guest libraries. The
x86_64 path executes guest instructions directly. The ARM64 path uses a
checked interpreter and translates hot blocks to x86_64 machine code.

Guest libraries use `libHost` and other host adapters for Linux services.
The dashed paths show direct guest system calls. x86_64 `syscall` uses SUD
or ptrace, while ARM64 `SVC` is handled inside the translation runtime.
The headers and link interfaces in `sdk/` are build inputs for guest
libraries and probes.

[Editable diagram source](media/mine-runtime-architecture.svg)

### HarmonyOS ARM64 execution

```mermaid
flowchart LR
    UI["ArkUI launcher and desktop"] --> Host["Harmony native host"]
    Host -->|MineSessionBus| Child["Native child process"]
    Child --> Loader["ARM64 Mach-O loader"]
    Loader --> Guest["App and Mine guest frameworks"]
    Guest --> ABI["Darwin ABI adapters"]
    ABI --> Services["HarmonyOS native services"]
    Guest -->|Wayland buffers and input| Display["Desktop compositor"]
    Display --> Surface["HarmonyOS window surfaces"]
```

`harmony/entry/` contains the ArkUI desktop and the NDK host. The host starts
`MineNativeChild` for a guest application. Code in `src/platform/ohos/`
maps the ARM64 Mach-O images, resolves imports, establishes Darwin thread state
and enters guest code on the ARM64 CPU. The host reserves register `x18` at the
Darwin boundary and routes guest system calls into its ARM64 adapters.

MineSessionBus carries child-process control, menu state and document-open
requests. The desktop compositor combines guest surfaces and forwards
pointer, keyboard and touch input. Fullscreen uses a separate HarmonyOS
surface. The desktop and other app windows stay available while a guest is
fullscreen. Guest document copies live under that app's directory. The host
imports and exports files through the system picker.

The standard desktop compositor uses EGL/GLES and HarmonyOS native buffers.
With the corresponding libraries staged, MobileGL supplies a desktop OpenGL
path, and the Metal subset delegates to the Vulkan backend. Backend availability
depends on the packaged adapters and the device's GPU driver.

Selected HSM shell code and assets, including the existing HarmonyOS bundle
identity, are reused here. The guest runtime is built from Mine and its locked
dependencies. HSL's separately licensed System V IPC component is listed with
its source and license. [Third-party notices](../THIRD_PARTY_NOTICES.md)

## HarmonyOS build and validation

1. Build the Linux tools and ARM64 guest runtime using the root build recipe.
   Generate the runtime ZIP and Mach-O probes from that build.

   ```sh
   python3 harmony/build_probe.py --runtime build/runtime/arm64 \
     --host-stub build/arm64-objects/libArmHost.tbd --output build/ohos-probes
   ```

2. Open `harmony/` in DevEco Studio with the HarmonyOS SDK and ARM64 NDK.
   Prepare the locked curl and Mbed TLS sources and the ARM64 Wayland and
   xkbcommon development files expected by the native build. The host CMake
   file lists the cache prefixes, optional font, OpenSSL, XAR and Metal
   backends, and their required files. Generate the local US keymap with
   `xkbcli compile-keymap --layout us` and write it to
   `harmony/entry/src/main/resources/rawfile/mine-us.xkb`. [Native dependency configuration](../harmony/entry/src/main/cpp/CMakeLists.txt)

   To enable DMG import, build the pinned 7-Zip reader from the official
   `7z2606-src.tar.xz` archive with `tools/build_ohos_dmg_reader.py`.
   Run the script from Linux with Clang, Make and the HarmonyOS NDK.
   Pass `--project` when staging the result for DevEco in a separate checkout.
   [Build tool](../tools/build_ohos_dmg_reader.py) · [Upstream source](https://github.com/ip7z/7zip/releases/tag/26.06)

3. Run `python harmony/build_release.py --help` to see the packaging inputs.
   Supply the DevEco installation, the probe runtime ZIP, and the MobileGL
   source and ARM64 library. Build MobileGL with the HarmonyOS ARM64 toolchain
   at the revision listed in the third-party notices and apply the platform
   patch before building its shared library. Select a `.hap` output for device testing or an
   `.app` output for distribution packaging. Keep signing material in the
   local DevEco configuration for `com.pomelotech.hsm`. [MobileGL patch](../third_party/patches/mobilegl-ohos-exclude-glx.patch) · [Third-party notices](../THIRD_PARTY_NOTICES.md)

4. Exercise the ARM64 runtime and startup diagnostics on the target device,
   then use the same HAP for the application workflows. The closure auditor
   checks missing libraries, strong imports and the correspondence of build
   runtime bytes to the HAP. Startup, rendering, document output and input
   latency are verified through device workflows. [Closure audit tool](../tools/audit_guest_closure.py)

## Two executable formats on Linux

`mine` is a Linux ELF executable. `libSystem.B.dylib` is real Mach-O, compiled
from `src/system/*.c`, locked compiler-rt helpers and the Apple open-source error
table. Its named bridge imports are resolved only through
the virtual `/usr/lib/mine/libHost.dylib` image. The `.tbd` for this image is a
link interface generated from first-party bridge declarations, not a macOS SDK
file. `libSystem` re-exports that image so the linker's `dyld_stub_binder` import
has an explicit provider. All lazy pointers are eagerly resolved before entry;
an unexpected binder invocation terminates with a non-success status.

Mapped memory is anonymous, copied from read-only inputs, relocated while RW,
then assigned the Mach-O segment's declared protection. Holes and PAGEZERO
remain inaccessible. ASLR uses the Linux mapping address. All guest executable
ranges are published to the parent syscall supervisor. No Apple system image
or dyld shared cache is loaded.

Two-level library ordinals, re-exports, weak imports, flat lookup, classic dyld
rebase/bind streams, export tries and 64/64_OFFSET chained pointers are
implemented. An experimental ARM64 user-mode path uses the same loader.
Unsupported Mach-O formats receive specific diagnostics. Initializers follow dependency order;
terminators run in reverse initialization order. `atexit`/`__cxa_atexit` are
honored. Dynamic images remain pinned until process exit; `dlclose` releases
the handle, not the mapping. Thread-local initializer/destructor support and
unwind through native host callbacks remain work for M2. Guest C++ exceptions
use source-built LLVM libc++abi and libunwind.

The implemented dynamic-load modes are LAZY/NOW (both eagerly bound), GLOBAL,
LOCAL, FIRST and NOLOAD. NOLOAD retains an existing image without running pending
initializers. LOCAL hides a new top image from global searches; reopening without
LOCAL promotes it. FIRST searches only that handle's image and explicit
reexports; normal handles search the dependency closure. RTLD_DEFAULT and an
ordinary `dlopen(NULL)` handle search globally visible images. NODELETE and other
unimplemented modes are explicitly rejected. See `dyld-objc.md` for exact scope.

## Legacy x86_64 process entry

For LC_UNIXTHREAD, Mine accepts one x86_THREAD_STATE64 record with the preferred
instruction address and otherwise zero state, the form used by Intel VLC. It
validates the entry against file-backed executable memory and applies the image
slide. LC_MAIN continues to use a file offset and the normal main-call ABI.
For the legacy jump the native main pthread stack holds a 16-byte-aligned
word table: argc, argv and null, envp and null, then the existing executable_path
Apple entry and null. The CRT and initializers receive these same vectors.
The startup code jumps without a return address. Guest exit uses existing
process finalization, and pthread_exit in the main thread preserves the table
until the remaining guest threads and finalizers are done. The `legacy-probe`
fixture checks these startup conventions against Intel Tahoe. Custom stack,
register or additional state records are outside this initial profile.

## ARM64 user-mode translation

Mine selects ARM64 for a thin ARM64 executable. Universal applications default
to baseline x86_64 and accept `mine run --arch arm64 APP`. The loader selects the
same architecture for the dependency graph and uses the `arm64` directory in the
selected runtime. The normal build cross-compiles the ARM64 C runtime,
libc++, libc++abi, libunwind, objc4 and its block trampolines. Set
`MINE_ARM64_CLANG` to select an ARM64 Mach-O compiler.

Mine decodes A64 instructions into cached basic blocks and emits x86_64 for
frequently executed integer instructions and scalar loads and stores, including
register pairs and writeback, with native lowerings for supported SIMD/FP
operations. Complete hot loops keep their most-used integer registers in host
registers for up to 128 iterations per entry. Every dispatcher exit, including
a failed memory guard, writes those registers back and restores the host's
callee-saved registers. Other blocks retain the ordinary state-based lowering.
Memory accesses check cached guest bounds and permissions; a miss resumes the
checked interpreter at that instruction. Translated code uses a bounded arena
with separate writable and executable mappings where the host permits it.
Darwin SVC and explicit host adapters enter the translated runtime directly.
ARM64 runs without ptrace. Cross-ISA translation still has a cost; register
residency and block caching do not establish native macOS performance.

The ARM64 runtime includes process, heap, descriptor, formatted output, Mach
memory aliases and dynamic loading APIs. Guest pthreads use Linux threads and
share the compiled block cache. Each guest thread has its own registers, stack,
errno, Mach-O thread-local storage and pthread key values. The
ARM64 objc4 runtime receives dyld image callbacks and performs class loading,
allocation and messaging. The framework build now consumes the shared
Foundation, AppKit, CoreGraphics and other framework source/dependency manifest
used for x86_64, with architecture-specific invocation assembly and typed host
adapters. This shares framework behavior rather than supplying a second Cocoa
implementation. The ARM64 libc++ build covers containers, exceptions, numeric
conversion and threads; complete pthread, instruction and arm64e coverage is
not established.

The official ARM64 VLC 3.0.24 displays the tested video and playback controls
on a 2x Wayland output with NVIDIA Vulkan Video H.264 decoding. The observed
direct CGL path reports zero CPU pixel uploads, mappings, downloads and readbacks.
Initial late frames and complete control/format coverage remain unresolved.
Native helpers such
as `mine-pdf-render` must be beside the Mine executable, including for private
host builds: `--runtime` selects guest libraries and does not change helper
discovery. Missing helpers cause PDF-backed nib images to fail to load.

`python3 tests/integration/arm64_loop_registers.py` compares register, stack,
NZCV, branch-budget and checked-memory fallback results with the interpreter.
It also measures a fixed integer loop; `--baseline-mine` enables an alternating
binary comparison and `--cpu` can pin both runs. These timings describe that
loop, not general application performance.

## Objective-C loader integration

The loader already implements public add-image registration, image enumeration,
and notification after fixups but before constructors. The Mach-O `images` probe
checks both the initial-image replay and notification order for a new dylib.
Those are prerequisites, not an Objective-C runtime.

The loader now calls the runtime's `_objc_init` early and supplies objc4-818.2's
private mapped/init/unmap notification contract. C observer fixtures verify
fixed-up image discovery, recursive loads, late replay and dependency-before-init
ordering. Optional shared-cache and preoptimized lookup tables report absence.
The source-built upstream runtime is now installed and initialized, with
class/category/ARC/weak/exception probes. Its recipe performs upstream
initializer-section postprocessing. See `dyld-objc.md` and `objc4-port.md` for
the measured scope. Class realization, selector uniquing, autorelease and weak
tables stay within that one objc4 runtime.

The exact private callback version depends on the pinned objc4 release; current
Apple upstream has several generations. No registration shim is claimed to be
compatible without that port and its class/category/ARC/weak tests. Public
references: [objc4 OS adaptation](https://github.com/apple-oss-distributions/objc4/blob/main/runtime/objc-os.mm)
and [dyld notification contracts](https://github.com/apple-oss-distributions/dyld/blob/main/include/mach-o/dyld_priv.h).

## Bridge

x86_64 scalar and ordinary C callback calling conventions are compatible across
this boundary. This does not make Darwin's opaque objects interchangeable with
Linux objects. A guest pthread is an 8192-byte Darwin-layout object; its cleanup
stack is at byte 8 and its x86_64 GS-backed TSD array starts at byte 224. Native
threads remain separate records. No native `pthread_t` or attribute object is
handed directly between runtimes. TLV descriptors select an
image-specific template copied independently for each thread. The x86_64 TLV
thunk preserves GPRs (except its RAX return) and the legacy FP/SSE state as
required by the Darwin ABI. AVX-specific TLV preservation is not yet validated.

M2 synchronization currently maps guest mutex/condition addresses to separate
native records. Guest structures preserve the 64/48-byte Darwin layouts; mutex
attributes use their 16-byte guest layout and an internal Mine state. Static
Darwin initializer signatures and mutex type values are explicitly decoded,
including ERRORCHECK/RECURSIVE values that differ from Linux. Absolute timed
waits use realtime; Linux ETIMEDOUT is translated to Darwin 60. Mutex/condition/
rwlock attributes support process-private objects; process-shared mode returns
ENOTSUP. Reader/writer locks preserve the 200-byte public Darwin storage layout
and use separate native locks.
Darwin's boot-relative CLOCK_MONOTONIC maps to Linux CLOCK_BOOTTIME so suspend
time remains included; see Apple's public
[clock implementation](https://github.com/apple-oss-distributions/Libc/blob/main/gen/clock_gettime.c).
Layout and constants were checked against the public
[pthread types](https://github.com/apple-oss-distributions/libpthread/blob/main/include/sys/_pthread/_pthread_types.h),
[pthread interface](https://github.com/apple-oss-distributions/libpthread/blob/main/include/pthread/pthread.h),
and [initializer signatures](https://github.com/apple-oss-distributions/libpthread/blob/main/include/pthread/pthread_impl.h).

Thread cleanup executes guest records in reverse order, then up to four TSD
destructor passes with values cleared before callbacks. Dynamic keys occupy
256–767; framework keys use the fixed 10–255 range. Deleting a key clears its
slots across tracked threads before reuse. GS:0 and GS:8 expose the guest self
and errno pointers; GS:24 exposes the process-local thread port; GS:-8 exposes
the thread id. Linux TLS continues to use FS.
Sources for these ABI facts are Apple's
[private thread layout](https://github.com/apple-oss-distributions/libpthread/blob/main/src/types_internal.h),
[direct accessors](https://github.com/apple-oss-distributions/libpthread/blob/main/private/pthread/private.h),
and [TSD lifecycle](https://github.com/apple-oss-distributions/libpthread/blob/main/src/pthread_tsd.c).

Native workers are detached; the guest join state retains results until join or
detach and signals only after guest cleanup. This permits a worker to join main
after `pthread_exit`; the host main frame preserves mappings until all guest
workers finish. Returning from guest main still terminates the entire process.
`pthread_once` resets its initialization state if the initializer exits.
Deferred cancellation supports test/join/condition waits and Darwin's result
pointer value 1. Condition waits poll cancellation between bounded 20 ms native
waits and reacquire the mutex before guest cleanup. Native forced cancellation
is disabled. Asynchronous cancellation uses a thread-directed monotonic timer
only while a request is pending. The handler redirects guest execution to the
normal Darwin cleanup and TSD path after signal return. A request that arrives
in a native bridge retries when guest execution resumes. Cancellation of
arbitrary blocked native I/O and C++ unwind across host callbacks remain unsupported.

LLVM libunwind is built from the pinned, unmodified 20.1.8 source with Darwin
compact/DWARF support and real pthread rwlocks enabled. libSystem reexports the
resulting `/usr/lib/system/libunwind.dylib`. `_dyld_find_unwind_sections` supplies
mapped `__eh_frame` and `__unwind_info` ranges; `dladdr` identifies guest images
and exported symbols. Unknown host frames end the guest walk rather than being
mistaken for Mach-O. Remove-image callbacks are retained for actual removal;
closing a pinned image does not send a false removal notification. The probes
verify both frame encodings, cross a dylib boundary and repeat on worker stacks.
C++ personality functions and exception object management now come from
unmodified LLVM libc++abi. Tests cover both unwind encodings, cross-dylib and
cross-thread exception handling, cleanup, RTTI, static initialization and
termination. Host/guest unwinding remains unsupported; see `cxx-runtime.md`.
Upstream implementation:
[LLVM libunwind](https://github.com/llvm/llvm-project/tree/llvmorg-20.1.8/libunwind).

Bindings grouped by symbol can move backward within a segment. LLVM LLD's
`encodeBinding` writes the unsigned difference as ULEB128; Mine applies modulo
64-bit addition and bounds-checks each resulting pointer write. Both a real
cross-dylib RTTI probe and an invalid out-of-segment binding are tested.
Source: [LLD binding encoding](https://github.com/llvm/llvm-project/blob/llvmorg-20.1.8/lld/MachO/SyntheticSections.cpp).

`pthread_mach_thread_np` returns a stable, nonzero process-local Mine thread port
name for a live tracked thread, and zero for an invalid/finished thread. These
names support libc++abi's recursive-initialization detection and Darwin unfair
lock ownership. They are odd and greater than one, preserving the unfair-lock
contention bit used by separately compiled inline lock operations. They do not expose
Linux thread IDs and do not imply implementation of Mach messages or general
port-right operations.

Darwin unfair locks retain their 4-byte owner word. A cleared low bit marks
contention; Linux private futex wait/wake provides blocking, and a woken owner
retains contention so its unlock wakes remaining waiters. Recursive locks add
a 4-byte extra-acquisition count. Wrong-owner unlock, recursive acquisition of
a nonrecursive lock and failed owner assertions trap. The objc4 try-unlock SPI
returns false for a different owner. There is no native object stored in the
word or allocation registry tied to the lock's address. Adaptive-spin hints
permit bounded spinning; data-synchronization hints do not imply workqueue
support. Priority donation, shared-process locks, fork repair and newer timed
unfair-lock APIs remain unsupported. ABI references:
[public unfair locks](https://github.com/apple-oss-distributions/libplatform/blob/main/include/os/lock.h),
[recursive lock SPI](https://github.com/apple-oss-distributions/libplatform/blob/main/private/os/lock_private.h),
[owner/contended representation](https://github.com/apple-oss-distributions/libplatform/blob/main/src/os/lock.c).

The C SDK now combines Mine ABI declarations with the pinned compiler's builtin
headers. Formatting passes the explicit x86_64 va_list fields to the host and
has probes for register/stack arguments and long double. Standard streams use
the 152-byte Darwin FILE layout and a separately owned native stream; native
FILE pointers are never exposed. File streams, buffering, seeking, recursive
locks and wide orientation are implemented. Darwin inline getc/putc accessors
route through Mine helpers, while the host owns the actual buffer. Normal main
return and exit flush streams after guest finalization; _exit does not.
Locale objects own native locale data separately from Darwin layouts, with
explicit C byte and UTF-8 conversion state. See `cxx-runtime.md` for the tested
standard-library path and remaining locale/clock limitations.
Layout reference:
[Apple stdio declarations](https://github.com/apple-oss-distributions/Libc/blob/main/include/_stdio.h).

Guest-origin `syscall` instructions are identified by instruction address.
The supported Darwin calls translate Linux results to Darwin errno and carry
semantics. Unknown calls report `ENOSYS`. On kernels with inclusive SUD, only
the guest address interval dispatches through `SIGSYS`. Exclusive SUD also runs
with `TracerPid=0`. The ptrace fallback uses `PTRACE_GET_SYSCALL_INFO` and clone
tracing.

The SUD backend supports `fork`, `pthread_atfork` and `vfork`. The child
restores dispatch, retains the calling thread and applies Mach VM inheritance
and Darwin kqueue descriptor rules. `vfork` waits for child exit or `exec`,
using a private child address space. The `exec` family supports native
executables, shell-script resolution and PATH lookup. Executable x86-64 Mach-O
images enter a fresh loader in the calling PID, retaining the runtime prefix
and selected compatibility target. The ptrace backend returns `ENOTSUP` for
`fork`, `vfork` and Mach-O `exec`. The SUD `posix_spawn` path also starts
x86-64 Mach-O executables in the spawned PID after applying the ordered file
actions and signal attributes. Native children continue through host exec.

## Filesystem contract

Application bundles and application dylibs are opened read-only. Absolute
`/System/Library/` and `/usr/lib/` dependencies resolve under Mine's selected
runtime prefix. Application rpaths and loader/executable-relative dependencies
resolve against that application's dependency chain. The current working
directory is inherited; it is distinct from the app's Bundle/resource path.

M2 file APIs use explicit Darwin flag/structure conversion for open/stat, links,
directory iteration, permissions and timestamps. User documents use supplied host
paths; writable preferences/cache use `$XDG_DATA_HOME/mine` and
`$XDG_CACHE_HOME/mine` (defaulting to the standard user-local directories), with
separate app identities. The loader must not write into an app bundle. Those
directories are now provided by Foundation. Preference domains are written beneath
`$XDG_DATA_HOME/mine/preferences` with a domain lock and atomic replacement.

## Public reference specifications

- [LLVM MachO.h, llvmorg-20.1.8](https://github.com/llvm/llvm-project/blob/llvmorg-20.1.8/llvm/include/llvm/BinaryFormat/MachO.h)
- [Apple public Mach-O loader definitions](https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h)
- [Apple chained fixup formats](https://github.com/apple-oss-distributions/dyld/blob/main/include/mach-o/fixup-chains.h)
- [Apple TLV ABI reference, dyld-852.2](https://github.com/apple-oss-distributions/dyld/blob/dyld-852.2/src/threadLocalHelpers.s)

These references describe formats and observable ABI. Mine's implementations
are independently written. `mac-on-wayland` and its extracted closed-source
libraries may only serve as optional interface/behavior references; nothing
from that project enters production inputs or the install tree.
