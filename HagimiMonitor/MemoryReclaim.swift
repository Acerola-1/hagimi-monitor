import Darwin
import Foundation

/// 窗口与宿主视图树彻底卸载后的内存页归还辅助。
/// Swift/AppKit 大量释放节点后，Darwin malloc zone 往往保留大量空闲脏页（实测可达数十 MB）；
/// 在低频卸载收尾异步触发压力回收，可把已释放的整页交还内核。
enum MemoryReclaim {
    @MainActor
    static func trimAfterTeardown() {
        DispatchQueue.main.async {
            _ = malloc_zone_pressure_relief(nil, 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            _ = malloc_zone_pressure_relief(nil, 0)
        }
    }
}
