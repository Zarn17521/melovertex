# MeloVertex RAM Donor Adapter — Implementation Status

## Branch and scope

- Feature branch: `codex/melovertex-ram-donor-adapter-v1`
- Base branch: `XC-ios-ht`
- Strata ABI and protected donor baselines: unchanged.
- NxNative/BOTW adapter: unchanged.
- No changes have been made to `XC-ios-ht` itself.

## Implemented source path

### File-backed shared memory

- `MemoryBlock.FromFileDescriptor(fd, size)` imports a validated shared file descriptor.
- Linux/macOS duplicate the descriptor and map aliases from that descriptor.
- iOS maps the file using `mmap(MAP_SHARED)`, retains the mapping address as the source for `vm_remap`, and releases the source mapping with `munmap`.
- The imported `MemoryBlock` owns its mapping handle but not the original descriptor.

### HostTracked private allocator

- HostTracked partitions now share one private-memory allocator per process address space.
- The allocator can accept a persistent external `MemoryBlock` without disposing it when an individual allocation is freed.
- Normal local allocations remain the fallback when the donor pool cannot satisfy an allocation.
- Donor source memory is retained until the complete HostTracked address space has unmapped its views.

### Guest heap trigger

- `KPageTableBase.SetHeapSize` has a heap-expansion hook.
- `KPageTable` requests a donor only for an application process using `MemoryManagerHostTracked`.
- Donor acquisition is attempted at the first non-zero application heap expansion, not at emulator startup.
- The first successful HostTracked mapping after attachment triggers the Provider map acknowledgement.
- On process teardown, address-space views and the native page table are disposed before the donor lease unmaps the source and sends the Provider release handshake.

### Strata native bridge

- `ZNDonorAdapter.swift` resolves the existing `ZNLiveProcessCopyDonorBootstrap` symbol.
- It uses the endpoint and guest identity supplied by that bootstrap; it does not invent a bundle ID or app-group ID.
- It negotiates protocol version 1 and the existing shared-region/map-ack/release-ack features.
- It requests an Auto-capacity region with a 64 MiB minimum and host-page alignment.
- It validates the app-group container path, rejects absolute/traversal paths, requires the expected Donor region directory, opens with `O_NOFOLLOW`, and verifies regular-file type and exact size with `fstat`.
- The file descriptor is handed to C# only after validation.
- C# imports the descriptor into `MemoryBlock`, closes the descriptor, and retains a lease until all HostTracked views are gone.

## Verification

- Linux: CPU memory-manager build passed.
- Linux: HLE integration build passed.
- Linux: memory test suite passed, including imported file-backed mirror/alias write visibility.
- macOS: CPU memory-manager build passed.
- macOS: HLE integration build passed.
- macOS: memory test suite passed; the alias test is intentionally Linux-only because the existing suite excludes alias tests on macOS.
- iOS Swift bridge type-check: an initial CI run found the unavailable Swift `RTLD_DEFAULT` macro; the lookup was corrected to its Darwin default-handle bit pattern. A fresh CI run is required to verify that correction.
- No iPhone device build or runtime test has been completed.

## Important limitations still to verify

1. The iOS `vm_remap` path must be tested with a file-backed `mmap(MAP_SHARED)` source on the actual target iOS release.
2. The Provider map acknowledgement currently occurs after the first guest heap view is mapped, while the full region remains imported as the HostTracked backing pool. Verify that this matches the Provider's expected mapped-byte semantics.
3. Confirm that the Swift-exported C symbols are visible to the NativeAOT emulator dylib through `DllImport("__Internal")` in the real MeloNX app.
4. Verify the exact Strata endpoint/peer PID behavior in the hosted MeloNX process.
5. Run a real guest heap growth/read/write/shrink/teardown test and confirm no stale mappings or Provider leases remain.
6. The 768 MiB donor pool is a private-backing allocator pool, not a replacement for the multi-GiB `Switch.Memory` DRAM block. If the pool is exhausted, normal local HostTracked backing remains available.

## Do not claim yet

- Do not claim iOS runtime PASS.
- Do not claim a real game has used 768 MiB of Donor memory.
- Do not claim guest allocator usage from mapped-region size alone.
- Do not merge the draft PR until the fresh CI run and iOS device lifecycle test pass.
