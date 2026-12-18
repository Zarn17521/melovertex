using System;
using System.Runtime.InteropServices;
using System.Threading;

namespace Ryujinx.Memory
{
    /// <summary>
    /// Owns a Strata Provider region for the lifetime of its imported MemoryBlock.
    /// The Provider release handshake is sent only after every HostTracked view is unmapped.
    /// </summary>
    public sealed class DonorMemoryLease : IDisposable
    {
        public MemoryBlock Memory { get; }

        private int _disposed;

        private DonorMemoryLease(MemoryBlock memory)
        {
            Memory = memory;
        }

        public static DonorMemoryLease TryAcquire()
        {
            if (!OperatingSystem.IsIOS())
            {
                return null;
            }

            int fd = -1;
            MemoryBlock memory = null;

            try
            {
                if (Native.ZNDonorAcquireRegion(out fd, out ulong size) != 1)
                {
                    return null;
                }

                if (fd < 0 || size == 0)
                {
                    TryReleaseNative();
                    return null;
                }

                memory = MemoryBlock.FromFileDescriptor(fd, size);

                int closeResult = MemoryManagerUnixHelper.close(fd);
                fd = -1;

                if (closeResult != 0)
                {
                    throw new SystemException("Failed to close the imported Donor region descriptor.");
                }

                DonorMemoryLease lease = new(memory);
                memory = null;

                return lease;
            }
            catch
            {
                if (fd >= 0)
                {
                    MemoryManagerUnixHelper.close(fd);
                }

                memory?.Dispose();
                TryReleaseNative();

                return null;
            }
        }

        public bool ConfirmMapped()
        {
            return Volatile.Read(ref _disposed) == 0 &&
                Native.ZNDonorConfirmRegionMapped(Memory.Size) == 1;
        }

        public void Dispose()
        {
            if (Interlocked.Exchange(ref _disposed, 1) != 0)
            {
                return;
            }

            try
            {
                Memory.Dispose();
            }
            finally
            {
                TryReleaseNative();
            }
        }

        private static void TryReleaseNative()
        {
            try
            {
                Native.ZNDonorReleaseRegion();
            }
            catch
            {
                // Standalone MeloNX has no Strata bootstrap symbol; provider cleanup is connection-scoped.
            }
        }

        private static partial class Native
        {
            [DllImport("__Internal", EntryPoint = "ZNDonorAcquireRegion", CallingConvention = CallingConvention.Cdecl)]
            internal static extern int ZNDonorAcquireRegion(out int fd, out ulong size);

            [DllImport("__Internal", EntryPoint = "ZNDonorConfirmRegionMapped", CallingConvention = CallingConvention.Cdecl)]
            internal static extern int ZNDonorConfirmRegionMapped(ulong mappedBytes);

            [DllImport("__Internal", EntryPoint = "ZNDonorReleaseRegion", CallingConvention = CallingConvention.Cdecl)]
            internal static extern int ZNDonorReleaseRegion();
        }
    }
}
