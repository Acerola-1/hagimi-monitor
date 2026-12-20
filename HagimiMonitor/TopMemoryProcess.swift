import AppKit
import Darwin
import Foundation
import os

/// TopMemoryProcess 仅持有不可变的只读属性；所持有的 NSImage 为 ProcessIconCache 生成的固定位图，
/// 跨线程传递用于视图绑定，不进行并发修改。
struct TopMemoryProcess: Identifiable, Equatable, @unchecked Sendable {
    /// 归属进程的 pid(responsible pid)。同一 App 的多个子进程合并后,以宿主进程 pid 为准。
    let pid: pid_t
    let name: String
    /// 进程真实内存占用(phys_footprint),与活动监视器"内存"列口径一致。
    /// 合并后为该 App 全部子进程的内存总和。
    let memoryUsage: UInt64
    /// App 图标。命令行进程或取不到时为 nil,视图侧回退到占位图标。
    let icon: NSImage?

    var id: pid_t { pid }

    // icon 不参与判等:NSImage 非 Equatable,且每次刷新都是新引用;若纳入判等会让
    // SwiftUI 每个周期都认为整行变化而无谓重绘。同 pid、同名、同内存即视为同一行。
    static func == (lhs: TopMemoryProcess, rhs: TopMemoryProcess) -> Bool {
        lhs.pid == rhs.pid && lhs.name == rhs.name && lhs.memoryUsage == rhs.memoryUsage
    }
}

/// 系统进程的可执行文件所在路径前缀。匹配这些前缀的视为系统进程,
/// 在用户关闭"显示系统进程"时过滤掉。参考活动监视器的进程分类。
nonisolated let systemProcessPathPrefixes: [String] = [
    "/System/",
    "/usr/",
    "/sbin/",
    "/bin/",
    "/private/",
    "/Library/Apple/",
    "/Library/Filesystems/",
]

/// 系统进程判定:常驻白名单(alwaysVisibleSystemAppMarkers)放行,否则系统路径排除。
/// 五类 TOP 采样(CPU/内存/GPU/磁盘/网络)共用,避免口径分叉。调用方传入的必须是
/// 分组后的宿主路径:组内虚机即使位于 /System,也不单独决定这一组的去留。
/// 路径空表示宿主已退出的孤儿分组,也视为系统进程。
/// `/usr/local/` 是 Data 卷上的第三方安装位,要在 `/usr/` 前缀之前放行,否则
/// Apple container 这类本地软件会被当成操作系统丢掉。
nonisolated func isSystemProcessPath(_ path: String, includeSystemProcesses: Bool) -> Bool {
    if includeSystemProcesses { return false }
    let isAlwaysVisible = alwaysVisibleSystemAppMarkers.contains { path.contains($0) }
    if isAlwaysVisible { return false }
    if path.hasPrefix("/usr/local/") { return false }
    return path.isEmpty || systemProcessPathPrefixes.contains { path.hasPrefix($0) }
}

/// TOP 列表统一的进程过滤条件：在系统进程规则之外，面板实时排行可排除指定宿主 pid
/// （通常为本应用自身），避免打开面板查看占用时因自身瞬时开销挤占前 5 名。
/// 排除判定先于 `includeSystemProcesses`，即使用户开启“显示系统进程”也不让自身上榜。
nonisolated func shouldExcludeTopProcess(
    pid: pid_t,
    path: String,
    includeSystemProcesses: Bool,
    excludedPID: pid_t? = nil
) -> Bool {
    if let excludedPID, pid == excludedPID {
        return true
    }
    return isSystemProcessPath(path, includeSystemProcesses: includeSystemProcesses)
}

/// 系统目录下但仍应始终显示的 App(按可执行文件路径片段匹配)。
/// 有意为之的特例:目前仅 Safari。它是用户主动使用的浏览器,网页(WebContent)内存
/// 常占大头,但宿主进程在 /System/ 下会被系统进程规则误杀,导致网页内存完全不计入排名。
/// 此处刻意只放行 Safari,而非用 activationPolicy 放行所有 .regular App——否则 Finder、
/// SystemUIServer 等系统自带 GUI 也会涌入列表,这不符合产品意图(它们仍应受"显示系统
/// 进程"开关控制)。新增白名单需求时在此追加路径片段即可。
nonisolated let alwaysVisibleSystemAppMarkers: [String] = [
    "/Safari.app/Contents/MacOS/",
]

/// `responsibility_get_pid_responsible_for_pid` 的 C 函数签名。
/// 该 libsystem 私有 API 返回某进程的"负责进程"pid——即 Safari 的 WebContent、
/// Chrome 的 Helper 等子进程真正归属的宿主 App。活动监视器用它做进程分组。
typealias ResponsiblePidFunction = @convention(c) (Int32) -> Int32

/// 进程 -> 负责进程 pid 的解析器。dlsym 拿不到符号时回退为「返回自身」,
/// 退化成不合并的行为,保证功能不崩。
nonisolated let responsiblePidResolver: ResponsiblePidFunction = {
    guard let handle = dlopen(nil, RTLD_NOW),
          let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid")
    else {
        AppLogger.ui.error("responsibility_get_pid_responsible_for_pid 不可用,进程合并将退化为不合并")
        return { $0 }
    }
    return unsafeBitCast(symbol, to: ResponsiblePidFunction.self)
}()

/// 读取进程可执行文件路径。失败返回空串。
nonisolated func executablePath(for pid: pid_t) -> String {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    let length = proc_pidpath(pid, &buffer, UInt32(MAXPATHLEN))
    guard length > 0 else { return "" }
    return buffer.withUnsafeBufferPointer { pointer in
        pointer.baseAddress.flatMap { String(validatingCString: $0) }
    } ?? ""
}

/// 读取单个进程的内存占用。
/// 直连版取 phys_footprint(含压缩/置换,与活动监视器口径一致);
/// 沙盒版跨进程 proc_pid_rusage 被策略拒绝,退而取 TASKINFO 的驻留内存
/// (resident size,不含压缩/置换)。两者均为物理内存占用口径,
/// 仅压缩/置换的计入方式不同。失败返回 nil。
nonisolated private func processMemoryUsage(for pid: pid_t) -> UInt64? {
    #if DIRECT_DISTRIBUTION
    var rusage = rusage_info_current()
    let result = withUnsafeMutablePointer(to: &rusage) { structPtr -> Int32 in
        structPtr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rawPtr in
            proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, rawPtr)
        }
    }
    guard result == 0 else { return nil }
    return rusage.ri_phys_footprint
    #else
    var taskInfo = proc_taskinfo()
    let result = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, Int32(MemoryLayout<proc_taskinfo>.size))
    guard result > 0 else { return nil }
    return taskInfo.pti_resident_size
    #endif
}

/// 枚举全部进程 pid。
/// sysctl(KERN_PROC_ALL) 双渠道均放行;沙盒下 proc_listallpids 依赖的
/// process-info 操作被策略拒绝,故统一走 sysctl。传 nil 首查拿所需缓冲区大小,
/// 两次调用间进程数可能波动,填入时以实际返回的 size 为准。
nonisolated private func allProcessIds() -> [pid_t] {
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
    var size = 0
    guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }

    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 4, &buffer, &size, nil, 0) == 0 else { return [] }

    let count = size / MemoryLayout<kinfo_proc>.stride
    var pids: [pid_t] = []
    pids.reserveCapacity(count)

    buffer.withUnsafeBytes { raw in
        let procs = raw.bindMemory(to: kinfo_proc.self)
        for i in 0..<count where procs[i].kp_proc.p_pid > 0 {
            pids.append(procs[i].kp_proc.p_pid)
        }
    }

    return pids
}

/// 一个归属分组的累加器:以负责进程(宿主 App)为单位汇总内存。
/// hostPath 在首次遇到该分组时(宿主进程尚存活)即捕获并缓存——若等累加结束后再读,
/// 宿主可能已退出导致路径为空,整组数据被误判为系统进程而丢失。
private struct ProcessGroup {
    let responsiblePid: pid_t
    let hostPath: String
    var totalMemory: UInt64 = 0
}

/// 后台采样阶段的中间结果:只含纯 syscall 能拿到的信息(pid/路径/路径名/内存)。
/// 不含图标和本地化名——那些依赖 NSWorkspace,须在主线程 enrich(见 enrich(_:))。
struct RawMemoryProcess: Sendable {
    let pid: pid_t
    let path: String
    /// 路径末尾组件做的兜底名,主线程会尝试用本地化名覆盖。
    let fallbackName: String
    let memoryUsage: UInt64
}

/// 【后台线程安全】采样内存占用最高的 N 个进程(按宿主 App 合并),仅用 syscall。
/// 不触碰 NSWorkspace,可安全在后台队列调用;图标/本地化名由主线程 enrich(_:) 补齐。
/// - Parameters:
///   - limit: 返回的分组数量上限
///   - includeSystemProcesses: 是否包含系统进程(kernel_task、守护进程等)。
///     默认 false——大多数用户关心的是第三方 App 的内存占用。开启后与活动监视器口径一致。
///
/// 合并逻辑:用 `responsibility_get_pid_responsible_for_pid` 把每个进程归到其宿主 App。
/// Safari 的 WebContent、Chrome 的 Helper 等子进程的 ppid 是 launchd(1),无法靠父子链
/// 归属,但 responsible pid 能正确指向宿主 App。Chromium 系应用会主动放弃 responsibility
/// (helper 的 responsible pid 指回自身),这类 helper 由 `processGroupKey` 沿同一 `.app`
/// 包内的祖先链兜底归并。各分组内内存求和,即该 App 的总内存占用。
nonisolated func sampleTopMemoryProcesses(
    limit: Int = 5,
    includeSystemProcesses: Bool = false,
    excludedPID: pid_t? = nil
) -> [RawMemoryProcess] {
    let pids = allProcessIds()
    guard !pids.isEmpty else { return [] }

    // responsiblePid -> 累加分组
    var groups: [pid_t: ProcessGroup] = [:]
    groups.reserveCapacity(pids.count)
    let parentIndex = ProcessParentIndex()

    for pid in pids {
        // 该进程的内存。读不到(进程已退出/无权限)就跳过。
        guard let memory = processMemoryUsage(for: pid) else { continue }

        // 归属到宿主 App。responsible pid 即分组键;放弃 responsibility 的 helper 由
        // 同一 App 包内的祖先兜底。
        let groupKey = processGroupKey(
            for: pid,
            responsiblePid: responsiblePidResolver(pid),
            parentOf: { parentIndex.parent(of: $0) },
            pathOf: { executablePath(for: $0) }
        )

        if groups[groupKey] == nil {
            // 首次见到该宿主:此刻它必然存活,立即捕获路径,避免后续退出导致整组丢失。
            groups[groupKey] = ProcessGroup(responsiblePid: groupKey, hostPath: executablePath(for: groupKey))
        }
        groups[groupKey]?.totalMemory += memory
    }

    // 按系统进程规则过滤,生成中间结果。
    var result: [RawMemoryProcess] = []
    result.reserveCapacity(groups.count)

    for (_, group) in groups {
        let hostPath = group.hostPath

        // 系统进程过滤:以宿主进程路径为准。
        // 路径为空通常是内核级进程(如 kernel_task),也归为系统进程。
        // Safari 等白名单 App 虽在系统目录下,但始终显示(否则网页内存无法计入)。
        if shouldExcludeTopProcess(
            pid: group.responsiblePid,
            path: hostPath,
            includeSystemProcesses: includeSystemProcesses,
            excludedPID: excludedPID
        ) {
            continue
        }

        // 兜底名:路径末尾组件;路径为空(白名单系统进程才会走到这)回退到 pid。
        let fallbackName = hostPath.isEmpty ? "pid \(group.responsiblePid)" : (hostPath as NSString).lastPathComponent
        guard !fallbackName.isEmpty else { continue }

        result.append(RawMemoryProcess(
            pid: group.responsiblePid,
            path: hostPath,
            fallbackName: fallbackName,
            memoryUsage: group.totalMemory
        ))
    }

    return Array(result.sorted { $0.memoryUsage > $1.memoryUsage }.prefix(limit))
}

/// 用 NSRunningApplication(pid:) 为采样结果补齐本地化名与 App 图标。
/// 可在任意线程调用,不依赖 NSWorkspace.shared.runningApplications 遍历。
nonisolated func enrich(_ rawProcesses: [RawMemoryProcess]) -> [TopMemoryProcess] {
    return rawProcesses.map { raw in
        let app = NSRunningApplication(processIdentifier: pid_t(raw.pid))

        let name = topProcessDisplayName(
            pid: raw.pid,
            path: raw.path,
            fallbackName: raw.fallbackName,
            localizedName: app?.localizedName
        )

        // 图标:走共享的降采样缓存,产出固定 16pt 小位图,避免持有大图 rep。
        let icon = ProcessIconCache.icon(forPID: pid_t(raw.pid), path: raw.path)

        return TopMemoryProcess(pid: raw.pid, name: name, memoryUsage: raw.memoryUsage, icon: icon)
    }
}
