using NUnit.Framework;
using Ryujinx.Memory;
using System;
using System.IO;

namespace Ryujinx.Tests.Memory
{
    public class FileBackedMemoryTests
    {
        [Test]
        [Platform(Include = "Linux")]
        public void ImportedFileBackingIsSharedAcrossMirrorsAndViews()
        {
            ulong pageSize = MemoryBlock.GetPageSize();
            ulong size = pageSize * 4;
            string path = Path.Combine(Path.GetTempPath(), $"ryujinx-donor-{Guid.NewGuid():N}.region");

            try
            {
                using FileStream file = new(path, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.ReadWrite);
                file.SetLength((long)size);

                using MemoryBlock backing = MemoryBlock.FromFileDescriptor(
                    file.SafeFileHandle.DangerousGetHandle().ToInt32(), size);
                using MemoryBlock mirror = backing.CreateMirror();
                using MemoryBlock alias = new(pageSize, MemoryAllocationFlags.Reserve | MemoryAllocationFlags.ViewCompatible);

                mirror.Write(0, 0x1234abcd);
                Assert.AreEqual(0x1234abcd, backing.Read<int>(0));

                alias.MapView(backing, pageSize, 0, pageSize);
                alias.Write(0, 0xbadc0de);
                Assert.AreEqual(0xbadc0de, backing.Read<int>(pageSize));
            }
            finally
            {
                if (File.Exists(path))
                {
                    File.Delete(path);
                }
            }
        }

        [Test]
        [Platform(Include = "MacOsX")]
        public void ImportedFileBackingSharesWritesAcrossMirrors()
        {
            ulong pageSize = MemoryBlock.GetPageSize();
            ulong size = pageSize * 4;
            string path = Path.Combine(Path.GetTempPath(), $"ryujinx-donor-{Guid.NewGuid():N}.region");

            try
            {
                using FileStream file = new(path, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.ReadWrite);
                file.SetLength((long)size);

                using MemoryBlock backing = MemoryBlock.FromFileDescriptor(
                    file.SafeFileHandle.DangerousGetHandle().ToInt32(), size);
                using MemoryBlock mirror = backing.CreateMirror();

                mirror.Write(0, 0x1234abcd);
                Assert.AreEqual(0x1234abcd, backing.Read<int>(0));
            }
            finally
            {
                if (File.Exists(path))
                {
                    File.Delete(path);
                }
            }
        }

        [Test]
        [Platform(Include = "Linux,MacOsX")]
        public void ImportedFileBackingRejectsInvalidArguments()
        {
            Assert.Throws<ArgumentOutOfRangeException>(() => MemoryBlock.FromFileDescriptor(-1, 4096));
            Assert.Throws<ArgumentOutOfRangeException>(() => MemoryBlock.FromFileDescriptor(0, 0));
        }
    }
}
