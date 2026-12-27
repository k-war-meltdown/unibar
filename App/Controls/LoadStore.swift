import Darwin
import Foundation
import Observation
import UniBarCore

/// The Mac's own counters at one moment. They only grow, so two of them make a reading.
private struct LoadSample: Sendable {
    var moment = ProcessInfo.processInfo.systemUptime
    var busy: UInt64 = 0
    var total: UInt64 = 0
    var memoryUsed: UInt64 = 0
    var received: UInt64 = 0
    var sent: UInt64 = 0
    private static let host = mach_host_self()

    static func take() -> LoadSample {
        var sample = LoadSample()
        sample.readProcessor()
        sample.readMemory()
        sample.readNetwork()
        return sample
    }

    private mutating func readProcessor() {
        var cores = natural_t(0), count = mach_msg_type_number_t(0), ticks: processor_info_array_t?
        guard host_processor_info(Self.host, PROCESSOR_CPU_LOAD_INFO, &cores, &ticks, &count) == KERN_SUCCESS, let ticks else { return }
        for core in 0..<Int(cores) {
            for state in 0..<Int(CPU_STATE_MAX) {
                let value = UInt64(UInt32(bitPattern: ticks[core * Int(CPU_STATE_MAX) + state]))
                total += value
                if state != Int(CPU_STATE_IDLE) { busy += value }
            }
        }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: ticks)), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
    }

    /// What Activity Monitor calls "Memory Used": apps, wired and compressed.
    private mutating func readMemory() {
        var pages = vm_statistics64()
        let room = MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        var size = mach_msg_type_number_t(room)
        let result = withUnsafeMutablePointer(to: &pages) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: room) { host_statistics64(Self.host, HOST_VM_INFO64, $0, &size) }
        }
        guard result == KERN_SUCCESS else { return }
        let own = UInt64(pages.internal_page_count), purgeable = UInt64(pages.purgeable_count)
        let used = (own > purgeable ? own - purgeable : 0) + UInt64(pages.wire_count) + UInt64(pages.compressor_page_count)
        memoryUsed = used * UInt64(getpagesize())
    }

    /// Only the "en" interfaces: Wi-Fi and cables. A VPN's traffic goes through them too and must not count twice.
    private mutating func readNetwork() {
        var path: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&path, 6, nil, &size, nil, 0) == 0, size > 0 else { return }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&path, 6, &bytes, &size, nil, 0) == 0 else { return }
        var offset = 0
        while offset + 4 <= size {
            let length = Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
            guard length > 0 else { return }
            if Int32(bytes[offset + 3]) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                var message = if_msghdr2()
                bytes.withUnsafeBytes { all in
                    withUnsafeMutableBytes(of: &message) { $0.copyMemory(from: UnsafeRawBufferPointer(rebasing: all[offset..<offset + $0.count])) }
                }
                var letters = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                if if_indextoname(UInt32(message.ifm_index), &letters) != nil, letters[0] == 101, letters[1] == 110 {      // "en"
                    received += message.ifm_data.ifi_ibytes
                    sent += message.ifm_data.ifi_obytes
                }
            }
            offset += length
        }
    }
}

/// Processor, memory and network. It reads only while somebody can see the numbers.
@MainActor @Observable final class LoadStore {
    private(set) var processor: Double?     // percent of all cores
    private(set) var memoryUsed: UInt64 = 0
    private(set) var received: Double = 0   // bytes per second
    private(set) var sent: Double = 0
    let memoryTotal = ProcessInfo.processInfo.physicalMemory
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var isInBar = false
    @ObservationIgnored private var popover: String?
    @ObservationIgnored private var loop: Task<Void, Never>?

    func start() { isRunning = true; update() }

    func stop() {
        isRunning = false
        loop?.cancel()
        loop = nil
    }

    /// The bar shows the processor reading all the time.
    func showInBar(_ on: Bool) { isInBar = on; update() }

    /// A popover with readings has opened. They stop by themselves when it closes.
    func show(in popover: String) { self.popover = popover; update() }

    private var isWanted: Bool { isRunning && (isInBar || (popover != nil && PopoverCenter.shared.openID == popover)) }

    private func update() {
        guard isRunning, isInBar || popover != nil, loop == nil else { return }
        loop = Task { [weak self] in
            var last = LoadSample.take(), wait = 1.0
            while true {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                guard isWanted else { loop = nil; popover = nil; return }
                let next = LoadSample.take()
                publish(last, next)
                last = next
                wait = 2
            }
        }
    }

    private func publish(_ old: LoadSample, _ new: LoadSample) {
        let seconds = new.moment - old.moment
        processor = LoadMath.percent(busy: (old.busy, new.busy), total: (old.total, new.total))
        received = LoadMath.rate(old: old.received, new: new.received, seconds: seconds)
        sent = LoadMath.rate(old: old.sent, new: new.sent, seconds: seconds)
        memoryUsed = new.memoryUsed
    }

    var processorText: String { processor.map { "\(Int($0.rounded()))%" } ?? "–" }
    var memoryText: String { memoryUsed == 0 ? "–" : Self.size(memoryUsed, .memory) + " of " + Self.size(memoryTotal, .memory) }
    var receivedText: String { Self.size(UInt64(received), .file) + "/s" }
    var sentText: String { Self.size(UInt64(sent), .file) + "/s" }

    private static func size(_ bytes: UInt64, _ style: ByteCountFormatStyle.Style) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: style, spellsOutZero: false))
    }
}
