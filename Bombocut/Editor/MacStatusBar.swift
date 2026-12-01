import SwiftUI
import Darwin

/// Mac: a quiet strip along the window's bottom edge (inbox 2026-11-30). A hidden Dock slides up there, so
/// nothing you click often lives at that edge: just the project name, how busy the Mac is and the free disk,
/// plus Storage and Settings in the corner for the odd quick visit.
struct MacStatusBar: View {
    let projectName: String
    let storage: () -> Void
    let settings: () -> Void
    @StateObject private var stats = SystemStats()
    /// Sizes from `MacMetrics` (View > Control size).
    @Environment(\.mac) private var mac

    var body: some View {
        HStack(spacing: mac.pt(12)) {
            Label(projectName, systemImage: "film")
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.75))
            Spacer(minLength: 8)
            if let cpu = stats.cpu { item("cpu", String(format: loc("CPU %lld %%"), cpu)) }
            if let mem = stats.memory { item("memorychip", String(format: loc("Memory %@"), mem)) }
            if let free = stats.freeDisk { item("internaldrive", String(format: loc("%@ free"), free)) }
            HStack(spacing: mac.pt(4)) {
                corner("internaldrive", "Storage", storage)
                corner("gearshape", "Settings", settings)
            }
            .padding(.leading, 4)
        }
        .font(.system(size: mac.small, weight: .semibold))
        .padding(.horizontal, mac.pt(12))
        .frame(height: mac.statusHeight)
        .background(Theme.panel.opacity(0.6))
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .onAppear { stats.start() }
        .onDisappear { stats.stop() }
    }

    private func item(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(Theme.muted)
            .monospacedDigit()
            .lineLimit(1)
    }

    private func corner(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: mac.statusIcon, weight: .bold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: mac.pt(28), height: mac.pt(20))
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .help(loc(title))
        .accessibilityLabel(loc(title))
    }
}

/// How busy the Mac is (all cores, last two seconds), memory in use and free disk. Read every two seconds while
/// the strip is on screen.
@MainActor
final class SystemStats: ObservableObject {
    @Published var cpu: Int?
    @Published var memory: String?
    @Published var freeDisk: String?
    private var timer: Timer?
    private var last: (busy: UInt64, total: UInt64)?

    func start() {
        guard timer == nil else { return }
        read()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.read() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func read() {
        if let t = Self.cpuTicks() {
            if let l = last, t.total > l.total {
                let p = Double(t.busy - l.busy) / Double(t.total - l.total) * 100
                cpu = Int(p.rounded())
            }
            last = t
        }
        if let used = Self.memoryUsed() {
            let total = Double(ProcessInfo.processInfo.physicalMemory)
            let gb = Double(1 << 30)
            memory = String(format: "%.1f / %.0f GB", Double(used) / gb, total / gb)
        }
        // free space: asking macOS takes a long while (hundreds of ms), which blocked the main thread every two
        // seconds and made playback and zooming stutter (block 28). In the background, every 30 s.
        diskTick += 1
        guard diskTick % 15 == 1 else { return }
        Task.detached(priority: .utility) { [weak self] in
            let home = URL(fileURLWithPath: NSHomeDirectory())
            guard let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
                  let free = v.volumeAvailableCapacityForImportantUsage else { return }
            let text = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
            await MainActor.run { if self?.freeDisk != text { self?.freeDisk = text } }
        }
    }
    private var diskTick = 0

    private static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), sys = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + sys + nice, user + sys + nice + idle)
    }

    private static func memoryUsed() -> UInt64? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return nil }
        let page = UInt64(vm_kernel_page_size)
        return (UInt64(info.active_count) + UInt64(info.wire_count) + UInt64(info.compressor_page_count)) * page
    }
}
