import SwiftUI

struct PerformanceOverlayView: View {
    @StateObject private var memoryMonitor = MemoryUsageMonitor()

    private var donorIsMapped: Bool {
        ZNDonorIsConnected() == 1
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 9) {
                Text("SYSTEM")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.62))

                HStack(spacing: 12) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Memory Used")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                        Text(memoryMonitor.formatMemorySize(memoryMonitor.memoryUsage))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                }

                HStack(spacing: 12) {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("RAM Donor")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                        HStack(spacing: 5) {
                            Circle()
                                .fill(donorIsMapped ? Color.green : Color.orange)
                                .frame(width: 6, height: 6)
                            Text(donorIsMapped ? "Region mapped" : "Not connected")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(.white.opacity(0.12), lineWidth: 1)
            }
        }
        .fixedSize()
    }
}
