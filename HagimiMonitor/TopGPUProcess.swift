import AppKit
import Darwin
import Foundation
import IOKit

/// TopGPUProcess 仅持有不可变的只读属性；所持有的 NSImage 为 ProcessIconCache 生成的固定位图，
/// 跨线程传递用于视图绑定，不进行并发修改。
struct TopGPUProcess: Identifiable, Equatable, @unchecked Sendable {
    let pid: pid_t
    let name: String
    /// 采样窗口内的 GPU 占用百分比(累计 GPU 时间增量 / 窗口时长)。
    let gpuUsage: Double
    /// 驱动记录的、采样窗口内占用时间最多的图形后端。
    let api: String
    let icon: NSImage?

    var id: pid_t { pid }

    static func == (lhs: TopGPUProcess, rhs: TopGPUProcess) -> Bool {
        lhs.pid == rhs.pid && lhs.name == rhs.name
            && lhs.gpuUsage == rhs.gpuUsage && lhs.api == rhs.api
    }
}

struct RawGPUProcess: Sendable {
    let pid: pid_t
    let path: String
    let fallbackName: String
    let gpuUsage: Double
    let api: String
}

nonisolated struct GPUClientTimes {
    let pid: pid_t
    let timeByAPI: [String: UInt64]
}

/// 记录完整枚举过的客户端，包括驱动尚未上报 AppUsage 的节点。
/// 枚举中途失败时 observedIDs 为 nil，仍可对两拍都读到的计数求差。
nonisolated struct GPUClientSnapshot {
    let counters: [UInt64: GPUClientTimes]
    let observedIDs: Set<UInt64>?

    func deltas(since previous: GPUClientSnapshot) -> [pid_t: [String: UInt64]] {
        var byPID: [pid_t: [String: UInt64]] = [:]
        for (id, client) in counters {
            let before = previous.counters[id]
            if let before {
                guard before.pid == client.pid else { continue }
            } else {
                // 只给确认在窗口内出现的客户端使用零基线。
                guard previous.observedIDs?.contains(id) == false else { continue }
            }

            for (api, time) in client.timeByAPI {
                let previousTime = before?.timeByAPI[api] ?? 0
                guard time > previousTime else { continue }
                byPID[client.pid, default: [:]][api, default: 0] += time - previousTime
            }
        }
        return byPID
    }
}

/// 面板与统计各持一份差分快照，每份由各自的串行采样队列读写。
nonisolated final class GPUDeltaCursor: @unchecked Sendable {
    private var previous: (clients: GPUClientSnapshot, timestamp: TimeInterval)?

    /// 读取驱动的累计 GPU 时间。基线未建立或窗口过短时返回 nil。
    func sample(
        limit: Int,
        includeSystemProcesses: Bool,
        excludedPID: pid_t? = nil
    ) -> [RawGPUProcess]? {
        guard let current = gpuTimePerClient() else { return nil }
        return consume(
            snapshot: current,
            at: ProcessInfo.processInfo.systemUptime,
            limit: limit,
            includeSystemProcesses: includeSystemProcesses,
            excludedPID: excludedPID
        )
    }

    func consume(
        snapshot current: GPUClientSnapshot,
        at now: TimeInterval,
        limit: Int,
        includeSystemProcesses: Bool,
        excludedPID: pid_t? = nil,
        responsiblePidOf: (pid_t) -> pid_t = responsiblePidResolver,
        parentOf: ((pid_t) -> pid_t?)? = nil,
        pathOf: (pid_t) -> String = executablePath
    ) -> [RawGPUProcess]? {
        let elapsed = previous.map { now - $0.timestamp }
        // 保留原基线，等累计到足够长的窗口再计算。
        if let elapsed, elapsed <= 0.5 { return nil }
        defer { previous = (current, now) }
        guard let previous, let elapsed else { return nil }

        var groups: [pid_t: (path: String, timeByAPI: [String: UInt64])] = [:]
        let parentIndex = ProcessParentIndex()
        let resolveParent = parentOf ?? { parentIndex.parent(of: $0) }

        for (pid, timeByAPI) in current.deltas(since: previous.clients) {
            let groupKey = processGroupKey(
                for: pid,
                responsiblePid: responsiblePidOf(pid),
                parentOf: resolveParent,
                pathOf: pathOf
            )

            if groups[groupKey] == nil {
                groups[groupKey] = (path: pathOf(groupKey), timeByAPI: [:])
            }
            groups[groupKey]?.timeByAPI.merge(timeByAPI, uniquingKeysWith: +)
        }

        var result: [RawGPUProcess] = []
        result.reserveCapacity(groups.count)

        for (groupKey, group) in groups {
            let gpuTime = group.timeByAPI.values.reduce(0, +)
            let usage = Double(gpuTime) / (elapsed * 1_000_000_000) * 100
            guard usage > 0 else { continue }

            let hostPath = group.path
            if shouldExcludeTopProcess(
                pid: groupKey,
                path: hostPath,
                includeSystemProcesses: includeSystemProcesses,
                excludedPID: excludedPID
            ) {
                continue
            }

            let fallbackName = hostPath.isEmpty ? "pid \(groupKey)" : (hostPath as NSString).lastPathComponent
            guard !fallbackName.isEmpty else { continue }

            let api = group.timeByAPI
                .filter { !$0.key.isEmpty }
                .max { lhs, rhs in
                    lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value
                }?.key ?? ""

            result.append(RawGPUProcess(
                pid: groupKey,
                path: hostPath,
                fallbackName: fallbackName,
                gpuUsage: usage,
                api: api
            ))
        }

        return Array(result.sorted { $0.gpuUsage > $1.gpuUsage }.prefix(limit))
    }
}


/// AGX 驱动的每进程累计 GPU 时间:IOAccelerator 服务的 user client 子节点
/// (AGXDeviceUserClient)在 AppUsage 属性里按图形 API 记录 accumulatedGPUTime。
/// user client 不在 service plane,IOServiceMatching 匹配不到,须从 IOAccelerator
/// 遍历子节点。纯 IORegistry 属性读取,无 user client open,沙盒下同样可用。
nonisolated private func gpuTimePerClient() -> GPUClientSnapshot? {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
        return nil
    }
    defer { IOObjectRelease(iterator) }

    var result: [UInt64: GPUClientTimes] = [:]
    var observedIDs = Set<UInt64>()
    var isComplete = true
    var foundAccelerator = false
    while true {
        let accelerator = IOIteratorNext(iterator)
        guard accelerator != IO_OBJECT_NULL else { break }
        defer { IOObjectRelease(accelerator) }
        foundAccelerator = true

        var childIterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &childIterator) == KERN_SUCCESS else {
            isComplete = false
            continue
        }
        defer { IOObjectRelease(childIterator) }

        while true {
            let client = IOIteratorNext(childIterator)
            guard client != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(client) }

            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(client, &id) == KERN_SUCCESS else {
                isComplete = false
                continue
            }
            observedIDs.insert(id)

            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(client, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any] else { continue }

            guard let creator = dict["IOUserClientCreator"] as? String,
                  creator.hasPrefix("pid "),
                  let pid = pid_t(creator.dropFirst(4).prefix(while: { $0.isNumber })),
                  let usage = dict["AppUsage"] as? [[String: Any]] else { continue }

            var timeByAPI: [String: UInt64] = [:]
            for entry in usage {
                guard let time = (entry["accumulatedGPUTime"] as? NSNumber)?.uint64Value else { continue }
                let api = entry["API"] as? String ?? ""
                timeByAPI[api, default: 0] += time
            }
            result[id] = GPUClientTimes(pid: pid, timeByAPI: timeByAPI)
        }
        if IOIteratorIsValid(childIterator) == 0 { isComplete = false }
    }
    guard foundAccelerator else { return nil }
    if IOIteratorIsValid(iterator) == 0 { isComplete = false }
    return GPUClientSnapshot(counters: result, observedIDs: isComplete ? observedIDs : nil)
}

/// 用 NSRunningApplication(pid:) 为 GPU 采样结果补齐本地化名与 App 图标。
/// 与 enrichCPU 同构,可在任意线程调用。
nonisolated func enrichGPU(_ rawProcesses: [RawGPUProcess]) -> [TopGPUProcess] {
    return rawProcesses.map { raw in
        let app = NSRunningApplication(processIdentifier: pid_t(raw.pid))

        let name = topProcessDisplayName(
            pid: raw.pid,
            path: raw.path,
            fallbackName: raw.fallbackName,
            localizedName: app?.localizedName
        )

        return TopGPUProcess(
            pid: raw.pid,
            name: name,
            gpuUsage: raw.gpuUsage,
            api: raw.api,
            icon: ProcessIconCache.icon(forPID: pid_t(raw.pid), path: raw.path)
        )
    }
}
