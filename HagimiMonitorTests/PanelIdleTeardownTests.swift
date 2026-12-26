import AppKit
import Foundation
import Testing
@testable import HagimiMonitorDirect

@MainActor
@Suite(.serialized)
struct PanelIdleTeardownTests {
    private func makeIsolatedStore() throws -> (MonitorStore, () -> Void) {
        let domain = "panel-idle-teardown-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(false, forKey: "settings.statistics.enabled")
        defaults.set(["cpu", "memory"], forKey: "settings.visibleKinds")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(domain, isDirectory: true)
        let settings = MonitorSettings(defaults: defaults)
        let recorder = StatisticsRecorder(
            databaseURL: directory.appendingPathComponent("metrics.sqlite3"),
            processStoreDirectory: directory.appendingPathComponent("processes"),
            processAlertCenter: ProcessAlertCenter(),
            recordingEnabled: false
        )
        let store = MonitorStore(settings: settings, statisticsRecorder: recorder)
        let cleanup: () -> Void = {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        return (store, cleanup)
    }

    private func waitUntil(timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if condition() {
                return true
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(30))
        }
        return condition()
    }

    // 冷重建会跨过多次主线程布局回调。把整个显示过程放入独立的自动释放池，
    // 避免测试宿主的外层事件持有 AppKit 临时引用，影响后续弱引用检查。
    private func presentWindow(
        _ show: @escaping @MainActor () -> Void,
        isVisible: @escaping @MainActor () -> Bool,
        onReady: @escaping @MainActor () -> Void
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    let ready = autoreleasepool {
                        show()
                        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
                        while !isVisible(), ContinuousClock.now < deadline {
                            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                        }
                        let visible = isVisible()
                        onReady()
                        return visible
                    }
                    continuation.resume(returning: ready)
                }
            }
        }
    }

    // AppKit 会保留上一次成为 key 的窗口。让无内容的测试窗口接管该槽位，
    // 使重建窗口的析构检查不受当前焦点状态影响。
    private func cycleKeyWindow() {
        autoreleasepool {
            let next = NativePanelWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            next.isReleasedWhenClosed = false
            next.alphaValue = 0
            next.ignoresMouseEvents = true
            next.makeKeyAndOrderFront(nil)
            next.orderOut(nil)
            next.close()
        }
    }

    @Test func fluidPanelPrewarmsReusesHostAndReleasesUnderPressure() async throws {
        let (store, cleanup) = try makeIsolatedStore()
        defer { cleanup() }

        let controller = autoreleasepool { FluidPanelController(store: store) { _ in } }
        #expect(controller.isPanelLoadedForTesting)
        #expect(!store.isPanelVisible)

        weak var weakPanel1: NSPanel?
        weak var weakHosting1: NSView?

        // 预热在窗口隐藏时完成。等待几何准备，避免把同一轮事件里的初始化误当成热重开。
        let prepared = await waitUntil { controller.isGeometryReadyForTesting }
        #expect(prepared)
        autoreleasepool {
            controller.showPanelForTesting()
            #expect(controller.isPanelLoadedForTesting)
            weakPanel1 = controller.panelForTesting
            weakHosting1 = controller.hostingViewForTesting
            #expect(weakPanel1 != nil)
            #expect(weakHosting1 != nil)
        }
        let visibleRound1 = await waitUntil(timeout: .seconds(5)) { controller.isVisible }
        #expect(visibleRound1, "首次呼出应完成几何准备并正常显示")

        autoreleasepool {
            controller.dismissPanelForTesting()
            #expect(!controller.isVisible)
            #expect(controller.isPanelLoadedForTesting)
        }
        await Task.yield()
        autoreleasepool {
            controller.showPanelForTesting()
            #expect(controller.isVisible)
            controller.teardownPanelForTesting()
            #expect(controller.panelForTesting === weakPanel1)
            #expect(controller.hostingViewForTesting === weakHosting1)
            controller.dismissPanelForTesting()
            controller.teardownPanelForTesting()
            #expect(!controller.isPanelLoadedForTesting)
        }
        // 预热期间 AppKit 可能暂留首轮窗口，内容视图、宿主树和代理都必须卸载。
        let hostingReleasedRound1 = await waitUntil(timeout: .seconds(2)) { weakHosting1 == nil }
        #expect(hostingReleasedRound1, "卸载后 NSHostingView 应无强引用残留")
        #expect(weakHosting1 == nil, "卸载后 NSHostingView 应无强引用残留")
        autoreleasepool {
            #expect(weakPanel1?.contentView == nil, "卸载后首轮窗口内容视图应已摘除")
            #expect(weakPanel1?.delegate == nil, "卸载后首轮窗口代理应已摘除")
        }

        // 第 2 轮：卸载后重新呼出仍可完整恢复并再次干净释放（同时验证无应用级循环引用）。
        weak var weakPanel2: NSPanel?
        weak var weakHosting2: NSView?
        let visibleRound2 = await presentWindow({
            controller.showPanelForTesting()
        }, isVisible: { controller.isVisible }) {
            #expect(controller.isPanelLoadedForTesting)
            weakPanel2 = controller.panelForTesting
            weakHosting2 = controller.hostingViewForTesting
            #expect(weakPanel2 != nil)
            #expect(weakHosting2 != nil)

            controller.dismissPanelForTesting()
            controller.teardownPanelForTesting()
            #expect(!controller.isPanelLoadedForTesting)
            cycleKeyWindow()
        }
        #expect(visibleRound2, "卸载后再次呼出应完成几何准备并正常显示")
        let round2Released = await waitUntil { weakPanel2 == nil && weakHosting2 == nil }
        #expect(round2Released, "第二轮卸载后 NSPanel 与 NSHostingView 应无强引用残留")
        #expect(weakPanel2 == nil, "第二轮卸载的 NSPanel 应彻底析构")
        #expect(weakHosting2 == nil, "第二轮卸载后 NSHostingView 应无强引用残留")
    }

    @Test func pinnedPanelLazyLoadsAndReleasesOnTeardown() async throws {
        let (store, cleanup) = try makeIsolatedStore()
        defer { cleanup() }

        let controller = PinnedPanelController(store: store) { _ in }
        #expect(!controller.isPanelLoadedForTesting)

        weak var weakPanel: NSPanel?
        weak var weakHosting: NSView?

        let screen = try #require(NSScreen.main)
        let targetX = screen.visibleFrame.minX + 120
        let visibleRound1 = await presentWindow({
            controller.show()
        }, isVisible: { controller.isVisible }) {
            #expect(controller.isPanelLoadedForTesting)
            weakPanel = controller.panelForTesting
            weakHosting = controller.hostingViewForTesting
            #expect(weakPanel != nil)
            #expect(weakHosting != nil)
            controller.panelForTesting?.setFrameOrigin(CGPoint(x: targetX, y: screen.visibleFrame.minY))
            #expect(store.settings.pinnedPanelOrigin?.x == targetX + MonitorConstants.panelNativeShadowInset)
            controller.hide(resetPin: true)
            #expect(!controller.isVisible)
            #expect(controller.isPanelLoadedForTesting)
            controller.teardownPanelForTesting()
            #expect(!controller.isPanelLoadedForTesting)
        }
        #expect(visibleRound1, "PinnedPanel 首次呼出应正常显示")
        let releasedRound1 = await waitUntil { weakPanel == nil && weakHosting == nil }
        if let residual = weakPanel {
            let inAppWindows = NSApp.windows.contains { $0 === residual }
            let retainCount = CFGetRetainCount(residual)
            Issue.record("pinned round1 residual weakPanel inNSAppWindows=\(inAppWindows) retainCount=\(retainCount)")
        }
        #expect(releasedRound1, "PinnedPanel 卸载后 NSPanel 与 NSHostingView 应无强引用残留")
        #expect(weakPanel == nil, "PinnedPanel 卸载后 NSPanel 应无强引用残留")
        #expect(weakHosting == nil, "PinnedPanel 卸载后 NSHostingView 应无强引用残留")

        // 卸载后再次呼出正常恢复并再次干净释放。
        let visibleRound2 = await presentWindow({
            controller.show()
        }, isVisible: { controller.isVisible }) {
            #expect(controller.isPanelLoadedForTesting)
            weakPanel = controller.panelForTesting
            weakHosting = controller.hostingViewForTesting
            #expect(weakPanel != nil)
            #expect(weakHosting != nil)
            #expect(controller.panelForTesting?.frame.minX == targetX)
            #expect(store.settings.pinnedPanelOrigin?.x == targetX + MonitorConstants.panelNativeShadowInset)

            controller.hide(resetPin: true)
            controller.teardownPanelForTesting()
            #expect(!controller.isPanelLoadedForTesting)
        }
        #expect(visibleRound2, "PinnedPanel 卸载后再次呼出应正常显示")
        let releasedRound2 = await waitUntil { weakPanel == nil && weakHosting == nil }
        if let residual = weakPanel {
            let inAppWindows = NSApp.windows.contains { $0 === residual }
            let retainCount = CFGetRetainCount(residual)
            Issue.record("pinned round2 residual weakPanel inNSAppWindows=\(inAppWindows) retainCount=\(retainCount)")
        }
        #expect(releasedRound2, "PinnedPanel 第二轮卸载后 NSPanel 与 NSHostingView 应无强引用残留")
        #expect(weakPanel == nil, "PinnedPanel 第二轮卸载后 NSPanel 应无强引用残留")
        #expect(weakHosting == nil, "PinnedPanel 第二轮卸载后 NSHostingView 应无强引用残留")
    }
}
