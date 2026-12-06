# Source and runtime provenance

Mine's authored DNS-SD backend dynamically links the distribution's
`libavahi-client` and `libavahi-common`, licensed LGPL-2.1-or-later. Their
[source and license](https://github.com/avahi/avahi) are supplied by the host
package; this change vendors no Avahi implementation or binary. The tested
package and API references are recorded in `third_party/recipes/avahi-system.json`.

The separate host executable `apfs-fuse` mounts read-only APFS images through FUSE 3.
It is built from the unmodified source by Simon Gander and contributors under GPL-2.0-or-later.
The distribution installs the source, build configuration and license with the upstream inputs.

The guest Compression library uses Apple’s BSD-3-Clause LZFSE reference codecs.
The source archive and build recipe are pinned in `third_party/sources.lock.json`.
The distribution includes the original notice in `third_party/licenses/lzfse.txt`.

Mine's `src/`, `sdk/`, `tools/` and authored probes are original MIT-licensed
implementations. The runtime contains Mine's Mach-O `libSystem.B.dylib`, the
Linux ELF launcher/loader/bridge, and LLVM's source-built Mach-O
`system/libunwind.dylib`, `libc++abi.dylib` and `libc++.1.dylib`.
It also includes Swift's source-built `system/libsystem_blocks.dylib` and
Apple's source-built `libobjc.A.dylib` and `libobjc-trampolines.dylib` as described below.
libSystem also incorporates the source-built components described below.
The SDK's `libCrashReporterClient.a` is built from Mine's MIT-licensed
`src/support/crash_annotations.c`; its public ABI references are recorded in
`docs/diagnostics.md`.

LLVM Clang, LLD and llvm-ar are build tools, built from the official source archive pinned
in `third_party/sources.lock.json`. Their license is Apache-2.0 with LLVM
exceptions; the complete notice is `third_party/licenses/LLVM.txt`.
`third_party/patches/llvm-reexport-ordinals.patch` corrects LLD's library-ordinal
count after its additional reexport load command. The lock contains the patch
and original/patched source hashes; this does not modify LLVM runtime sources.
Compiler
builtin headers come from that same source-built toolchain. LLVM libunwind
20.1.8, libc++abi 20.1.8 and libc++ 20.1.8 are built for Darwin x86_64 using Mine's SDK, with no
upstream source patches; their source hashes, recipes and dependencies are
locked separately. The same release's libc++ headers are a separate SDK
component. Its `__config_site` is generated from the upstream template and
the checked-in recipe; the assertion handler is upstream's default. Installed
SDK files retain upstream license notices, and the complete LLVM notice is
included in the license tree. LLVM libc common-utility headers are a private
build dependency of libc++ floating-point charconv. Six unmodified compiler-rt
integer helpers and the unmodified C cleanup personality (`gcc_personality_v0.c`
with `int_util.c`) are compiled into libSystem. The personality has a separate
locked recipe and uses the source-built libunwind. The complete builtin-source
directory and recipe are installed with LLVM's notice. This is not the full
compiler-rt runtime. libc++ experimental libraries are not built.
The lock records
transitive **source component** dependencies; compiler and Linux build-system
prerequisites are host requirements, not bundled source dependencies.

The unmodified `gen/errlst.c` error-message table from Apple's official
`Libc-1439.141.1` release is compiled into libSystem. It retains Apple and
University of California copyrights and its APSL-2.0 and BSD-4-Clause notices.
The source release, commit and archive SHA-256 are recorded in the lock file;
`third_party/licenses/Apple-Libc.txt` contains the full Apple license. Installation
includes that license and the complete original source, including its BSD
conditions and disclaimer, under `share/mine/upstream/apple-libc/gen/errlst.c`.
No modifications are made to that upstream file.

The same locked release supplies the unmodified `stdlib/FreeBSD/getopt.c`
and `getopt_long.c`, installed with their source notices and license terms.
It also supplies `gen/FreeBSD/readpassphrase.c` under Todd C. Miller's ISC
license. Mine compiles it against its own public libc interfaces and installs
the original source, including its notice, under `share/mine/upstream/apple-libc/gen/FreeBSD/`.

The locked release also supplies the ISC-licensed `inet_net_pton.c` and
`inet_net_ntop.c` from `net/FreeBSD`. The installed source files preserve
the Internet Systems Consortium and Internet Software Consortium notices.
Mine adds a prefix-length bounds check in `inet_net_pton.c`.

This product includes software developed by the University of California,
Berkeley and its contributors.

OpenLibm v0.8.7, commit `9fbeafcd4f1b6ef6aa3946c1c8faead50f38a94d`, supplies
unmodified C/assembly units for binary64 math and binary32 math/rounding in
`system/libsystem_m.dylib`. The lock and `third_party/recipes/openlibm.json`
record the official JuliaMath archive and exact inputs. `OpenLibm.md` and the
installed source headers preserve the BSD, ISC, Sun and CMU notices. No
OpenLibm test-suite code is incorporated in Mine's runtime or authored tests.

The VLC decoder/filter profile uses that same pinned, unmodified OpenLibm
release for `cosh`, `sinh`, `tanh`, `hypot`, `atan2f`, `atanf`, `powf`, `sinf`,
`tanf`, `modff`, `cbrt`, `cbrtf`, `ceilf`, `expf`, `exp2f`, `frexpf`, `ldexpf`,
`llrint`, `llrintf`, `log10f`, `log2`, `log2f`, `logf`, `trunc`, `truncf` and `fmax`,
in addition to the previously supported math profile. The current recipe lists
81 compiled units and 65 public exports, including the later `hypotf`, `ldexpl`,
`expm1`, `log1p` and `llround` additions; `ldexp` and `ldexpf` are aliases of
`scalbn` and `scalbnf`. All additions use unmodified sources from that same locked
release. Internal argument-reduction and other helper units remain private. The
recipe records every source and export, and the per-file copyright and permission
notices remain with the installed source. The earlier 77-unit/60-export profile
and `work/vlc-ui/media-source-provenance.json` byte-for-byte audit of 76 units are
historical snapshots of the earlier source set. No source was taken from the
extracted macOS math library.

Mine's Linux media backend dynamically links a separate FFmpeg n8.0.1 build.
Its shared libraries are `libavcodec.so.62`, `libavutil.so.60`,
`libavformat.so.62`, `libswresample.so.6` and `libswscale.so.9`. The official
FFmpeg archive and its SHA-256 are pinned in `third_party/sources.lock.json`.
`tools/build_host_video.py` applies
`third_party/patches/ffmpeg-video-vulkan.patch` to a build copy of the source.
`third_party/recipes/ffmpeg-video.json` records the patch hash, the original
and patched hashes for all 16 files, and the exact configuration. The patch
covers Vulkan Video integration and frame handling, HEVC and AV1 decode,
MOV metadata, and ProRes encode, decode and DCT paths.

This configuration enables H.264, HEVC and AV1 hardware decoding through
VAAPI or Vulkan Video, H.264 and HEVC hardware encoding through VAAPI or NVENC,
software ProRes, AAC encoding and the selected audio and container paths.
GPL, nonfree, version-3 components and external-library autodetection are
disabled. The shared libraries identify their license as LGPL version 2.1 or
later. The install under `share/mine/upstream/ffmpeg-video` contains the complete
upstream source archive contents, the patch, headers, recipe, build script and
record needed to reconstruct the corresponding build. The license is installed
under `share/licenses/mine`. The replaceable shared libraries are installed
under `lib/mine/video`, separately from VLC's decoder and the system FFmpeg.
Linux graphics drivers and the NVIDIA user-space driver come from the host.
The CoreMedia, CoreVideo, IOSurface and VideoToolbox adapters are Mine-authored
MIT code.

Apple ICU-531.48, commit `c9613c452b84ab0bea6f86c40e914c406bbaef4a`, supplies
366 common/i18n units for `libicucore.A.dylib`, native data-generation tools,
text resources and supplied non-executable Unicode tables. Three patched files
address modern C++ syntax, unused unavailable includes, and unversioned Darwin
SDK names. Every original/patched file and archive hash is locked. The data
package is rebuilt and embedded; no extracted Apple system library is used.
Native ICU tool libraries are not installed. Installation includes the patched
source, recipe, patch, data-build record, public headers, `ICU.html` and
`ICU-Unicode.txt`, preserving their complete notices. This component is not
the closed-source Foundation framework; its precise profile is documented in
`docs/icu-runtime.md`.

The unmodified `src/BlocksRuntime/runtime.c`, `data.c`, `Block.h` and
`Block_private.h` come from the official Swift libdispatch
`swift-6.1.2-RELEASE` archive. Their commit, archive hash and build recipe are
locked. The complete upstream license, Apache-2.0 with the Swift Runtime Library
Exception, is retained in `third_party/licenses/Swift-Blocks.txt` and installed
with the runtime. The two upstream headers are also installed in the SDK with
their notices intact. This builds the C/C++ Blocks core and RR/RR2 callback
interfaces. Mine's separate MIT-licensed `src/blocks/nsblock.mm` registers
Objective-C classes in the original upstream concrete-class storage and
connects ownership callbacks to objc4; it does not modify these upstream files.
That adapter is installed under `share/mine/upstream/mine/blocks/`.

The unmodified `runtime/objc-blocktramps-x86_64.s` comes from Apple's official
`objc4-818.2` archive, under APSL-2.0. The full license is retained in
`third_party/licenses/Apple-ObjC.txt`. Installation includes that license and the
complete upstream assembly under `share/mine/upstream/objc4/runtime/`.
Mine's separate MIT-licensed `src/blocks/trampoline_tail.S` supplies a trailing
section byte needed for objc4's template-bound checks with LLD; the upstream
assembly is unchanged. This component is only the trampoline template library,
not the full objc4 object runtime. See `docs/blocks-runtime.md`.


The x86_64 and translated ARM64 guest Objective-C runtimes are built from the
official `objc4-818.2` archive at commit
`62b60ba0e56440e265ca576cc9f197e9af54c1bd`. The recipe records 31 base source
units, the ARM64 messenger and the installed public headers. Upstream notices
remain with the source. `third_party/patches/objc4-mine-platform.patch` modifies
11 upstream files under APSL 2.0. The source lock records the original and
patched hashes. The changes cover runtime configuration, register and cache
paths, tagged pointers, exception tracing, and interfaces for host thread
sampling and compiler runtime support. The install includes the runtime source
build copy, patch and recipe under `share/mine/upstream` and the full APSL
license under `share/licenses/mine`. Distribution of modified APSL-covered
source remains subject to the license's file notice and source availability
requirements. Mine's private platform declarations, GS accessors and build
scripts are MIT code. Initializer-section postprocessing follows the archive's
`markgc.cpp` on the dylibs built from source.

The unchanged `include/objc-shared-cache.h` build header comes from Apple's
pinned `dyld-852.2` archive, commit and hash recorded separately. It retains its
APSL notice; `third_party/licenses/Apple-dyld.txt` contains the complete license.
Only that header is used. No dyld executable or Apple shared cache is bundled.


Libdispatch itself is built from the same pinned official Swift archive and
commit as the Blocks core. Its 25 translation units, including `object.m`, use the Mine-authored
platform patch in `third_party/patches/libdispatch-mine-platform.patch` and the
recipe in `third_party/recipes/libdispatch.json`. The archive's Apache 2.0
license with Swift exception is in `third_party/licenses/Swift-Blocks.txt`;
individual Apple Apache and Berkeley BSD notices remain in the patched source.
The Berkeley queue header is also installed under `share/licenses/mine/libdispatch/`.
Public dispatch/os headers retain their original notices. Mine's bridge and ABI
declarations are original MIT code. Patches are applied to a build copy; the
shared official Blocks sources are unchanged. No second Blocks runtime is built.
The patched class-order file retains its upstream Apache notice. The 30-file
patch adds ObjC ownership while leaving Foundation/NSData bridging disabled.
Patched sources and configuration are installed under `share/mine/upstream/libdispatch/`.
The private MIT NSString declarations are installed separately as build sources,
not public Foundation SDK support. A separately source-built C dispatch fixture
is used only for link bootstrap and loader tests; it is not installed.

The executable dynamically uses the host glibc, libstdc++ and libgcc_s. These
are declared Linux platform requirements and are not copied into the install
tree. A future distribution that bundles them must add source locks/recipes.

VLC 3.0.24 is a separately downloaded, unmodified acceptance input, not a runtime
component or part of the Mine distribution. Its archive and inventory hashes
are recorded separately under `tests/integration/` and generated `artifacts/`.
Its own notices remain in the original application bundle.

Binary formats and ABI facts were checked against LLVM's `BinaryFormat/MachO.h`
at `llvmorg-20.1.8`, Apple's public Mach-O headers, and dyld's TLV ABI description.
These files were consulted as reference; none is copied into Mine's runtime or
SDK. Exact reference URLs are recorded in `docs/architecture.md`.

No Darling, Cocotron fork, old Mine implementation, extracted macOS system
framework, macOS private sysroot, or mac-on-wayland file is a production input.
The user's mac-on-wayland directory, including its extracted closed-source
libraries, is reference-only. Optional upstream graphics candidates are
assessed in `docs/graphics-references.md`; they are not runtime dependencies.
Keyed nib field names and bit values were also checked against the original
MIT-licensed `cjwl/cocotron` at `9cda7d719428a8ff940b134e391e511104ee0b5d`
(`NSCell.m`, `NSTextFieldCell.m`, `NSScrollView.m`, `NSClipView.m`). This is an
interface-format reference, not a vendored implementation or dependency. Mine
uses its own cell, font, scrolling and layout implementations. The reference's
complete notice is retained in `third_party/licenses/Cocotron-reference.txt`.
The field/bit references and their immutable URLs and SHA-256 values are
indexed in `work/vlc-ui/nib-open-source-references.json`. The user's Tahoe
extraction was read for BridgeSupport public API metadata only;
`work/vlc-ui/extracted-interface-metadata.json` records the source metadata
hashes and inspected records. None of its binaries, headers, resources, shaders
or implementation code is a build, link or installed runtime input.

Darwin socket, address-resolution and glob layouts were checked against the
Rust `libc` crate 0.2.191, revision
`ccc2ff4aaab962f7fde7b8edda7379c045b1ca12` (MIT OR Apache-2.0; MIT selected).
The CoreAudio/AudioToolbox/AudioUnit interface reference files were verified
byte-for-byte against `objc2-audio-toolbox`, `objc2-core-audio` and
`objc2-core-audio-types` 0.3.2, all from revision
`7b1abfd750a2cacaea71d6a56ecfb83cb7de560b`. Their package license expression is
`Zlib OR Apache-2.0 OR MIT`; the MIT option is selected for these references.
Only public names, constant values, C data layouts and callback signatures were
consulted. The Rust bindings and implementation bodies are not incorporated in
Mine's SDK, runtime or build inputs. Mine's host socket/glob adapters, PCM converter,
channel-layout handling and AudioUnit bridge are original MIT implementations.

The reference archives, metadata, complete upstream notices and full MIT terms
are retained in `work/vlc-ui/reference-licenses/`; immutable archive URLs,
digests and the eleven matching generated interface files are indexed in
`work/vlc-ui/interface-open-source-references.json`. The complete objc2 upstream
`LICENSE.md` also discusses its generated bindings' derivation from Apple SDKs
and the upstream authors' uncertainty about distribution of such derived work.
That statement is preserved; the package SPDX expression is not represented as
resolving that separate discussion. These are interface references rather than
vendored binding sources. `work/vlc-ui/media-source-provenance.json` records the
libc, OpenLibm, Cocotron and extraction reference boundaries together.

Rosemary's implementation is inspected as a behavioural reference. The user
prohibits code reuse; no Rosemary implementation, patch, generated code, test
body or binary is included. The offline audit index records interface names and
source locations. See `docs/rosemary-reference.md` for the revision and scope.

The Linux text backend statically links FreeType 2.13.3 under the FreeType Project License and HarfBuzz 10.4.0 under its per-file permissive licenses. Immutable source revisions, archive checksums and build recipes are in `third_party/sources.lock.json`. Installation includes the selected build sources and their notices. Fontconfig selects fonts installed on the Linux system. Wayland-client and xkbcommon are Linux desktop dependencies. The build generates xdg-shell bindings using the host wayland-scanner and stable protocol XML. The Wayland-server test peer is a development-only executable.

Mine's `NSString` grapheme segmentation uses official Unicode 16.0.0
properties and conformance vectors. The unmodified inputs are in
`third_party/unicode-graphemes/`. The source lock identifies UCD.zip and
`third_party/recipes/unicode-graphemes.json` records each member and digest.
`tools/build_graphemes.py` generates the property ranges used by Mine's C++
implementation of extended grapheme boundaries. The complete Unicode License
V3 is in `third_party/licenses/Unicode.txt`.

Foundation list and duration formatting use Unicode CLDR 48.2 locale templates
from [cldr-misc-full 48.2.0](https://registry.npmjs.org/cldr-misc-full/-/cldr-misc-full-48.2.0.tgz)
and [cldr-units-full 48.2.0](https://registry.npmjs.org/cldr-units-full/-/cldr-units-full-48.2.0.tgz).
`tools/build_cldr_list_patterns.py` verifies the source archive hashes and
regenerates `src/frameworks/Foundation/MineCLDRListPatterns.inc`.
The complete upstream notice is in `third_party/licenses/CLDR.txt`.

Foundation duration formatting adapts Swift Foundation's four Duration sources.
Their upstream revision and input digests are recorded in
`third_party/swift-foundation.lock.json`.

Foundation URL formatting and parsing adapt Swift Foundation's
`URLFormatStyle.swift` and `URLParseStrategy.swift` at commit
`adf36e67511da250565e10fb41a767a44eada16c`. The lock file records both
upstream and adapted source hashes. The original notices are retained under
`third_party/licenses/Swift-Foundation.txt`. The adaptation uses the guest
URL components, ICU IDNA and the existing Public Suffix List.

Mine's host transport builds curl 8.23.0 and Mbed TLS 3.6.7 as static
libraries from their locked upstream releases. The enabled transfer protocols
are HTTP and HTTPS. TLS uses the Linux CA bundle or the guest's configured
`SSL_CERT_FILE`. The source archives, recipes, and original license notices
are identified by `third_party/sources.lock.json`. The installed source
trees include Mbed TLS's third-party notices. Guest domain policy uses the
Public Suffix List snapshot identified by commit
`aae37acca5d0f3d09e7c1fe4da9024c514674ac9`. Its original data and MPL-2.0
license are supplied in `third_party/public-suffix/` and
`third_party/licenses/PublicSuffix.txt`.

The ARM64 guest `/usr/lib/libncurses.5.4.dylib` is built from Apple's open-source
`ncurses-79` release. It includes Apple's versioned ABI entry points and the
upstream terminfo descriptions for common terminals. The source archive and its
SHA-256 are in `third_party/sources.lock.json`. The ncurses and Apple modification
licenses are in `third_party/licenses/ncurses.txt`.

The ARM64 guest `libedit.3.dylib` uses Apple's `libedit-65` release, pinned in
`third_party/sources.lock.json`. It uses the bundled vis/unvis implementation
and queries the terminal process group through the guest `tcgetpgrp` adapter.
The upstream license is in `third_party/licenses/libedit.txt`.

CFNetwork embeds Mozilla's `ascii_pac_utils.js` proxy auto-configuration helpers
from Gecko blob `cedb1a0f212b15ecb86006146a04cdb597c9c38f`. The JavaScript is
unchanged inside the C++ string wrapper in `src/frameworks/CFNetwork/PACUtils.inc`.
The license is in `third_party/licenses/MPL-2.0.txt`.

The Harmony XAR engine uses the same pinned portable XAR and bzip2 sources as
the desktop runtime. The native build also uses the locked libxml2 sources and
the liblzma component of XZ Utils 5.8.4. The same release builds the
Mach-O `/usr/lib/liblzma.5.dylib` with POSIX threading for both guest
architectures. The liblzma license is in `third_party/licenses/liblzma.txt`.

The separate Mach-O library `libmine_sysvipc.dylib` uses the HSL file IPC
backend under LGPL-2.1-or-later. The build uses the vendored HSL revision
`636dc77072427472865357e363622430c1ce1bc5` with the adaptation recorded in
`third_party/recipes/hsl-sysvipc.json`. The installed component includes its
source and patch. The license is in `third_party/licenses/HSL-SysV-LGPL-2.1.txt`.

The guest `/usr/lib/libcurl.4.dylib` uses the same locked curl and Mbed TLS
releases. It uses the Mbed TLS Apache-2.0 option and retains the curl and ISC
notices. Mine's MIT guest configuration, address glue and POSIX portability
patch are recorded in `third_party/recipes/curl-guest.json`.

The Mach-O bzip2 library is built from Julian Seward's unmodified bzip2 1.0.8
release. The archive checksum and source list are in the lock and recipe.
The installed distribution includes its license in `bzip2.txt`.

The guest zlib dylib is built from the zlib 1.3.1 sources under the zlib license.
The XAR bridge links a source-built static library from the tpoechtrager/xar
port at `5fa4675419cfec60ac19a9c7f7c2d0e7c831a497`. Its BSD license is in
`third_party/licenses/xar.txt`. The installed XAR library sources retain their
per-file notices. Both source
archives and checksums are recorded in `third_party/sources.lock.json`. The
installed distribution includes `zlib.txt` and `xar.txt`.

The read-only NSXMLDocument/NSXMLElement/NSXMLNode adapter is original Mine MIT
code. It reuses the host distribution's libxml2 (>= 2.13), which the XAR bridge
already links dynamically, for parsing, immutable DOM traversal and XPath
node-set queries. The tested host version is 2.15.4. Libxml2's MIT notice is
preserved in `third_party/licenses/libxml2.txt` and installed. Its official
source and API are at [GNOME libxml2](https://gitlab.gnome.org/GNOME/libxml2).
No libxml2 binary is copied into the Mach-O runtime; it remains a host package
prerequisite. No extracted Apple XML implementation is incorporated.

NSUserDefaultsController, NSURLDownload and NSInvocation are Mine MIT code
reusing the existing defaults/KVO/editor, URL transport/run loop, and method
signature/Objective-C runtime facilities. NSURLDownload uses the already locked
curl and Mbed TLS; NSInvocation uses Mine-authored x86_64 assembly and adds no
libffi dependency.

The nested NSNib table-template factory and dealloc-time KVO removal fix are
Mine MIT code using the existing unarchiver, resource, layout and observation
facilities. The independent probes are also MIT; extracted Apple code and
VLC's template archives are not included in the runtime or test fixtures.

The Mine HTML rendering helper links the host distribution's WebKitGTK 4.1
and GTK 3. CoreAudio device properties use the host libpulse client library.
These ELF libraries are provided by the Linux distribution. Upstream source
and licensing are available from [WebKit](https://webkit.org/licensing-webkit/),
[GTK](https://www.gtk.org/) and [PulseAudio](https://www.freedesktop.org/wiki/Software/PulseAudio/License/).

The Mine CGL/OpenGL/NSOpenGL adapter is independent MIT code and dynamically
links the host EGL dispatcher. The tested libglvnd version is 1.7.0, with source
at [NVIDIA/libglvnd](https://github.com/NVIDIA/libglvnd). Its permissive notice is
included as `third_party/licenses/libglvnd.txt` and installed. This software is
based in part on the work of the Khronos Group. The EGL/OpenGL driver is selected
from the host distribution; it is not copied into Mine. The CGL and authored
NSOpenGL window/GLSL probes also run with
[Mesa](https://docs.mesa3d.org/license.html) 26.2.6's llvmpipe. NSOpenGL uses
resizable EGL pbuffers, reads the driver-rendered frame and composites it through
Mine's existing window backend; it adds no copied graphics implementation.
No NullMoth plugin, kernel extension, shader translator or Apple graphics binary
is incorporated. The separate licenses and reference boundary are documented in
`docs/graphics-references.md`.

The MIT `src/platform/workspace.cpp` bridge uses the same host GTK 3 stack,
GdkPixbuf and GLib/GIO. GLib/GIO and GTK use LGPL-2.1-or-later; the host
GdkPixbuf package identifies LGPL-2.0-or-later. Their source and notices are at
[GLib](https://gitlab.gnome.org/GNOME/glib), [GTK](https://gitlab.gnome.org/GNOME/gtk),
and [GdkPixbuf](https://gitlab.gnome.org/GNOME/gdk-pixbuf).
The installed distribution includes the LGPL 2.1 text in `GLib-LGPL-2.1.txt`;
the LGPL 2.0 and GPL texts are also installed. Host Adwaita/hicolor icons are
looked up at runtime and are not copied into Mine. The host Adwaita package
offers CC-BY-SA-3.0 or LGPL-3.0-only; its original assets and notices are in
the [Adwaita icon theme repository](https://gitlab.gnome.org/GNOME/adwaita-icon-theme).
These system shared libraries and themes remain replaceable host dependencies.

CoreGraphics and ColorSync compile the MIT-licensed Little CMS 2.20 core from the locked
upstream archive. The source list and hashes are recorded in
`third_party/recipes/lcms2-guest.json`. The accompanying license is
`third_party/licenses/Little-CMS.txt`.

CoreGraphics builds its bitmap decoder from the vendored stb_image 2.30 header.
Mine uses its MIT license option. The pinned revision and digest appear under
`stb-image` in the source lock. Installation includes the header and `stb.txt`.
ImageIO uses stb_image_write 1.16 from the same pinned commit for baseline JPEG
output, selecting its MIT license alternative. Its separate `stb-image-write`
source-lock entry records the unmodified header digest. Installation preserves
that header and the shared complete stb license notice.

The ICNS container and classic RGB RLE/mask reader are original Mine MIT code;
embedded PNG/JPEG data is passed to this same stb decoder. The standard menu,
action and search symbols are drawn by Mine code, not copied Apple artwork.
The nib resource/layout adapters, search fields, menu delegates, read-only
accessibility metadata/overrides and sysfs IOKit service catalog are also Mine
MIT implementations. The catalog reuses Mine's Mach send rights and adds no
third-party kernel or IOKit implementation. Layout direction reuses the locked
ICU runtime, and CoreServices forwards exp2 to the existing OpenLibm build.
No implementation code or system library from the macOS extraction is added.

The window lifecycle/persistence adapters, xdg-shell move/fullscreen/size/opacity
requests, fixed-scalar invocation forwarding, outline persistence and partial
table reloads are Mine-authored MIT code. The nine-part image painter, cubic
circular-arc adapter, appearance inheritance and masked visual-effect tint
fallback also reuse Mine's existing renderer and runtime. Public API documents
and the original application's call sites were used to identify requirements;
no Apple, VideoLAN, GNUstep or DarwinKit implementation file is incorporated.
The appearance fallback does not implement compositor backdrop blur. This work
adds no new third-party runtime source dependency.
The limited uncompressed TIFF reader and archived bitmap-representation adapter
are also original Mine MIT code. Only format facts from the public
[TIFF 6.0 specification](https://www.itu.int/itudoc/itu-t/com16/tiff-fx/docs/tiff6.pdf)
are used; the specification and any third-party TIFF implementation are not
copied into the distribution.

The Wayland clipboard client is generated from the host distribution's
`ext-data-control-v1.xml` in wayland-protocols. Its copyright holders are
Simon Ser (2018), Ivan Molodetskikh (2019) and Neal Gompa (2024). The installed
distribution includes the unmodified XML and its permission notice in
`share/mine/upstream/wayland-protocols`.

The MIT-licensed Mine status-item helper (`src/platform/status_item.cpp`)
dynamically links the Linux distribution's KStatusNotifierItem and Qt 6 Widgets
libraries. KStatusNotifierItem's public header identifies Marco Martin and KDE
contributors and uses LGPL-2.0-or-later. Its source and notices are maintained
in the [KDE KStatusNotifierItem repository](https://invent.kde.org/frameworks/kstatusnotifieritem).
Qt Core, Gui, Widgets and DBus are used under Qt's LGPL-3.0 option; see
[Qt's license text](https://doc.qt.io/qt-6/lgpl.html) and the
[Qt Base source repository](https://code.qt.io/cgit/qt/qtbase.git/).
These unmodified shared libraries remain host dependencies, replaceable by
ABI-compatible distribution builds. Mine does not bundle their binary copies.
The installed helper source and build recipe are supplied under
`share/mine/upstream/mine/status-item`, with the license texts in
`share/licenses/mine`. The development environment currently provides
KStatusNotifierItem 6.31.0 and Qt 6.12.0; these are host versions, not locked
guest runtime source inputs.

The normal Metal/MetalKit backend and its AIR/metallib/MSL adapters reuse the
independently authored MIT sources in `experimental/metal`. Their host build
dependencies are LLVM 23 (Apache-2.0 WITH LLVM-exception), SPIRV-Tools
(Apache-2.0), the MIT SPIR-V enumerant header, and Vulkan-Headers
(Apache-2.0 OR MIT). The Vulkan loader, EGL, libdrm and actual GPU drivers remain
host packages; no proprietary driver or extracted Apple library is bundled.
Full source commits, archive/header identities, upstream locations, license
texts and rebuild instructions are retained in `experimental/metal/third_party`
and installed under `share/mine-metal`. See its `dependencies.lock.json` and
`NOTICES.md` for the component-specific terms.

The HarmonyOS build can package MobileGL as a separate shared library under
LGPL-3.0. The device candidate used MobileGL revision
`a54c7b49c9d89d7fe19ab6eaab1e5f0ef26c0ee1` with the
`third_party/patches/mobilegl-ohos-exclude-glx.patch` platform guards. The
packager includes MobileGL's upstream copyright notice and license texts.
[MobileGL source](https://github.com/MobileGL-Dev/MobileGL/tree/a54c7b49c9d89d7fe19ab6eaab1e5f0ef26c0ee1)

The optional HarmonyOS DMG reader builds 7-Zip 26.06 as the separate
`libmine_7zip.so` shared library. The package includes the pinned upstream
archive, build recipe, and the GNU LGPL and other notices supplied by upstream.
[7-Zip source](https://github.com/ip7z/7zip/releases/tag/26.06)

The optional Darwin Swift core is built from the official Swift 6.0.3 release
(commit `6a862d2eb7128ff1f317b07e8ad1a6da939775f3`) under Apache-2.0 with
the Swift Runtime Library Exception. Its source/host compiler archives and
compiler identity are locked in `third_party/swift-runtime.lock.json`; the
upstream license is retained in `third_party/licenses/swift-LICENSE.txt`. The
Linux host toolchain is used only to compile the Darwin library and is not
installed in the guest runtime. The source builder also reuses the existing
locked LLVM/OpenLibm/libdispatch/objc4 dependencies with their notices. The
optional install component supplies licenses, source locks, recipes and build
records alongside the generated Mach-O runtime and Swift module resources.
See `docs/swift-runtime.md` for the exact supported core subset; SwiftUI,
CoreData and Darwin Foundation/Concurrency overlays are separate work.

The optional `MINE_BUILD_SWIFT_FOUNDATION` target builds the bounded Date /
ReferenceConvertible slice from Swift Foundation 6.0.3 and Swift Corelibs
Foundation 6.0.3 under Apache-2.0 with Runtime Library Exception. Exact sources,
changes and hashes are recorded in `third_party/swift-foundation.lock.json`.
Licenses are `third_party/licenses/Swift-Foundation.txt` and
`third_party/licenses/Swift-Corelibs-Foundation.txt`. The String bridge is Mine MIT
code calling the real source Swift runtime and Mine NSString storage.

The Foundation `AttributedString` overlay uses the locked Swift Foundation
6.0.3 Unicode and attribute-run sources with Swift Collections 1.1.2's Rope,
Ordered Collections and internal utilities. These collections are built into
the Mach-O Foundation image from the official source archive. The source lock
records the hashes and the local patch for reflection, Cocoa conversion and
Mine's NSString search. Swift Collections retains its original notices and
Apache-2.0 license with Swift Runtime Library Exception in
`third_party/licenses/Swift-Collections.txt`.

The optional Swift Foundation build also builds the real nominal CoreGraphics
CGFloat value type from the matching official Swift Corelibs Foundation6.0.3
source under Apache-2.0 with Runtime Library Exception. Its source lock and
explicit exclusion of the standalone tgmath wrapper section are recorded in
`third_party/swift-coregraphics.lock.json`; the existing
`third_party/licenses/Swift-Corelibs-Foundation.txt` license applies. Mine's
Foundation module re-exports that source-built CoreGraphics module.

The optional `MINE_BUILD_SWIFT_NATURAL_LANGUAGE` target compiles the genuine
ObjectiveC and NLTokenizer Swift overlays from the official Swift 5.0 release
under Apache-2.0 with the Swift Runtime Library Exception. Exact upstream and
adapted source hashes are locked in `third_party/swift-sdk-overlays.lock.json`;
the complete license is `third_party/licenses/swift-LICENSE.txt`. The ObjectiveC
source is unchanged. The tokenizer Swift source only converts the existing
SDK's unsigned token index explicitly. The public ObjectiveC module declarations and
autorelease-pool shim are Mine MIT code using the normal source-built objc4
headers and runtime. Mine's MIT C/ObjC NLTokenizer implementation reuses the
existing licensed ICU tokenizer and shared Unicode grapheme helper; it does
not include Apple's NaturalLanguage library or linguistic model.

The Swift os overlay uses the legacy os_log and os_signpost sources from the
official Swift 5.0 release under Apache-2.0 with the Swift Runtime Library
Exception. The source and license hashes are in `third_party/swift-os.lock.json`.
Mine supplies the MIT declarations and stderr logging backend. See
`third_party/licenses/swift-LICENSE.txt` for the complete license.

The Swift Observation runtime uses five Swift sources and two C++ lock/TLS
sources from the official Swift 6.0.3 release without source modifications.
The transactional `Observations` sequence comes from Swift 6.2 with an explicit
`next()` witness for Mine's Swift 6.0 compiler. These sources are licensed under
Apache-2.0 with the Swift Runtime Library Exception. Exact revisions and source
hashes are in `third_party/swift-observation.lock.json`.
The complete license is `third_party/licenses/swift-LICENSE.txt`.

The guest SQLite runtime is built from the official, unmodified SQLite 3.49.1
amalgamation under the authors' public-domain dedication and blessing. Its
archive and three source files are pinned in `third_party/sources.lock.json`
and `third_party/recipes/sqlite.json`; see `third_party/licenses/SQLite.txt`.
It uses Mine's real POSIX file/lock/mmap/thread implementation for disk and WAL
storage. Mine's CoreData store code is independently authored MIT code; its
own SQLite schema does not implement Apple's private store format.

The Mine MIT CommonCrypto adapter reuses OpenSSL EVP from the host libcrypto
already required by XAR on Linux. HarmonyOS builds can link the same adapter
against a HarmonyOS ARM64 OpenSSL installation at `MINE_OPENSSL_OHOS_PREFIX`.
It implements a bounded AES streaming API through
opaque handles, without copying a cipher implementation. OpenSSL 3 is licensed
under Apache-2.0; see `third_party/licenses/OpenSSL.txt`. API contract references,
source identities and the supported profile are in
`third_party/commoncrypto.lock.json`.

The optional `MINE_BUILD_SWIFT_COMBINE` target builds the real synchronous
OpenCombine dataflow implementation from the OpenSwiftUIProject fork, revision
619bbc8d09c42921745f38659aebc0fb9a9ccde3, under MIT. The complete MIT notice is
`third_party/licenses/OpenCombine-MIT.txt`; the archive, source profile and two
Demand subtraction fixes are pinned in `third_party/opencombine.lock.json`.
The source also contains the Apple open-source libplatform lock declaration
header under Apache-2.0; its notice remains in that file and the complete
license is `third_party/licenses/OpenCombine-libplatform-Apache-2.0.txt`. Its
optional private lock implementation is disabled; the helper uses the existing
public unfair lock and C++ recursive mutex support. Two Swift concurrency
adapter files and the separate Foundation/Dispatch adapters are outside this
profile. The source-built Combine namespace is a binary compatibility
candidate; matching imported names does not establish Apple's metadata,
witness-table or private-layout ABI.

The Swift Foundation source subset also includes the genuine NSURL-backed
nominal URL core from the official Swift 5.0 SDK overlay, under Apache-2.0 with
the Swift Runtime Library Exception. Source/license hashes, scope and explicit
SDK adaptations are recorded in `third_party/swift-foundation.lock.json`; the
complete license is `third_party/licenses/swift-LICENSE.txt`. It retains the
Foundation.URL nominal and real Objective-C reference ownership. Mine's existing
MIT NSURL implementation supplies URI parsing, file paths and filesystem
operations. The resource-value/bookmark/Data/error groups and Darwin file-ID
resolution are outside this source profile; a matching type name or export is
not a claim of complete Apple binary ABI.

## SoundAnalysis open classifier backend

The model identity is Google YAMNet classification-tflite version1,
not Apple's Version1 classifier. Its trained weights/class map and official
tflite-runtime2.14.0 use Apache2.0; NumPy1.26.4 and its bundled libraries retain
their upstream notices. See third_party/recipes/soundanalysis-yamnet.json for
fixed public artifact SHA256/URLs, YAMNet-Apache-2.0.txt, NumPy-1.26.4.txt and
SoundAnalysis-NOTICE.txt. These large open artifacts are fetched to the cache,
not committed. The host requires existing CPython3.11 and the existing LGPL-only
FFmpeg swresample/avutil build. The Mine API/worker/adapter sources are MIT.
Only three identifiers have semantic aliases; Apple taxonomy, calibration and
accuracy equivalence are not claimed.

Vision animal recognition can use the Apache-2.0 EfficientDet-Lite0 model from
the [LiteRT release](https://huggingface.co/litert-community/efficientdet).
`third_party/recipes/vision-efficientdet.json` pins the model revision and SHA256.
The worker shares the installed SoundAnalysis interpreter and wheels and
exposes cat and dog detections from the model's COCO labels.

The shared Swift Foundation source includes the fixed-layout Data and byte
protocol implementations from the official Swift 5.0 SDK overlay, licensed
under Apache-2.0 with the Swift Runtime Library Exception. The existing complete
`third_party/licenses/swift-LICENSE.txt` applies. Exact upstream and adapted
source identities, bounded APIs and source fixes are recorded in
`third_party/swift-foundation.lock.json`. Mine's MIT memory/I/O support delegates
to the existing System, NSData and file operations. The genuine source-built
ObjectiveC overlay supplies a consistent BOOL/NSZone type contract to Foundation
and ordinary optimized clients; its existing source/license lock is retained.
This does not certify the complete Apple Data/Foundation binary ABI.

### Swift Foundation Data owner bridges

`StringEncoding.swift`, `StringDataBridge.swift` and `KeyedUnarchiverBridge.swift` select complete APIs from Swift `swift-5.0-RELEASE` NSStringEncodings.swift, NSStringAPI.swift and NSCoder.swift, licensed under Apache-2.0 with the Swift Runtime Library Exception. Original notices are retained; Mine modifications are marked and exact source hashes are in `third_party/swift-foundation.lock.json`. The small MineValueShims.h forwarding helper is MIT.

### Swift Foundation UUID bridge

`UUID.swift` is adapted from official Swift `swift-5.0-RELEASE`, Apache-2.0 with Swift Runtime Library Exception. Its original notice is retained, changes are marked, and its exact source hash is pinned in `third_party/swift-foundation.lock.json`. Mine forwards actual existing NSUUID generation/parse/format and hashes the real 16-byte value.

### Swift Foundation Array bridge

`ArrayBridge.swift` and `NSStringHashableBridge.swift` select complete bridge conformances from official Swift `swift-5.0-RELEASE` NSArray.swift/NSString.swift, Apache-2.0 with Swift Runtime Library Exception. Original notices are retained and exact source hashes pinned in `third_party/swift-foundation.lock.json`. They use the genuine shared SwiftCore storage/runtime and Mine Foundation objects.

### Swift CoreMedia time overlay

The complete CMTime.swift and CMTimeRange.swift are from official Swift `swift-5.0-RELEASE`, Apache-2.0 with Swift Runtime Library Exception. Original notices are retained and exact hashes pinned in `third_party/swift-coremedia.lock.json`. Mine's rational-time/range C backend and SDK/tool integration are independently authored MIT implementations of public API contracts.

### Swift Foundation CFError and Error description bridge

The complete CFError:Error conformance and Error.localizedDescription selection in `NSErrorBridge.swift` come from official Swift `swift-5.0-RELEASE` NSError.swift, Apache-2.0 with Swift Runtime Library Exception. Exact source hashes and Mine's Swift6 embedded-object adaptation are in `third_party/swift-foundation.lock.json`. Mine's CF getter/create/copy facade reuses the actual NSError object family; its SDK, storage and forwarding code are MIT. The shared NSError layout follows the already licensed open Swift6 ErrorObject header ABI.

### Optional SwiftUI source profile and Swift concurrency

OpenSwiftUI (MIT, revision 808ef19d5658a05ebbdfd60fe431d7559e8bc9cf)
supplies the selected SwiftUI View/graph/data and SPI sources. The
OpenAttributeGraph MIT shims (revision 46f2e1b832fa9626bd88f62ba34ba0b799b5206c)
use the real MIT Compute 0.6.0 engine (revision
ef29bc336a16cee2091eb30b0a3aef606d2163d9). The Compute source build
uses the already locked Apache-2.0 Mbed TLS 3.6.7 SHA-1 implementation
and guest zlib. License texts and provenance are recorded in
`third_party/swiftui-hosting.lock.json`. The selected View/AppKit
hosting and finite graph shape have not been qualified for Apple
private SwiftUI binary ABI.

The optional Swift concurrency module compiles the official locked
Swift 6.0.3 sources under Apache-2.0 with Swift Runtime Library
Exception. Mine selects the real upstream fallback paths for Darwin
thread QoS and Mach vouchers. The exact source lock and original
license are shared with the normal Swift runtime build.

## MIT Kerberos GSSAPI

Mine’s GSS framework links the host MIT Kerberos GSSAPI library through its
MIT-licensed Darwin ABI adapter. See `third_party/licenses/MIT-Kerberos.txt`
for the upstream license and `third_party/recipes/gss-mit-system.json` for
the provider identity. The host library is a system dependency.

SwiftSystem 1.3.2 is included under Apache-2.0 with the Swift Runtime Library Exception. Its license is retained in src/libraries/System/LICENSE.txt. The two Darwin interop adaptations use Mine errno and its nonvariadic open bridge. Mine authors the AppleArchive stream, AA/YAA parser and zlib extraction subset under MIT. The selected source and limitations are recorded in third_party/swift-applearchive.lock.json.

The SCNVector3 scalar constructors use the official Swift 4.2 SceneKit overlay under Apache-2.0 with Runtime Library Exception. The selected source, upstream template hash and license are recorded in third_party/swift-scenekit.lock.json. The retained license is third_party/licenses/Swift-SceneKit.txt.

The `_errno` Swift overlay selects the official Swift 6.0.3 errno property and
its LibcOverlayShims getter/setter logic, under Apache-2.0 with the Swift
Runtime Library Exception. Mine adapts those two storage accesses to its
genuine thread-local `__error()` and uses the supported moved-declaration ABI
annotation to preserve `Darwin.errno` symbols. The selected upstream and local
source hashes and adaptations are in `third_party/swift-errno.lock.json`; the
complete license is `third_party/licenses/swift-LICENSE.txt`. `libswiftDarwin`
re-exports this same implementation. This does not implement other Darwin SDK
overlays or add an empty force-load marker.

The CoreFoundation Swift overlay selects the complete historical `_CFObject`
protocol and its genuine hash/equality default methods from the official Swift
5.0 release, Apache-2.0 with Swift Runtime Library Exception. The only source
adaptation converts Mine's C UInt8 Boolean result with `!= 0`; hashing and
equality call the existing normal CoreFoundation C implementation. Exact
upstream/local hashes are in `third_party/swift-corefoundation.lock.json`; the
complete license is `third_party/licenses/swift-LICENSE.txt`. This is a genuine
protocol overlay, not a complete modern CoreFoundation Swift SDK.
The Swift CoreFoundation provider also re-exports the existing source-built
CoreGraphics nominal CGFloat implementation for original two-level binds;
that implementation retains its own upstream license and source lock.

### NVIDIA codec API headers

The hardware H.264 encoder uses the FFmpeg project’s nv-codec-headers tag
`n12.1.14.0` under MIT. The locked source, original header notices and
`third_party/licenses/nv-codec-headers-MIT.txt` are retained. FFmpeg remains
a source-built LGPL-2.1-or-later configuration with GPL, nonfree and version3
features disabled. NVIDIA’s runtime driver is an external system dependency
and is not redistributed.

The CryptoKit SHA256 Swift provider selects real HashFunction/Digest/SHA256/
SHA256Digest code from official Swift Crypto 3.8.0 under Apache-2.0. Its exact
commit, archive, selected source hashes and bounded adaptations are recorded
in `third_party/swift-cryptokit.lock.json`; the full license is retained in
`third_party/licenses/Swift-Crypto.txt`. Mine's typed Native/System bridge is
MIT and reuses the already linked Apache-2.0 OpenSSL EVP SHA256 backend; no
BoringSSL implementation or Apple CryptoKit library is distributed. The existing
OpenSSL notice remains in `third_party/licenses/OpenSSL.txt`. Other CryptoKit
algorithms, public key and authentication/encryption APIs remain unimplemented.

### Darwin Swift Dispatch overlay

The optional `MINE_BUILD_SWIFT_DISPATCH` target uses the Swift 5.0 Darwin Dispatch
overlay and DispatchOverlayShims from the official Swift repository, under
Apache-2.0 with the Swift Runtime Library Exception. Exact original and adapted
source hashes are in `third_party/swift-dispatch.lock.json`; the complete license
is `third_party/licenses/swift-LICENSE.txt`. API notes come from the separately
locked Swift libdispatch 6.1.2 source, with its original notices and license
retained. The overlay extends real ObjC libdispatch classes. Its bounded profile
excludes five unsupported Swift event factories; it does not manufacture events.
Mine's declaration glue and normal build integration are MIT.

### Swift Network path overlay

The Network path, interface and monitor subset adapts the public API shapes
from official Swift 5.0 `stdlib/public/SDK/Network/NWPath.swift`, under
Apache-2.0 with the Swift Runtime Library Exception. The locked commit,
original source hash and adaptations are in `third_party/swift-network.lock.json`;
the complete license is `third_party/licenses/swift-LICENSE.txt`. Mine's
Linux routing, netlink and GCD backend is MIT. This provider implements
actual path monitoring; it does not provide the connection, listener or TLS APIs.

### Swift regular expressions

The `_RegexParser` and `_StringProcessing` libraries use the complete matching
Swift 6.0.3 parser, engine and C Unicode sources from the official
`swiftlang/swift-experimental-string-processing` repository. The upstream code
is unmodified and licensed under Apache-2.0 with the Swift Runtime Library
Exception. Commit, archive and individual source hashes are recorded in
`third_party/swift-stringprocessing.lock.json`. The complete license is
`third_party/licenses/swift-LICENSE.txt`. Mine's source build integration is MIT.


## OpenBSD libc FTS

Mine adapts OpenBSD's libc `fts.c` revision 1.62 (blob
`de6b92382b7f99967eb38562084e5f51579318fc`) to the Darwin guest ABI.
Copyright (c) 1990, 1993, 1994 The Regents of the University of California.
The BSD 3-Clause terms and disclaimer accompany the source in
[src/system/fts.c](src/system/fts.c).

## BSD string hash table

Mine builds `stdlib/FreeBSD/strhash.c` and uses `include/strhash.h` from the
locked Apple Libc archive. Copyright 1990 Terry Jones and Jordan Hubbard,
PCS Computer Systeme, GmbH., Munich, West Germany.

All rights reserved. This is unsupported software and is subject to change
without notice. The author makes no representations about the suitability of
this software for any purpose. It is supplied "as is" without express or
implied warranty.

Permission to use, copy, modify, and distribute this software and its
documentation for any purpose and without fee is hereby granted, provided
that the above copyright notice appears in all copies, that both the
copyright notice and this permission notice appear in supporting
documentation, and that the name of the author is not used in advertising
or publicity pertaining to distribution of the software without specific,
written prior permission.

## BSD pathname expansion

The guest pathname matcher adapts `gen/FreeBSD/glob.c` from Apple Libc
`Libc-1439.141.1`. Copyright (c) 1989, 1993 The Regents of the University
of California and copyright (c) 2011 The FreeBSD Foundation. The BSD
3-Clause terms accompany the [adapted source](third_party/apple-glob/glob.c).
The upstream and adapted file digests are in the
[source lock](third_party/apple-glob/source-lock.json).

## libnatpmp

Mine uses the NAT-PMP client from libnatpmp, revision
`134fc89e2781e154e40042641f4d8bcbe42579f1`, for the DNS-SD IPv4 NAT mapping API.
Copyright (c) 2007-2022, Thomas BERNARD. The BSD 3-Clause license accompanies
the adapted sources in [third_party/libnatpmp](third_party/libnatpmp/LICENSE).

## Netlib BLAS and CLAPACK

The ARM64 guest vecLib libraries use Netlib CLAPACK 3.2.1, including
its reference BLAS routines and selected f2c support functions. The
four CBLAS matrix-multiplication entry points come from the Netlib
CBLAS distribution. The upstream terms for CLAPACK and f2c are in
[third_party/licenses/Netlib-CLAPACK.txt](third_party/licenses/Netlib-CLAPACK.txt).
