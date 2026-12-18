# MeloVertex RAM Donor Adapter — Implementation Plan

## Status

- Branch: `codex/melovertex-ram-donor-adapter-v1`
- Base: `XC-ios-ht`
- Current state: source audit plus an isolated file-backed shared-memory import primitive.
- Donor protocol/session integration and guest DRAM/heap mapping: **not implemented / not tested**.
- File-backed memory primitive: implemented; CI test added, but no successful run has been observed yet.
- No changes to Strata, NxNative, the donor ABI, or BOTW integration.

## Confirmed source path

1. `Ryujinx.HLE/Switch.cs` creates the guest DRAM backing block:
   `new MemoryBlock(configuration.MemoryConfiguration.ToDramSize(), MemoryAllocationFlags.Reserve)`.
2. The `Mirrorable` allocation flag is currently disabled there.
3. `Ryujinx.Cpu/AddressSpace.cs` builds two reserved address-space views and maps guest physical offsets from the backing `MemoryBlock` into both views using `MemoryBlock.MapView`.
4. `MemoryBlock.MapView` requires the source block to have `_sharedMemory != IntPtr.Zero`.
5. On iOS, `MemoryManagementUnix.CreateSharedMemory` and `MapSharedMemory` delegate to `MachJitWorkaround.AllocateSharedMemory`; the current implementation allocates with `vm_allocate`. `MachJitWorkaround.MapView` uses `vm_remap` from the current task's own address.
6. Therefore the existing iOS shared-memory handle is a same-process Mach VM address, not a donor file descriptor or a cross-process shared-region handle.

## Required adapter boundary

The donor region must be opened inside the emulator process from the trusted app-group region file supplied by the existing Strata provider protocol. Do not pass a raw file descriptor from the provider process and do not treat the provider's file path as trusted without the existing adapter's path, file-type, and size validation.

The implementation needs a backing-store abstraction that can represent both:
- the existing local Mach-allocated shared backing; and
- an externally supplied, file-backed shared region opened by the guest process.

The external region must expose a stable mapping source for the lifetime of every guest view. The emulator must map the same donor pages into the guest physical backing and both host address-space mirrors, with correct offsets and page alignment. It must not map the same physical offsets twice into overlapping guest ranges.

## Lifecycle and safety requirements

- Start a donor session only after the guest bundle identity and provider rendezvous are validated.
- Request a region only when the guest DRAM backing is actually ready to grow; preserve the provider's Auto quota policy.
- Validate the canonical app-group path, reject symlinks, require a regular file, and verify exact region size before mapping.
- Map donor pages only into an explicitly reserved guest-physical range. Do not replace the entire existing DRAM reservation blindly.
- Keep the donor mapping source alive until both address-space mirrors have been unmapped.
- On failure, roll back partial mappings in reverse order and leave the original local backing usable.
- Confirm mapping with the provider only after every required guest view is mapped successfully.
- Release only after all guest views are unmapped and the provider release handshake succeeds.
- Telemetry must distinguish provider-connected, session-open, region-opened, guest-backing-mapped, and guest-allocation usage. A mapped region is not proof of allocator usage.

## Implementation sequence

1. Add a native iOS file-backed mapping primitive with explicit ownership and cleanup; verify it independently using a small shared-file mapping test before wiring it into emulator memory.
2. Introduce a backing-store interface in `Ryujinx.Memory` without changing the existing `MemoryBlock` behavior for non-donor allocations.
3. Add an opt-in donor-backed range to the guest DRAM backing. Preserve local memory as the fallback and keep the donor region separate from JIT executable mappings.
4. Add the Strata provider client/session lifecycle in the iOS host layer. Reuse the established Strata protocol contract; do not invent a new ABI.
5. Add diagnostics for mapped bytes, guest physical range, page alignment, provider session state, and cleanup result.
6. Add unit/native mapping tests, then iOS device integration tests. Do not report PASS until real guest heap reads/writes and teardown are verified.

## Explicit non-goals

- `initialize-dualmapped` is the JIT dual-mapped code-cache initializer; it is not the RAM Donor hook.
- Do not modify `DualMappedJitAllocator` to implement RAM Donor.
- Do not change protected donor ABI baselines or the existing NxNative/BOTW adapter.
- Do not claim increased-memory entitlements grant a shared backing region; entitlement availability is a separate signing/runtime question.

## Current blocker

The first isolated layer is now present:
- `MemoryBlock.FromFileDescriptor(fd, size)` imports a validated shared file descriptor.
- Unix platforms duplicate the descriptor and map views from that descriptor.
- iOS maps the file with `MAP_SHARED`, retains the mapping address as the source for `vm_remap`, and releases it with `munmap`.
- A memory test checks writes through a mirror and a mapped alias against the same backing file.

This is only a low-level primitive. It does **not** yet prove that `vm_remap` of a file-backed mapping works on the target iOS release, and it is not connected to `Switch.Memory`, guest DRAM, the Strata broker endpoint, or a real guest heap. Do not enable it in production until CI and an iOS device test pass.

The next blocking work is to implement the Strata Library broker client in the MeloNX host process, acquire/release the Provider region with the existing protocol, then integrate the imported block at a guest memory range whose semantics are proven from the Ryujinx HLE allocation path. The current `Switch.Memory` is a contiguous DRAM block; a 768 MiB donor region cannot simply replace a multi-GiB DRAM block. A composite or explicitly mapped guest-heap design is required. No guest heap address or range is assumed.
