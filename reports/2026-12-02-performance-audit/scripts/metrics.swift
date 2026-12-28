import AppKit
import Darwin
import IOKit

guard CommandLine.arguments.count == 4,
      let duration = Double(CommandLine.arguments[1]), duration >= 1,
      let step = Double(CommandLine.arguments[2]), step > 0, step <= duration,
      let pid = Int32(CommandLine.arguments[3]), pid >= 0 else {
    fputs("用法: metrics <总秒数> <间隔秒数> <应用PID，0 表示退出基线>\n", stderr)
    exit(64)
}

func gpuUtilization() -> [[String: Any]] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
        return []
    }
    defer { IOObjectRelease(iterator) }
    var results: [[String: Any]] = []
    while case let service = IOIteratorNext(iterator), service != 0 {
        defer { IOObjectRelease(service) }
        let key = "PerformanceStatistics" as CFString
        if let statistics = IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any] {
            results.append(statistics.filter { $0.key.hasSuffix("Utilization %") })
        }
    }
    return results
}

var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)
let host = mach_host_self()
let displays = CGGetOnlineDisplayList
var ids = [CGDirectDisplayID](repeating: 0, count: 32)
var numDisplays: UInt32 = 0
_ = displays(UInt32(ids.count), &ids, &numDisplays)
let screens: [[String: Any]] = ids.prefix(Int(numDisplays)).compactMap { id in
    guard let mode = CGDisplayCopyDisplayMode(id) else { return nil }
    return ["id": id, "builtin": CGDisplayIsBuiltin(id) != 0,
            "refresh_hz": mode.refreshRate, "pixel_width": mode.pixelWidth, "pixel_height": mode.pixelHeight]
}

func processUsage(_ pid: Int32) -> [String: Any] {
    var usage = rusage_info_current()
    let status = withUnsafeMutablePointer(to: &usage) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0)
        }
    }
    guard status == 0 else { return ["status": status, "errno": errno] }
    return ["status": status, "process_start": usage.ri_proc_start_abstime,
            "cpu_counter": usage.ri_user_time + usage.ri_system_time,
            "idle_wakeups": usage.ri_pkg_idle_wkups, "interrupt_wakeups": usage.ri_interrupt_wkups,
            "disk_read_bytes": usage.ri_diskio_bytesread, "disk_write_bytes": usage.ri_diskio_byteswritten,
            "footprint_bytes": usage.ri_phys_footprint, "resident_bytes": usage.ri_resident_size,
            "cpu_energy_counter_nj": usage.ri_energy_nj]
}

let start = ProcessInfo.processInfo.systemUptime
let steps = Int(ceil(duration / step))
for index in 0...steps {
    let scheduled = start + min(Double(index) * step, duration)
    let delay = scheduled - ProcessInfo.processInfo.systemUptime
    if delay > 0 { Thread.sleep(forTimeInterval: delay) }
    var ticks = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &ticks) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
        }
    }
    var row: [String: Any] = ["epoch": Date().timeIntervalSince1970,
        "uptime": ProcessInfo.processInfo.systemUptime, "app_pid": pid,
        "sample_index": index, "gpu": gpuUtilization(), "host_cpu_status": status,
        "cpu_ticks": [ticks.cpu_ticks.0, ticks.cpu_ticks.1, ticks.cpu_ticks.2, ticks.cpu_ticks.3],
        "display_asleep": CGDisplayIsAsleep(CGMainDisplayID()) != 0]
    if pid != 0 { row["app"] = processUsage(pid) }
    if index == 0 {
        row["displays"] = screens
        row["timebase"] = [timebase.numer, timebase.denom]
    }
    let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}
mach_port_deallocate(mach_task_self_, host)
