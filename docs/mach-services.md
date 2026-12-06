# Mach thread, VM and Foundation IPC services

The thread and VM services manage threads, loaded images and VM memory objects
within a Mine process. The x86_64 implementations support the
OS operations used by objc4's PC-sampling cache collector and Block trampoline
remapping. Source-built objc4 now runs object/ownership/exception probes; see `objc4-port.md`.

## Thread endpoints and ownership

`mach_task_self_` names the current supervised task. Each registered guest
thread has a distinct odd port name, also stored in Darwin GS slot 3. The runtime
holds one cached thread reference while the thread runs. `pthread_mach_thread_np`
borrows that name; `mach_thread_self` acquires another reference.

`task_threads` snapshots the live registered guest threads and acquires one
reference for each returned endpoint. Its array is page-backed VM storage.
Callers must deallocate each port reference and separately `vm_deallocate` the
array. Freeing the array does not release its ports; `pthread_join` does not
consume references obtained through Mach APIs.

On thread completion the runtime releases its cached reference. Remaining user
references become dead names, including for detached threads. Port type and
reference queries expose this transition. Releasing the last dead-name reference
removes the name. Names are not recycled between different threads. Null/dead
sentinel deallocation and reference/type queries use the Darwin constants.

The task endpoint itself is currently borrowed and cannot be deallocated through
this subset (`KERN_NOT_SUPPORTED`). Thread suspension and queries into another
task's thread namespace remain open.

## Named services

Mine's Mach bootstrap subset resolves same-user endpoints and delivers simple
messages with optional reply rights through Linux Unix datagram sockets.
It also transfers up to 16 inline Mach port descriptors per message across
processes on both guest architectures. Local receive ports can provide
`MAKE_SEND`, `MAKE_SEND_ONCE`, and existing `COPY_SEND` rights. An imported
reusable send right can be forwarded with `COPY_SEND`. Linux passes the
underlying socket capabilities with `SCM_RIGHTS`, and the receiver assigns
names in its own namespace when it reads the message. Dropping an unread
message releases the attached sockets. Several requests may share the same
receive port and keep their independent send-once reply rights.

`mach_bootstrap_rights` exercises actual sends and replies in both translation
directions, forwarding, failed sends, and reads with undersized buffers.
The port descriptor path applies to bootstrap connections and imported endpoints.
Receive-right migration, descriptor move dispositions, and cross-task
no-senders/dead-name notifications remain open.

### Out-of-line memory

`MACH_MSG_OOL_DESCRIPTOR` carries physical-copy and virtual-copy requests
through local receive ports and across the bootstrap datagram transport on
x86_64 and ARM64. Each nonempty payload is copied once into a sealed Linux
memfd. The receiver obtains a private writable guest VM mapping backed by that
snapshot. A write to the original or the receipt cannot modify the other copy.
This backing strategy eagerly snapshots virtual-copy input. It avoids copying
all payload bytes again on receipt and has no original-page sharing guarantee.

A successful send with `deallocate` releases the covered source pages from
Mine's non-loader VM mappings. Failed sends preserve them. A cross-process
send waits for the receiver's queue admission before transferring ownership.
A receiver rolls back a queued message if it cannot acknowledge the sender
before the latter closes admission. The sender can bound that wait with
`MACH_SEND_TIMEOUT`. A zero timeout allows no additional wait for the round
trip. `mach_msg_destroy` and `vm_deallocate` release acquired receipt mappings.
An undersized receive with `MACH_RCV_LARGE` keeps the snapshot queued. A
discarded message closes its attachments. A bad copyout address also cleans
up its proposed receipt mappings and port names.

`mach_ool_memory` covers payloads over 2 MiB, mixed memory and port descriptors
over bootstrap, both translation directions, re-sending receipt memory with
ownership transfer, normal and stale kqueue copyout buffers, and timeout
cancellation with a stopped peer. Each message can contain 16 descriptors and
64 MiB of memory payload. A receive port admits at most 128 MiB of queued memory
payload. Local messages support memory descriptors. OOL port arrays, volatile
memory sends and in-process mixed port descriptors remain open.

Foundation's `-[NSXPCListener initWithMachServiceName:]` publishes a listener
whose name clients use with `-[NSXPCConnection initWithMachServiceName:options:]`
on x86_64 and ARM64. Registration is scoped to the effective user and Linux
runtime directory. The listener holds a kernel file lock until invalidation
or process exit. A second listener cannot acquire that name while it is held.
Each registration points to a fresh anonymous Unix socket address, so an old
endpoint cannot address a restarted listener. The transport checks the kernel
peer credentials before the client sends data or the listener accepts it.

The named Foundation path uses Mine's NSXPC RPC and class-policy
implementation. It handles running same-user services and can activate
session jobs explicitly submitted through `SMJobSubmit` with `MachServices`.
`nsxpc_job_activation` exercises that path and checks registration, launch,
requests, and job removal. Privileged services, system launchd configuration
discovery, and the Apple XPC wire protocol remain open.

`nsxpc_mach_service` runs independent Mach-O server and client processes,
including sessions that cross between x86_64 and ARM64. It covers duplicate
registration, an isolated runtime directory, clean and forced shutdown, and
reuse of the service name after a crash.

### Public C XPC connections

`libxpc` publishes named listeners and authenticates peers through the same
per-user service registry and Unix stream transport as Foundation. C XPC and
Foundation retain distinct message protocols. The C transport accepts typed
dictionaries with nested arrays and dictionaries, strings, data, UUIDs, numeric
values, dates, booleans, and nulls.

Activation and suspension govern send and event delivery. Clients can submit
ordered messages and send barriers, receive queued events, and send synchronous
or asynchronous requests. Received dictionaries supply the remote connection
and a single-use reply association. Client connections can connect to a restarted
listener on the next send. Pending replies from the previous stream receive an
interruption error without replaying the requests. The `xpc_connections` test
covers typed round trips, queue targeting, cancellation, malformed frames,
peer credentials, and listener restarts across both guest architectures.

`xpc_connection_create` can also locate an Application XPC service by bundle
identifier and attach to its `xpc_main` listener. It uses Foundation's existing
bundle validation and task launch. The private endpoint checks both process IDs
and the effective user before delivering messages. The service process belongs
to the connection. The test launches an embedded service through the C API on
each guest architecture and checks a request and reply.

Apple wire interoperability, privileged bootstrap, anonymous endpoints, and
descriptor or shared-memory transfer remain outside this coverage. See
[Apple's C XPC connections](https://developer.apple.com/documentation/xpc/xpc-connections).

## Real register sampling

`thread_get_state` supports `x86_THREAD_STATE64`: 21 64-bit fields, 42 natural
words, in Darwin order. It returns the actual Linux signal context: general
registers, RIP, RSP, flags and segment selectors. It does not synthesize a guest
program counter. A thread executing host bridge code therefore has a host RIP.
Floating-point, vector, exception and debug state flavors remain unsupported.

The supervised child reserves Linux `SIGRTMAX`, installs a `SA_SIGINFO` handler
and unblocks it in every registered thread. A pre-existing handler causes
initialization to fail. Future guest signal translation must preserve this
private reservation. The handler uses a retained thread record, lock-free
atomics and a futex wake; it takes no pthread lock and allocates no memory.
The existing supervisor forwards this signal to its target thread.

Requests are serialized. The registry lock protects the live TID through
`tgkill`, so completion cannot let an unrelated recycled TID receive a request.
Completion also wakes an outstanding request. Dead targets return
`MACH_SEND_INVALID_DEST`; a request that cannot start sampling within two seconds
returns `KERN_ABORTED`. Once the handler starts writing, the buffer is not reused
until it publishes the complete state. Invalid flavors/short buffers fail
without changing the caller's state/count. Sampling does not suspend the target
after the captured instant and does not provide Darwin scheduling guarantees.

The private signal preserves native and guest errno. Its interruption of native
`nanosleep` resumes the remaining sleep instead of becoming a guest-visible
`EINTR`. This is not an implementation of general guest signals or cancellation.

## VM objects, protection and remapping

The loader and VM service share one region registry. It records backing objects,
object offsets, current/maximum protection and inheritance values. Each object
has a Linux shared anonymous mapping retained internally by the runtime. Guest
mappings are real shared aliases created with `mremap`'s zero old-size operation;
their page permissions are applied separately. No file descriptor is opened or
retained for VM storage. The extra internal address range shares physical pages
with its guest aliases; it is not registered as guest executable code.

`vm_allocate`/`mach_vm_allocate` create zero-filled read/write storage. `ANYWHERE`
ignores the incoming address. Fixed allocation rounds down the address, rounds
up size and first reserves the destination using `MAP_FIXED_NOREPLACE`.
Collisions leave the previous mapping intact. Reserving before allocating an
internal backing object also prevents that internal mapping from taking the
requested guest address. Owned `OVERWRITE` replaces pages with fresh zero-fill.
Partial deallocation preserves the surviving pieces and their object offsets.

`vm_remap`/`mach_vm_remap` support fixed/anywhere placement, alignment masks,
overwrite, multiple source objects, overlapping source/destination intervals and
in-place copying. `copy=FALSE` keeps the same storage: writes and atomic updates
through either address affect the other. `copy=TRUE` creates an independent,
eager snapshot before replacing any destination, including in-place replacement.
This provides copy isolation, not physically lazy copy-on-write or an atomic
snapshot of concurrently modified application data. Objects remain alive while
any alias refers to them, even after the original address is deallocated.

Legacy remap rounds down the source and rounds size separately. With
`VM_FLAGS_RETURN_DATA_ADDR`, it covers the complete byte interval and returns the
corresponding offset in the target. Current/maximum output protections are the
intersection across the source pieces; individual target pieces preserve their
respective permissions. `vm_protect`/`mach_vm_protect` change current permissions
within their maximum or lower the maximum, reducing current permissions as
needed. A request that exceeds the maximum fails. Loader segments retain both
Mach-O protection fields, and invalid initial/maximum combinations are rejected.

Mapping metadata and the next executable-range snapshot are prepared before
replacing or protecting existing guest mappings. Failed native replacements
restore the original pieces when necessary. An unrecoverable restoration failure
terminates with a `vm_mapping` diagnostic rather than continuing with mismatched
metadata. Native mapping/protection errors are returned as Mach errors, and
argument errors do not turn into guest errno changes.

Zero-size allocation returns address zero; zero-size deallocation/protection
succeeds; zero-size remap and overflowing intervals fail. The SDK exports the
4096-byte page size, mask and shift for this target. VM tag bits are accepted but
no tagged accounting is claimed. Inheritance values are retained in the region
records; guest `fork` and its inheritance behavior are not implemented.

These operations currently cover VM-service allocations, remapped aliases and
loader image mappings. Unregistered stack/heap/host mappings and intervals with
unowned holes return `KERN_NOT_SUPPORTED`, including already released intervals.
Other tasks, general Mach IPC, `VM_PROT_COPY`, POSIX mmap interfaces, physical
lazy COW and complete address-space management remain future work.

## Executable mappings and syscall supervision

The loader establishes image permissions through the same VM registry. New
executable aliases and protection changes therefore update the supervisor, as do
partial release, overwrite and image cleanup. Copies of Mach-O text and generated
code use Darwin syscall translation just like original loaded text.

The parent reads an immutable complete snapshot of executable ranges. Three
shared buffers, an active index and one reader index let child writers publish a
new snapshot without overwriting the one being read. A writer always has an
available buffer and never waits for the parent; the parent does not take a lock
that a stopped tracee could hold. Region updates are serialized in the child.
Unchanged executable pages remain classified throughout updates to other pages.
The existing 4096-range capacity is checked before mapping changes; adjacent
executable regions are coalesced in the published snapshot.

## Evidence and provenance

`mach_threads.c` executes a real Mach-O assembly loop with known RIP bounds and
R12/R13 contents, concurrent observers, mutually sampling peers, interrupted
sleep, short-buffer/error paths, balanced task lists and live/dead port queries.
It also races sampling against both joined and detached thread completion.
`mach_vm.c` checks zero-fill, fixed collisions, overwrite, partial release and
refilling the same address, concurrent allocations and explicit scope errors.
A separate invocation faults after deallocation, demonstrating native unmapping.
`vm_remap.c` checks multi-object shared aliases, concurrent atomic writes,
independent copies, overlapping/in-place remap, surviving aliases, permissions,
legacy/data-offset rounding and aligned placement. It remaps actual Mach-O text
into a data-plus-text allocation and executes Darwin syscalls from the new text.
Other threads continue making syscalls while an intervening executable page is
protected, removed and replaced. Separate invocations fault on readonly writes
and disabled execution, check a syscall at a page boundary, and confirm ordinary
file-descriptor allocation before and after VM operations.

Mine's implementation and SDK declarations are independently authored. Public
ABI and operation contracts were checked against Apple's published
[XNU thread interface](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/osfmk/mach/thread_act.defs),
[port services](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/osfmk/ipc/mach_port.c),
[VM services](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/osfmk/vm/vm_user.c)
and [return codes](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/osfmk/mach/kern_return.h).
Those reference files are not compilation inputs. No macOS binary library or
mac-on-wayland file is used. No native Mac oracle comparison has been performed.

The Linux backing operation is documented in the primary
[mremap interface reference](https://man7.org/linux/man-pages/man2/mremap.2.html).
The bootstrap transport uses [Linux Unix sockets](https://man7.org/linux/man-pages/man7/unix.7.html).
No kernel source or external runtime was copied into this implementation.
