import AppKit
import Combine
import SwiftUI

/// 自动管理 FluidPanelController 外部资源生命周期的包装器。
/// 安全不变式：在 deinit 时自动在主线程失效 Timer/帧探针、注销 NSEvent 监视器以及移除 NSStatusItem。
nonisolated private final class PanelCleanupBox: @unchecked Sendable {
    private var autoTestTimer: Timer?
    private var frameProbeTimer: DispatchSourceTimer?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var localEventMonitor: Any?
    private var globalEventMonitor: Any?
    private var statusItem: NSStatusItem?
    private var cleanupAction: (@MainActor () -> Void)?

    func setAutoTestTimer(_ timer: Timer?) {
        autoTestTimer = timer
    }

    func setFrameProbeTimer(_ timer: DispatchSourceTimer?) {
        frameProbeTimer?.cancel()
        frameProbeTimer = timer
    }

    func setMemoryPressureSource(_ source: DispatchSourceMemoryPressure?) {
        memoryPressureSource?.cancel()
        memoryPressureSource = source
    }

    func setMonitors(local: Any?, global: Any?) {
        localEventMonitor = local
        globalEventMonitor = global
    }

    func setStatusItem(_ item: NSStatusItem) {
        statusItem = item
    }

    func setCleanupAction(_ action: @escaping @MainActor () -> Void) {
        cleanupAction = action
    }

    deinit {
        let timer = autoTestTimer
        let frameProbe = frameProbeTimer
        let memoryPressure = memoryPressureSource
        let local = localEventMonitor
        let global = globalEventMonitor
        let item = statusItem
        let action = cleanupAction

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                action?()
            }
            timer?.invalidate()
            frameProbe?.cancel()
            memoryPressure?.cancel()
            if let local { NSEvent.removeMonitor(local) }
            if let global { NSEvent.removeMonitor(global) }
            if let item { NSStatusBar.system.removeStatusItem(item) }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    action?()
                }
                timer?.invalidate()
                frameProbe?.cancel()
                memoryPressure?.cancel()
                if let local { NSEvent.removeMonitor(local) }
                if let global { NSEvent.removeMonitor(global) }
                if let item { NSStatusBar.system.removeStatusItem(item) }
            }
        }
    }
}

/// 状态项输入在系统扩展会话与旧版兼容路径之间的纯路由决策。
///
/// macOS 27 由 AppKit 驱动左键和键盘展开,本地监视器只能继续处理右键菜单;
/// macOS 15--26 则保留原来的左键切换。把这个分流留在无 UI 的值类型里,
/// 让两条路径的边界可以在测试中稳定验证。
enum FluidPanelStatusItemInput: Equatable, Sendable {
    case leftMouseDown
    case rightMouseDown
}

enum FluidPanelStatusItemRoute: Equatable, Sendable {
    case systemExpandedInterface
    case legacyToggle
    case contextMenu
    case commandDrag

    static func route(
        for input: FluidPanelStatusItemInput,
        commandDown: Bool,
        usesSystemExpandedInterface: Bool
    ) -> Self {
        if commandDown {
            return .commandDrag
        }

        switch input {
        case .leftMouseDown:
            return usesSystemExpandedInterface ? .systemExpandedInterface : .legacyToggle
        case .rightMouseDown:
            return .contextMenu
        }
    }
}

/// 指标(文本)模式快照的去重键。HUD 显隐也参与比较:数值未变时徽章起灭仍会重绘。
struct MenuBarMetricsRenderKey: Equatable {
    let items: [MenuBarMetricItem]
    let isDark: Bool
    let increaseContrast: Bool
    let layout: MenuBarMetricLayoutStyle
    let scale: CGFloat
    let badge: MenuBarBadgePresentation
}

enum FluidPanelDismissalSource: Equatable, Sendable {
    case userAction
    case systemEnd
}

struct FluidPanelDismissalDecision: Equatable, Sendable {
    let shouldBegin: Bool
    let shouldCancelExpandedInterfaceSession: Bool
    let closesAwaitingGeometry: Bool

    static func make(
        panelIsVisible: Bool,
        awaitingGeometry: Bool,
        dismissalInProgress: Bool,
        source: FluidPanelDismissalSource
    ) -> Self {
        guard !dismissalInProgress, panelIsVisible || awaitingGeometry else {
            return Self(
                shouldBegin: false,
                shouldCancelExpandedInterfaceSession: false,
                closesAwaitingGeometry: false
            )
        }

        return Self(
            shouldBegin: true,
            shouldCancelExpandedInterfaceSession: source == .userAction,
            closesAwaitingGeometry: awaitingGeometry
        )
    }
}

/// 菜单栏状态项悬停提示的显示决策：仅在关联面板完全收起时允许显示悬停摘要，
/// 面板打开、首帧几何准备或淡出收起期间一律抑制，避免打开面板后仍弹出冗余提示。
nonisolated enum FluidPanelStatusItemToolTipPolicy {
    /// 主菜单栏图标悬停防抖时长：保留极短防抖避免光标划过菜单栏时误闪，
    /// 同时避开系统原生 Tooltip 约 1–2 秒的等待时间。
    static let hoverDebounceDelay: TimeInterval = 0.1

    static func shouldShow(
        panelIsVisible: Bool,
        awaitingGeometry: Bool,
        dismissalInProgress: Bool
    ) -> Bool {
        !panelIsVisible && !awaitingGeometry && !dismissalInProgress
    }
}

/// 菜单栏主图标悬停提示浮窗的纯几何定位：贴在菜单栏图标正下方，并夹紧于屏幕可视区内。
nonisolated enum StatusItemHoverTooltipGeometry {
    static let verticalGap: CGFloat = 6
    static let screenMargin: CGFloat = 6

    static func frame(
        tipSize: CGSize,
        anchorRect: CGRect,
        screenFrame: CGRect?
    ) -> CGRect {
        var originX = anchorRect.minX
        var originY = anchorRect.minY - tipSize.height - verticalGap

        if let screenFrame {
            let minX = screenFrame.minX + screenMargin
            let maxX = max(minX, screenFrame.maxX - tipSize.width - screenMargin)
            originX = min(max(originX, minX), maxX)

            let minY = screenFrame.minY + screenMargin
            let maxY = max(minY, screenFrame.maxY - tipSize.height - screenMargin)
            originY = min(max(originY, minY), maxY)
        }

        return CGRect(origin: CGPoint(x: originX.rounded(), y: originY.rounded()), size: tipSize)
    }
}

/// 主菜单栏状态项的轻量悬停提示控制器：使用 AppKit 原生 `.toolTip` 材质与系统提示字体，
/// 仅接管主监控图标的触发防抖，不修改应用级 `NSInitialToolTipDelay`，避免波及其他控件。
@MainActor
final class StatusItemHoverTooltipController {
    private final class TrackingOwner: NSResponder {
        weak var controller: StatusItemHoverTooltipController?

        override func mouseEntered(with event: NSEvent) {
            controller?.handleMouseEntered(event: event)
        }

        override func mouseExited(with event: NSEvent) {
            controller?.handleMouseExited()
        }
    }

    private weak var statusItem: NSStatusItem?
    private weak var button: NSStatusBarButton?
    private let textProvider: @MainActor () -> String
    private let hoverDelay: TimeInterval

    private let trackingOwner = TrackingOwner()
    private var trackingArea: NSTrackingArea?
    private var pendingShowWorkItem: DispatchWorkItem?
    private var tipPanel: NSPanel?
    private var activeAnchorRect: CGRect?
    private weak var hoveredWindow: NSWindow?
    private var activeGlobalMonitor: Any?
    private var menuTrackingObserver: NSObjectProtocol?
    private var isEnabled = true

    init(
        statusItem: NSStatusItem,
        button: NSStatusBarButton,
        hoverDelay: TimeInterval = FluidPanelStatusItemToolTipPolicy.hoverDebounceDelay,
        textProvider: @escaping @MainActor () -> String
    ) {
        self.statusItem = statusItem
        self.button = button
        self.hoverDelay = hoverDelay
        self.textProvider = textProvider

        trackingOwner.controller = self
        installTrackingArea(on: button)
        menuTrackingObserver = DistributedNotificationCenter.default().addObserver(
            forName: .beginMenuTracking,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelAndHide()
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if !enabled {
            cancelAndHide()
        }
    }

    func cancelAndHide() {
        pendingShowWorkItem?.cancel()
        pendingShowWorkItem = nil
        hoveredWindow = nil
        activeAnchorRect = nil
        removeActiveGlobalMonitor()
        tipPanel?.orderOut(nil)
    }

    func invalidate() {
        cancelAndHide()
        if let trackingArea, let button {
            button.removeTrackingArea(trackingArea)
        }
        trackingArea = nil
        if let menuTrackingObserver {
            DistributedNotificationCenter.default().removeObserver(menuTrackingObserver)
            self.menuTrackingObserver = nil
        }
        trackingOwner.controller = nil
    }

    private func installTrackingArea(on button: NSStatusBarButton) {
        // 直接挂在 button 上且使用 `.inVisibleRect`，不添加子视图以免影响多屏状态项自动变淡，
        // 同时在状态项宽度变化时自动覆盖完整可见热区。
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
            owner: trackingOwner,
            userInfo: nil
        )
        button.addTrackingArea(area)
        trackingArea = area
    }

    private func handleMouseEntered(event: NSEvent) {
        guard isEnabled,
              statusItem?.isVisible == true,
              NSEvent.pressedMouseButtons == 0 else {
            cancelAndHide()
            return
        }
        hoveredWindow = event.window ?? button?.window
        if tipPanel?.isVisible == true {
            return
        }
        scheduleShow()
    }

    private func handleMouseExited() {
        cancelAndHide()
    }

    private func scheduleShow() {
        pendingShowWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingShowWorkItem = nil
                self.showIfEligible()
            }
        }
        pendingShowWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + hoverDelay, execute: workItem)
    }

    private func showIfEligible() {
        guard isEnabled,
              statusItem?.isVisible == true,
              NSEvent.pressedMouseButtons == 0,
              let anchor = currentAnchorContext() else {
            cancelAndHide()
            return
        }

        let mouseLocation = NSEvent.mouseLocation
        guard anchor.rect.contains(mouseLocation) else {
            cancelAndHide()
            return
        }

        let text = textProvider()
        guard !text.isEmpty else {
            cancelAndHide()
            return
        }

        presentPanel(text: text, anchorRect: anchor.rect, screen: anchor.screen)
    }

    private func currentAnchorContext() -> (rect: CGRect, screen: NSScreen?)? {
        guard let button else { return nil }
        let targetWindow = hoveredWindow ?? button.window
        guard let targetWindow, targetWindow.isVisible else { return nil }

        let rect: CGRect
        if targetWindow === button.window {
            rect = targetWindow.convertToScreen(button.convert(button.bounds, to: nil))
        } else {
            rect = targetWindow.frame
        }
        guard !rect.isEmpty else { return nil }
        return (rect, targetWindow.screen ?? NSScreen.main)
    }

    private func presentPanel(text: String, anchorRect: CGRect, screen: NSScreen?) {
        let panel = tipPanel ?? makePanel()
        tipPanel = panel

        guard let effect = panel.contentView as? NSVisualEffectView,
              let label = effect.subviews.first as? NSTextField else { return }

        let appearance = NSApp.effectiveAppearance
        panel.appearance = appearance
        effect.appearance = appearance

        label.stringValue = text
        label.sizeToFit()

        // NSTextField(labelWithString:) 自带约 2pt 水平内边距，配合 5pt×3pt 留白与 5pt 圆角，
        // 与 macOS 原生 NSToolTipPanel 的尺寸、内边距及 NSVisualEffectView(.toolTip) 原生边缘一致。
        let horizontalPadding: CGFloat = 5
        let verticalPadding: CGFloat = 3
        let tipSize = CGSize(
            width: ceil(label.frame.width) + horizontalPadding * 2,
            height: ceil(label.frame.height) + verticalPadding * 2
        )
        label.setFrameOrigin(NSPoint(x: horizontalPadding, y: verticalPadding))
        effect.frame = NSRect(origin: .zero, size: tipSize)

        let frame = StatusItemHoverTooltipGeometry.frame(
            tipSize: tipSize,
            anchorRect: anchorRect,
            screenFrame: screen?.visibleFrame
        )
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        activeAnchorRect = anchorRect
        installActiveGlobalMonitor()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        // 不额外叠画 layer.borderWidth：NSVisualEffectView(.toolTip) 本身已绘制系统原生边缘，
        // 叠加自定义 border 会在原生边缘外再叠出一圈亮边。
        let effect = NSVisualEffectView(frame: .zero)
        effect.material = .toolTip
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = HoverShape.controlRadius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true

        let label = NSTextField(labelWithString: "")
        label.maximumNumberOfLines = 0
        label.usesSingleLineMode = false
        label.lineBreakMode = .byClipping
        label.font = NSFont.toolTipsFont(ofSize: 0)
        label.textColor = .labelColor
        label.setAccessibilityElement(false)
        effect.addSubview(label)

        panel.contentView = effect
        return panel
    }

    private func installActiveGlobalMonitor() {
        guard activeGlobalMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        activeGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.type != .mouseMoved {
                    self.cancelAndHide()
                    return
                }
                guard let anchorRect = self.activeAnchorRect,
                      anchorRect.contains(NSEvent.mouseLocation) else {
                    self.cancelAndHide()
                    return
                }
            }
        }
    }

    private func removeActiveGlobalMonitor() {
        if let activeGlobalMonitor {
            NSEvent.removeMonitor(activeGlobalMonitor)
            self.activeGlobalMonitor = nil
        }
    }
}

/// 自建的菜单栏面板控制器,替换系统 `MenuBarExtra(.window)`。
///
/// 背景:SwiftUI 的 `MenuBarExtra(.window)` 在 macOS 15 及更早版本对宿主窗口的
/// resize 实现很差——内容高度变化时系统会整窗重绘,导致展开子项时面板连同顶部
/// SYSTEM·LIVE 一起闪烁、像被重新加载;Apple 直到 macOS 26 才改进。为在 15 上
/// 同时拿到「不闪」和「平滑展开动画」,这里借鉴 FluidMenuBarExtra 的思路,自建
/// `NSPanel` 承载面板内容;顶边锚定在菜单栏下沿,只向下增长。
///
/// 原生面板在固定容量窗口内播放共享几何轨迹，可见底边和阴影共同变化；
/// 窗口 frame 只承载容量与定位，不另作展开高度插值。
///
/// 动态图标:把 `MenuBarStatusLabel` 用 `ImageRenderer` 快照成 `NSImage` 赋给标准
/// `NSStatusItem.button.image`(负载/采样变化时重刷)。走标准图路径而非子视图,是为了
/// 让系统对「非活跃屏幕」自动变淡(与原生 app 一致);子视图路径拿不到逐屏 dimming。
@MainActor
final class FluidPanelController: NSObject, NSWindowDelegate {
    private weak var panelMotion: SingleHostMotionCoordinator?
    private var awaitingGeometry = false
    private let store: MonitorStore
    private let contentScope: MonitorPanelContentScope
    /// 打开设置窗口的闭包。由外部注入,因为 `OpenSettingsAction` 只能在 SwiftUI 视图层获取。
    private let openSettingsAction: @MainActor @Sendable (SettingsTab?) -> Void

    private let statusItem: NSStatusItem
    private var panel: NSPanel?
    private var hostingView: NSHostingView<AnyView>?

    /// 面板树观察侧门控:隐藏期冻结失效,呼出开闸补发一次(见 PanelRefreshGate)。
    private let panelRefreshGate: PanelRefreshGate

    private let cleanupBox = PanelCleanupBox()
    private var cancellables: Set<AnyCancellable> = []

    /// 向 SwiftUI 侧下发布局约束(内容高度上限)。面板主体据此自行封顶并在
    /// 内部 ScrollView 滚动,header 固定在外、不参与滚动。
    private let layoutMetrics = FluidPanelLayoutMetrics()

    /// 指标(文本)模式下,上一次成功栅格化所用的关键输入。$modules 每秒发布(网络字节
    /// 几乎每秒都变),但格式化后的菜单栏指标文本往往不变;文字/外观/布局/scale/徽章
    /// 全等时据此跳过重绘,消除「指标模式每秒重绘」这一常驻 CPU 热点。
    private var lastMetricsRenderKey: MenuBarMetricsRenderKey?
    private var statusHoverTooltipController: StatusItemHoverTooltipController?
    private var lastAccessibilitySummary: MenuBarStatusSummary?

    private var shouldShowStatusItemToolTip: Bool {
        FluidPanelStatusItemToolTipPolicy.shouldShow(
            panelIsVisible: panel?.isVisible == true,
            awaitingGeometry: awaitingGeometry,
            dismissalInProgress: dismissalInProgress
        )
    }

    /// 面板与菜单栏按钮左边缘对齐时,补偿窗口阴影/边框带来的 2pt 偏移。
    private static let windowBorderSize: CGFloat = 2

    /// 面板圆角半径。由 window 层的 NSVisualEffectView / hosting layer 裁剪,
    /// 恢复系统 popover 般的圆角外观(自建 borderless 窗口默认是方角)。
    /// 面板外框圆角:取值与取舍见 MonitorConstants.panelCornerRadius。
    private static let panelCornerRadius = CGFloat(MonitorConstants.panelCornerRadius)

    /// 面板底部距屏幕可视区下缘(Dock 上沿)的最小留白。
    private static let panelBottomMargin: CGFloat = 10

    /// 状态项内容左右留白,避免图标/文字贴住菜单栏边缘(系统 MenuBarExtra 自带此留白)。
    private static let statusItemHorizontalPadding: CGFloat = 2

    init(
        store: MonitorStore,
        contentScope: MonitorPanelContentScope = .systemMonitor,
        openSettings: @escaping @MainActor @Sendable (SettingsTab?) -> Void
    ) {
        self.store = store
        self.contentScope = contentScope
        self.openSettingsAction = openSettings
        panelRefreshGate = PanelRefreshGate(store: store)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        super.init()

        // 主面板在启动时准备好几何，首次点击无需同步挂载视图树。
        ensurePanelLoaded()
        configureStatusItem()
        cleanupBox.setStatusItem(statusItem)
        installEventMonitors()
        installMemoryPressureMonitor()
        if contentScope == .systemMonitor { startAutoTestIfNeeded() }
    }

    private func installMemoryPressureMonitor() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.teardownPanelIfIdle()
            }
        }
        source.resume()
        cleanupBox.setMemoryPressureSource(source)
    }

    private var autoTestRemaining = 0

    private func startAutoTestIfNeeded() {
        guard let spec = ProcessInfo.processInfo.environment["HAGIMI_PANEL_AUTOTEST"] else { return }
        let parts = spec.split(separator: ":")
        guard parts.count == 2,
              let interval = TimeInterval(parts[0]), interval > 0.5,
              let count = Int(parts[1]), count > 0 else { return }
        autoTestRemaining = count
        // 调试自动测试:启动 0.5s 后自动呼出面板(无需人工点击状态栏)。
        if NativePanelMotionMode.testHost != "pinned" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.panel?.isVisible != true else { return }
                self.showPanel()
            }
        }
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] timer in
            var shouldStop = false
            MainActor.assumeIsolated {
                guard let self else {
                    shouldStop = true
                    return
                }
                self.autoTestRemaining -= 1
                if self.autoTestRemaining <= 0 {
                    shouldStop = true
                }
                self.togglePanel()
            }
            if shouldStop {
                timer.invalidate()
            }
        }
        cleanupBox.setAutoTestTimer(timer)
        startFrameProbe()
    }

    /// 调试主线程探针按 4ms 调度，记录实际回调间隔。
    /// AutotestPerfMeter 的 slowframes 是调度延迟计数，不能换算为屏幕掉帧。
    private func startFrameProbe() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        var last = CACurrentMediaTime()
        timer.setEventHandler {
            let now = CACurrentMediaTime()
            let gap = (now - last) * 1000
            last = now
            if gap > 8.3 {
                // 动画窗口内记录主线程调度延迟；显示掉帧需由合成器或连续画面另行验证。
                MainActor.assumeIsolated {
                    AutotestPerfMeter.shared.noteSlowFrame(gap: gap)
                }
            }
        }
        timer.resume()
        cleanupBox.setFrameProbeTimer(timer)
    }

    // MARK: - Setup

    @discardableResult
    private func ensurePanelLoaded() -> NSPanel {
        if let panel, hostingView != nil {
            return panel
        }

        let newPanel = NativePanelWindow(
            contentRect: CGRect(x: 0, y: 0, width: MonitorConstants.panelIdealWidth, height: 200),
            // 对齐 FluidMenuBarExtra:保留 `.titled` 使窗口行为与系统面板一致
            // (边框尺寸/圆角裁剪),再用 `.fullSizeContentView` + 隐藏标题栏
            // 做出无边框外观。
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isMovable = false
        newPanel.isMovableByWindowBackground = false
        newPanel.isFloatingPanel = true
        newPanel.level = .statusBar
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.animationBehavior = .none
        newPanel.collectionBehavior = [.stationary, .moveToActiveSpace, .fullScreenAuxiliary]
        newPanel.isReleasedWhenClosed = false
        newPanel.hidesOnDeactivate = false
        newPanel.allowsToolTipsWhenApplicationIsInactive = true
        newPanel.delegate = self
        newPanel.autorecalculatesKeyViewLoop = true

        // 隐藏标题栏,做出无边框外观(保留 `.titled` 的窗口行为)。
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.standardWindowButton(.closeButton)?.isHidden = true
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true

        // 窗口底座宿主：由 CompatiblePanelGlassHost 提供跨版本兼容背景（Liquid Glass / popover 毛玻璃），
        // 内部行卡片严格保持 withinWindow 材质。
        let glassHost = CompatiblePanelGlassHost(cornerRadius: Self.panelCornerRadius)
        newPanel.contentView = glassHost

        // 面板内容:MonitorPanelView 通过自定义环境键获取 openSettings 闭包与内容高度上限。
        let root = FluidPanelRootView(store: store, refreshGate: panelRefreshGate, metrics: layoutMetrics,
            contentScope: contentScope, dismiss: { [weak self] in self?.dismissPanel(source: .userAction) })
            .environment(\.fluidOpenSettings, OpenSettingsActionKey.Action(openSettingsAction))
            .environment(\.panelMotionAdapter, self)
            .ignoresSafeArea()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        let hosting = NSHostingView(rootView: AnyView(root))
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        // hosting 也做圆角裁剪,否则 SwiftUI 内容(含 panelBackgroundColor 矩形)方角会溢出圆角。
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = Self.panelCornerRadius
        hosting.layer?.cornerCurve = CALayerCornerCurve.continuous
        hosting.layer?.masksToBounds = false
        glassHost.setHostingView(hosting)

        panel = newPanel
        hostingView = hosting

        // 用内容固有尺寸初始化窗口大小(对齐 FluidMenuBarExtra)。避免首帧为默认 200 高。
        hosting.layoutSubtreeIfNeeded()
        let intrinsic = hosting.intrinsicContentSize
        if intrinsic.width > 1, intrinsic.height > 1 {
            newPanel.setContentSize(intrinsic)
        }
        return newPanel
    }

    /// 正常关闭保留宿主和几何，只有系统内存压力或入口停用才卸载隐藏窗口。
    private func teardownPanelIfIdle() {
        guard !awaitingGeometry, !dismissalInProgress, panel?.isVisible != true, let panel else { return }
        panelMotion?.suspend()
        panelMotion?.resetForHiddenPanel = nil
        panelMotion?.onMotionFrame = nil
        panelMotion?.submissionAdapter = nil
        panelMotion = nil
        (panel as? NativePanelWindow)?.escapeAction = nil
        (panel as? NativePanelWindow)?.cancelPointerFocusReset = nil
        panel.delegate = nil
        if panel.isKeyWindow { panel.resignKey() }
        panel.orderOut(nil)
        hostingView?.removeFromSuperview()
        hostingView = nil
        panel.contentView = nil
        panel.close()
        self.panel = nil
        panelRefreshGate.close()
        MemoryReclaim.trimAfterTeardown()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }

        if #available(macOS 27.0, *) {
            // macOS 27 起由 AppKit 的 expanded-interface session 驱动左键、
            // 键盘导航和系统结束回调;旧系统继续走本地兼容事件路径。
            statusItem.expandedInterfaceDelegate = self
        }

        #if DISPLAY_CONTROL
        if contentScope == .displayControls {
            statusItem.autosaveName = "DisplayControls"
            statusItem.length = NSStatusItem.squareLength
            button.image = DisplayControlStatusIcon.makeImage()
            button.imagePosition = .imageOnly
            button.setAccessibilityTitle(String(localized: "display.controls.title"))
            refreshStatusItemToolTip()
            return
        }
        #endif

        // 关键:图标走标准的 `button.image` 路径(而非往 button 塞 NSHostingView 子视图)。
        // 只有标准状态项图会被菜单栏系统跨屏复制并在「非活跃屏幕」自动变淡,与原生 app
        // 一致;自建子视图拿不到这个逐屏 dimming(表现为非活跃屏幕全亮)。动态内容(负载
        // 环/可变宽指标文本)通过 ImageRenderer 每次快照渲染成 NSImage 再赋给 button.image。
        statusItem.autosaveName = "SystemMonitor"
        button.imagePosition = .imageOnly
        button.image = nil
        button.setAccessibilityTitle("HagimiMonitor")

        refreshStatusItemImage()
        let hoverController = StatusItemHoverTooltipController(
            statusItem: statusItem,
            button: button
        ) { [weak self] in
            guard let self, self.shouldShowStatusItemToolTip else { return "" }
            return self.currentStatusItemTooltipText()
        }
        statusHoverTooltipController = hoverController
        cleanupBox.setCleanupAction {
            hoverController.invalidate()
        }
        refreshStatusItemToolTip()
        store.loadAnimator.setAnimationEnabled(store.settings.menuBarDisplayMode == .ring)

        // 只消费这一帧的新值；Published 在属性写回前发送，回读 store 会落后一帧。
        store.loadAnimator.$displayedComputeLoad
            .sink { [weak self] load in
                guard let self else { return }
                switch self.store.settings.menuBarDisplayMode {
                case .ring:
                    self.refreshStatusItemImage(displayedLoad: load)
                case .metrics:
                    break
                }
            }
            .store(in: &cancellables)
        // 环的进度和颜色都来自同一显示值，不再用每秒模块回报重刷原始颜色；
        // 指标模式沿面板可见模块变化刷新图标。
        store.$modules
            .sink { [weak self] _ in
                guard let self, self.store.settings.menuBarDisplayMode == .metrics else { return }
                self.refreshStatusItemImage()
            }
            .store(in: &cancellables)
        // 环形模式下沿未过滤的全量采样流同步刷新 VoiceOver 分项读数，
        // 避免隐藏 CPU/GPU/内存监控行后分项摘要滞留（内部已去重且不重绘图像）。
        store.allModulesPublisher
            .sink { [weak self] _ in
                guard let self, self.store.settings.menuBarDisplayMode == .ring else { return }
                self.updateStatusItemAccessibilityValue(
                    displayedLoad: self.store.loadAnimator.displayedComputeLoad,
                    coreLevel: self.store.loadAnimator.displayedCoreLevel
                )
            }
            .store(in: &cancellables)

        // 告警红点起灭:立即重刷,不等下一秒的 modules tick。
        PressureAlertCenter.shared.$menuBarUnread
            .sink { [weak self] _ in self?.refreshStatusItemImage() }
            .store(in: &cancellables)

        // 显示模式(环/指标)切换。
        store.settings.$menuBarDisplayMode
            .receive(on: RunLoop.main)
            .sink { [weak self] mode in
                guard let self else { return }
                self.store.loadAnimator.setAnimationEnabled(mode == .ring)
                self.refreshStatusItemImage()
            }
            .store(in: &cancellables)

        // 主题切换:重新快照(SwiftUI 内部不感知 NSStatusItem 的 appearance)。
        store.settings.$themePreference
            .sink { [weak self] _ in self?.refreshStatusItemImage() }
            .store(in: &cancellables)

        // 关键:直接监听 button 自身的 effectiveAppearance。焦点切换 / 壁纸变化 /
        // 菜单栏黑白模式翻转时,这个值会「即刻」更新——比等下一个采样 tick(~1s)
        // 快得多,图标墨色随焦点迅速跟随。option(.initial) 顺带完成首刷。
        button.publisher(for: \.effectiveAppearance, options: [.new])
            .sink { [weak self] _ in self?.refreshStatusItemImage() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.lastAccessibilitySummary = nil
                self?.refreshStatusItemImage()
            }
            .store(in: &cancellables)

        // 系统「增强对比度」等辅助显示设置变更时立即重刷，保证菜单栏图标同步响应。
        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStatusItemImage() }
            .store(in: &cancellables)
    }

    private func installEventMonitors() {
        let usesSystemExpandedInterface: Bool
        if #available(macOS 27.0, *) {
            usesSystemExpandedInterface = true
        } else {
            usesSystemExpandedInterface = false
        }

        // macOS 27 的左键必须交给状态栏系统,否则 expanded-interface session
        // 无法参与键盘导航和系统菜单跟踪;旧系统保留左键兼容路径。右键始终
        // 留给应用的上下文菜单,Cmd 手势始终交回系统处理。
        let localEventMask: NSEvent.EventTypeMask = usesSystemExpandedInterface
            ? [.rightMouseDown]
            : [.leftMouseDown, .rightMouseDown]
        let local = NSEvent.addLocalMonitorForEvents(matching: localEventMask) { [weak self] event in
            guard let self,
                  let button = self.statusItem.button,
                  event.window == button.window else {
                return event
            }

            let input: FluidPanelStatusItemInput?
            switch event.type {
            case .leftMouseDown:
                input = .leftMouseDown
            case .rightMouseDown:
                input = .rightMouseDown
            default:
                input = nil
            }
            guard let input else { return event }

            let route = FluidPanelStatusItemRoute.route(
                for: input,
                commandDown: event.modifierFlags.contains(.command),
                usesSystemExpandedInterface: usesSystemExpandedInterface
            )
            switch route {
            case .legacyToggle:
                self.statusHoverTooltipController?.cancelAndHide()
                self.handleStatusItemLeftClick(event)
                return nil
            case .contextMenu:
                self.statusHoverTooltipController?.cancelAndHide()
                self.dismissPanel(source: .userAction)
                self.showStatusItemContextMenu(for: button, event: event)
                return nil
            case .systemExpandedInterface, .commandDrag:
                self.statusHoverTooltipController?.cancelAndHide()
                return event
            }
        }

        // 面板打开时点击外部区域:关闭面板。
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.panel?.isVisible == true || self.awaitingGeometry else { return }
            guard ProcessInfo.processInfo.environment["HAGIMI_PANEL_BENCH"] == nil else { return }
            self.dismissPanel(source: .userAction)
        }
        cleanupBox.setMonitors(local: local, global: global)
    }

    // MARK: - Show / Hide

    private func handleStatusItemLeftClick(_ event: NSEvent) {
        // 单击即时切换面板。退出走右键上下文菜单,故不做双击判定,避免为等待
        // 双击窗口而延迟单击响应(那会导致面板"点了不出现")。
        togglePanel()
    }

    private func showStatusItemContextMenu(for button: NSStatusBarButton, event: NSEvent) {
        let menu = NSMenu(title: "HagimiMonitor")

        if contentScope == .systemMonitor {
            let toggleModeTitle = store.settings.menuBarDisplayMode == .ring
                ? String(localized: "contextMenu.switch-to-metrics")
                : String(localized: "contextMenu.switch-to-ring")
            let toggleModeItem = NSMenuItem(
                title: toggleModeTitle,
                action: #selector(toggleMenuBarDisplayModeFromMenu(_:)),
                keyEquivalent: ""
            )
            toggleModeItem.target = self
            menu.addItem(toggleModeItem)

            #if DIRECT_DISTRIBUTION
            let gameHUDItem = NSMenuItem(
                title: String(localized: "contextMenu.game-hud"),
                action: #selector(toggleGameHUDFromMenu(_:)),
                keyEquivalent: ""
            )
            gameHUDItem.target = self
            gameHUDItem.state = store.settings.gameHUDMasterEnabled ? .on : .off
            menu.addItem(gameHUDItem)
            #endif

            menu.addItem(.separator())
        }

        let settingsItem = NSMenuItem(
            title: String(localized: "contextMenu.settings"),
            action: #selector(openSettingsFromMenu(_:)),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: String(localized: "menu.quit"),
            action: #selector(terminateApplication(_:)),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)
        NSMenu.popUpContextMenu(menu, with: event, for: button)
    }

    @objc private func toggleMenuBarDisplayModeFromMenu(_ sender: Any?) {
        store.settings.menuBarDisplayMode = store.settings.menuBarDisplayMode == .ring ? .metrics : .ring
    }

    #if DIRECT_DISTRIBUTION
    @objc private func toggleGameHUDFromMenu(_ sender: Any?) {
        store.settings.gameHUDMasterEnabled.toggle()
    }
    #endif

    @objc private func openSettingsFromMenu(_ sender: Any?) {
        openSettingsAction(nil)
    }

    @objc private func terminateApplication(_ sender: Any?) {
        NSApp.terminate(sender)
    }

    private func togglePanel() {
        if panel?.isVisible == true || awaitingGeometry {
            dismissPanel()
        } else {
            showPanel()
        }
    }

    var isVisible: Bool { panel?.isVisible == true && !awaitingGeometry }

    #if DISPLAY_CONTROL
    func mediaOSDAnchor(on screen: NSScreen) -> CGRect? {
        guard statusItem.isVisible, let button = statusItem.button,
              let window = button.window, window.isVisible else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard !frame.isEmpty, frame.maxY <= screen.frame.maxY + 1,
              frame.minY >= screen.visibleFrame.maxY - 1,
              frame.midX >= screen.frame.minX, frame.midX <= screen.frame.maxX else { return nil }
        return frame
    }
    #endif

    /// 开关关闭时同步停止本窗口显示、回读并卸载闲置窗口树，避免保留无用常驻内存。
    func setMenuBarEntryEnabled(_ enabled: Bool) {
        if enabled {
            ensurePanelLoaded()
        } else {
            statusHoverTooltipController?.cancelAndHide()
            dismissPanel(animated: false)
            teardownPanelIfIdle()
        }
        statusItem.isVisible = enabled
    }

    func presentBenchmarkHost() {
        guard NativePanelMotionMode.diagnostics else { return }
        if panel?.isVisible != true { showPanel() }
    }

    func presentAnimationPrototype() {
        if panel?.isVisible != true { showPanel() }
        panel?.makeKeyAndOrderFront(nil)
    }

    private func showPanel() {
        let panel = ensurePanelLoaded()
        #if DISPLAY_CONTROL
        store.displayControlController.dismissMediaControlOSD()
        #endif
        // 用户点开面板即视为看过菜单栏那处告警:只清这一处红点,
        // 面板统计入口与统计页的红点各有各的清除时机。
        if contentScope == .systemMonitor { PressureAlertCenter.shared.markRead(.menuBar) }
        // 先作废在途淡出并清除关闭锁。首次几何准备可能在首帧返回
        // awaitingGeometry,也必须允许随后由系统 didEnd 正常收敛。
        dismissGeneration += 1
        dismissalInProgress = false
        let previousCap = layoutMetrics.maxContentHeight
        updateContentHeightCap()
        // 已准备好的容量和几何直接复用，普通读数追平不阻塞窗口显示。
        // 首次挂载或屏幕容量变化仍走完整准备，以免首帧裁切。
        let needsPreparation = panelMotion?.currentFrame == nil || previousCap != layoutMetrics.maxContentHeight
        if needsPreparation {
            panelRefreshGate.open()
            hostingView?.layoutSubtreeIfNeeded()
        }
        panelMotion?.resume()
        if panelMotion?.currentFrame == nil {
            awaitingGeometry = true
            if !panel.isVisible {
                let size = CGSize(width: MonitorConstants.panelIdealWidth + MonitorConstants.panelNativeShadowInset * 2,
                    height: min(layoutMetrics.maxContentHeight, currentScreen()?.visibleFrame.height ?? 800))
                setPanelFrame(size: size)
                panel.alphaValue = 0
                panel.ignoresMouseEvents = true
                // 首次测量需要已挂载的窗口渲染环境；透明引导帧不承接输入。
                panel.orderFrontRegardless()
                hostingView?.needsLayout = true
            }
            refreshStatusItemToolTip()
            return
        }
        awaitingGeometry = false
        let size: CGSize

            let screen = currentScreen() ?? NSScreen.main
            size = CGSize(width: MonitorConstants.panelIdealWidth + MonitorConstants.panelNativeShadowInset * 2,
                height: min(layoutMetrics.maxContentHeight, screen?.visibleFrame.height ?? 800))

        setPanelFrame(size: size)

        if #unavailable(macOS 27.0) {
            statusItem.button?.highlight(true)
            // 旧系统在全屏模式下仍需要兼容通知;macOS 27 由官方 session 管理。
            DistributedNotificationCenter.default().post(name: .beginMenuTracking, object: nil)
        }

        // 呼出直接显示已准备好的画面，展开区继续使用原有共享运动。
        // 冷重建若先走过 awaitingGeometry 会置 ignoresMouseEvents，这里显式恢复。
        // 成为 key window 会把焦点落在第一个可聚焦行。指针呼出先记成指针输入，
        // 再在下一轮清掉这处自动焦点，避免首行无故套上键盘轮廓。
        panel.ignoresMouseEvents = false
        panel.alphaValue = 1
        schedulePointerFocusReset()
        panel.makeKeyAndOrderFront(nil)
        refreshStatusItemToolTip()
        panelMotion?.nativeLayer.panelDidShow()
        if contentScope == .systemMonitor { store.panelDidAppear() }
        #if DEBUG
        PanelUXAcceptanceProbe.record("menu.show", visible: panel.isVisible)
        #endif
        panelRefreshGate.open()
    }

    private var dismissalInProgress = false

    private func cancelExpandedInterfaceSessionIfNeeded() {
        if #available(macOS 27.0, *) {
            statusItem.expandedInterfaceSession?.cancel()
        }
    }

    private func dismissPanel(
        source: FluidPanelDismissalSource = .userAction,
        animated: Bool = true
    ) {
        let decision = FluidPanelDismissalDecision.make(
            panelIsVisible: panel?.isVisible == true,
            awaitingGeometry: awaitingGeometry,
            dismissalInProgress: dismissalInProgress,
            source: source
        )
        guard decision.shouldBegin else { return }

        if decision.closesAwaitingGeometry {
            awaitingGeometry = false
            panelMotion?.suspend()
            panel?.orderOut(nil)
            resetKeyboardFocus()
            panelRefreshGate.close()
            if decision.shouldCancelExpandedInterfaceSession {
                cancelExpandedInterfaceSessionIfNeeded()
            }
            refreshStatusItemToolTip()
            return
        }

        guard let panel else { return }

        // 先锁住关闭状态再 cancel:AppKit 可能同步发出 didEnd 回调,回调只需
        // 观察到幂等状态并返回,避免递归 cancel/重复动画。
        dismissalInProgress = true
        if decision.shouldCancelExpandedInterfaceSession {
            cancelExpandedInterfaceSessionIfNeeded()
        }
        panelMotion?.suspend()

        // 工具浮层是面板的子窗口,面板隐藏前先显式收起,避免残留。
        if contentScope == .systemMonitor { QuickToolsStore.shared.popoverPresenter.dismiss() }

        if #unavailable(macOS 27.0) {
            DistributedNotificationCenter.default().post(name: .endMenuTracking, object: nil)
        }

        // 代际令牌:淡出期间(0.18s)若被重开(showPanel 递增令牌),
        // 过期的 completionHandler 不再执行 orderOut,避免把刚呼出的面板藏掉。
        dismissGeneration += 1
        let generation = dismissGeneration

        if !animated {
            completePanelDismissal(generation: generation)
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.completePanelDismissal(generation: generation)
            }
        }
    }

    private func completePanelDismissal(generation: Int) {
        guard generation == dismissGeneration else { return }
        if let panel {
            panel.orderOut(nil)
            resetKeyboardFocus()
            panelMotion?.resetForHiddenPanel?()
            #if DEBUG
            PanelUXAcceptanceProbe.record("menu.hide", visible: panel.isVisible)
            #endif
            panel.alphaValue = 1
        }
        if #unavailable(macOS 27.0) {
            statusItem.button?.highlight(false)
        }
        if contentScope == .systemMonitor { store.panelDidDisappear() }
        dismissalInProgress = false
        refreshStatusItemToolTip()
        // 关门晚于上面的隐藏回调发布,保证 isPanelVisible 变 false 的
        // 最后一次转发送达视图、驱动隐藏复位;此后冻结面板树。
        panelRefreshGate.close()
    }

    /// dismissPanel 代际令牌,showPanel 时递增使在途淡出回调失效。
    private var dismissGeneration = 0
    /// 指针呼出后的清焦点代际。按键或更新的呼出/隐藏会使过期清理失效。
    private var pointerFocusResetID = 0

    /// 面板视图热保留期间隐藏后键盘焦点会留下来，隐藏时直接清掉。
    private func resetKeyboardFocus() {
        pointerFocusResetID &+= 1
        (panel as? NativePanelWindow)?.cancelPointerFocusReset = nil
        panel?.makeFirstResponder(nil)
        NotificationCenter.default.post(name: .hagimiPanelKeyboardFocusReset, object: nil)
    }

    /// 在窗口接受自动焦点之前记成指针输入，并在系统落焦之后再清一次。
    private func schedulePointerFocusReset() {
        PanelKeyboardFocusRing.notePointer()
        pointerFocusResetID &+= 1
        let id = pointerFocusResetID
        (panel as? NativePanelWindow)?.cancelPointerFocusReset = { [weak self] in
            self?.pointerFocusResetID &+= 1
        }
        NotificationCenter.default.post(name: .hagimiPanelKeyboardFocusReset, object: nil)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.applyPointerFocusReset(id: id)
            }
        }
    }

    private func applyPointerFocusReset(id: Int) {
        guard id == pointerFocusResetID else { return }
        panel?.makeFirstResponder(nil)
        NotificationCenter.default.post(name: .hagimiPanelKeyboardFocusReset, object: nil)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, id == self.pointerFocusResetID else { return }
                self.panel?.makeFirstResponder(nil)
                NotificationCenter.default.post(name: .hagimiPanelKeyboardFocusReset, object: nil)
            }
        }
    }

    /// 把「菜单栏下沿 → 屏幕可视区底部」的可用高度下发给内容侧:面板主体据此
    /// 自行封顶(header 固定,主体在内部 ScrollView 滚动),上报的自然尺寸随之
    /// 不再超限,窗口层的 clamp 仅作兜底。
    private func updateContentHeightCap() {
        if let screen = NativePanelMotionMode.testScreen {
            layoutMetrics.maxContentHeight = screen.visibleFrame.height - Self.panelBottomMargin
            return
        }
        guard let buttonWindow = statusItem.button?.window,
              let screen = buttonWindow.screen else { return }
        let available = buttonWindow.frame.minY - screen.visibleFrame.minY - Self.panelBottomMargin
        guard available > 0, layoutMetrics.maxContentHeight != available else { return }
        layoutMetrics.maxContentHeight = available
    }

    private func setPanelFrame(size: CGSize, display: Bool = true) {
        guard let panel else { return }
        if let screen = NativePanelMotionMode.testScreen {
            updateContentHeightCap()
            let frame = CGRect(x: screen.visibleFrame.midX - size.width / 2,
                y: screen.visibleFrame.maxY - size.height, width: size.width, height: size.height)
            if panel.frame != frame { panel.setFrame(frame, display: display) }
            return
        }
        guard let buttonWindow = statusItem.button?.window else {
            panel.setContentSize(size)
            panel.center()
            return
        }

        updateContentHeightCap()
        let buttonFrame = buttonWindow.frame
        var size = size

        // 底部封顶兜底:内容侧已据 layoutMetrics 自行封顶,正常不会超限;此处
        // 再 clamp 一道,防 header 高度未测定等瞬态下的首帧溢出。
        if let screen = buttonWindow.screen {
            let available = buttonFrame.minY - screen.visibleFrame.minY - Self.panelBottomMargin
            if available > 0 {
                size.height = min(size.height, available)
            }
        }

        var origin = buttonFrame.origin

        // macOS 坐标原点在左下:origin.y 减去窗口高度,使顶边钉在菜单栏下沿,
        // 面板只向下生长。左边缘与按钮对齐,补偿窗口边框。
        origin.y -= size.height - (MonitorConstants.panelNativeShadowInset)
        origin.x -= Self.windowBorderSize + (MonitorConstants.panelNativeShadowInset)

        var newFrame = CGRect(origin: origin, size: size)

        // 越过屏幕右缘时向左回收;越左缘时向右回收。
        if let screen = buttonWindow.screen {
            if newFrame.maxX > screen.visibleFrame.maxX {
                newFrame.origin.x = screen.visibleFrame.maxX - size.width - Self.windowBorderSize
            }
            if newFrame.minX < screen.visibleFrame.minX {
                newFrame.origin.x = screen.visibleFrame.minX + Self.windowBorderSize
            }
        }

        guard newFrame != panel.frame else { return }
        // 容量和定位直接提交；展开轨迹由内部图层拥有，避免产生竞争的窗口补间。
        panel.setFrame(newFrame, display: display)
    }

    #if DIRECT_DISTRIBUTION
    /// Game HUD 显隐不经过负载动画。订阅后徽章与浮窗同一轮界面更新,不用等下一拍采样。
    func observeGameHUDBadge(_ coordinator: GameHUDCoordinator) {
        coordinator.$isShowing
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshStatusItemImage()
            }
            .store(in: &cancellables)
    }
    #endif

    /// 直接更新状态项图像，按图像的逻辑宽度为按钮预留空间。
    private func refreshStatusItemImage(displayedLoad: Double? = nil) {
        // 用「状态项按钮的外观」而非 App 全局外观来决定墨色:菜单栏图标的黑/白由
        // 系统按当前壁纸/菜单栏底色决定(彩色壁纸下会走白字模式),button 的
        // effectiveAppearance 已反映这一判定,与旁边系统图标同步;若用 App 全局外观,
        // 浅色系统 + 彩色壁纸时会画成黑环,和白色的系统图标格格不入。
        let appearance = statusItem.button?.effectiveAppearance ?? NSApp.effectiveAppearance
        let isDark = appearance.isDark
        let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast || appearance.isHighContrast
        let showsAlert = PressureAlertCenter.shared.menuBarUnread
        // Game HUD 徽章:硬件浮窗显示中时点亮(与告警红点各自独立角位，可同时显示)。
        // Game HUD 仅官网版提供,沙盒恒无徽章。
        #if DIRECT_DISTRIBUTION
        let showsHUDBadge = AppDelegate.shared?.gameHUDCoordinator.isShowing ?? false
        #else
        let showsHUDBadge = false
        #endif

        // 环模式:MenuBarComputeRingIcon 已直接产出一张缓存好的 21×21 AppKit NSImage,
        // 无需再走 SwiftUI + ImageRenderer 二次光栅化。直接赋给 button.image,可绕开
        // CoreSVG/ImageRenderer 的快照中间对象(CGImage/NSCGImageSnapshotRep/SVGPath)——
        // 它们会随负载动画持续累积、常驻不释放,推高空闲 CPU。
        // 该 NSImage 由绘制闭包惰性渲染,系统绘制时会按各屏 scale 原生重画,多屏依旧清晰;
        // 内部读 NSAppearance.currentDrawing() 判定墨色,与 button 外观同步。
        if store.settings.menuBarDisplayMode == .ring {
            let load = displayedLoad ?? store.loadAnimator.displayedComputeLoad
            let coreLevel = store.loadAnimator.displayedCoreLevel
            updateStatusItemAccessibilityValue(
                displayedLoad: load,
                coreLevel: coreLevel,
                showsAlert: showsAlert,
                showsHUDBadge: showsHUDBadge
            )
            // 切到环形模式时失效指标缓存:之后切回指标模式时,即使文本碰巧与上次
            // 相同,也得重新栅格化(当前 button.image 已是环形图)。
            lastMetricsRenderKey = nil
            let image = MenuBarComputeRingIcon.image(
                load: load,
                darkMode: isDark,
                coreLevel: coreLevel,
                showsAlert: showsAlert,
                showsHUDBadge: showsHUDBadge,
                increaseContrast: increaseContrast
            )
            // 负载未跨整数桶 / 外观未变时,image(...) 返回同一缓存 NSImage 对象。此时跳过
            // button.image 重新赋值:$modules 每秒 tick 都会触发本方法,重复赋同一张图会让
            // AppKit 反复为其生成缓存位图 rep(NSCGImageSnapshotRep),静置也持续累积。
            // 直接比较 statusItem.button?.image(真实显示状态),而非另开一个影子变量:
            // 后者在指标模式分支改写 button.image 后不会同步更新,会导致「指标→环形」
            // 切换回来时误判「未变」而漏刷新。
            guard image !== statusItem.button?.image else { return }
            // isTemplate 已在 MenuBarComputeRingIcon.image(...) 内部设置,此处无需重复赋值。
            statusItem.button?.image = image
            // 与旧的 .padding(.horizontal) 等价:图像左右各补留白。
            updateStatusItemLength(image.size.width + Self.statusItemHorizontalPadding * 2)
            return
        }

        let liveLoad = displayedLoad ?? store.combinedComputeLoad
        updateStatusItemAccessibilityValue(
            displayedLoad: liveLoad,
            coreLevel: MenuBarCoreLevel.normal.updated(for: liveLoad),
            showsAlert: showsAlert,
            showsHUDBadge: showsHUDBadge
        )

        // 指标(文本)模式:直接走 CoreGraphics + CoreText 栅格化,避免 SwiftUI.ImageRenderer
        // 拉起 Metal/RenderBox 离屏管线导致数十 MB 图形内存常驻。
        // 先按最大屏 scale、外观与当前指标文本构造去重键,命中即跳过重绘。
        let scale = NSScreen.screens.map(\.backingScaleFactor).max()
            ?? statusItem.button?.window?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor ?? 2
        // 横排总宽由布局引擎按指标集合静态算死,与实时数值无关:
        // 无论数值怎么变,快照宽度恒定、statusItem.length 不动、不推挤邻居图标。
        let badge = MenuBarBadgePresentation(showsAlert: showsAlert, showsHUDBadge: showsHUDBadge)
        let renderKey = MenuBarMetricsRenderKey(
            items: store.menuBarMetricItems,
            isDark: isDark,
            increaseContrast: increaseContrast,
            layout: store.settings.menuBarMetricLayoutStyle,
            scale: scale,
            badge: badge
        )
        guard renderKey != lastMetricsRenderKey else { return }

        guard let image = MenuBarMetricImageRenderer.image(
            items: renderKey.items,
            layoutStyle: renderKey.layout,
            isDark: isDark,
            increaseContrast: increaseContrast,
            scale: scale,
            horizontalPadding: Self.statusItemHorizontalPadding,
            badge: badge,
            appearance: appearance
        ) else {
            return
        }

        statusItem.button?.image = image
        updateStatusItemLength(image.size.width)
        // 仅在成功产出图像后记录去重键:渲染失败时保留旧键,下个 tick 会重试。
        lastMetricsRenderKey = renderKey
    }

    private func updateStatusItemLength(_ width: CGFloat) {
        let target = max(width.rounded(.up), 24)
        guard statusItem.length != target else { return }
        statusItem.length = target
        refreshStatusItemToolTip()
    }

    /// 同步状态项悬停提示：面板打开或过渡期间抑制悬停摘要，面板完全收起后恢复。
    /// 主监控图标使用独立的极短防抖悬停浮窗，显示器控制入口保持原生 `button.toolTip`。
    private func refreshStatusItemToolTip() {
        #if DISPLAY_CONTROL
        if contentScope == .displayControls {
            guard let button = statusItem.button else { return }
            let target = shouldShowStatusItemToolTip ? String(localized: "display.controls.title") : nil
            if button.toolTip != target {
                button.toolTip = target
            }
            return
        }
        #endif

        guard contentScope == .systemMonitor else { return }
        statusHoverTooltipController?.setEnabled(shouldShowStatusItemToolTip)
    }

    private func currentStatusItemTooltipText() -> String {
        let coreLevel: MenuBarCoreLevel = store.settings.menuBarDisplayMode == .ring
            ? store.loadAnimator.displayedCoreLevel
            : MenuBarCoreLevel.normal.updated(for: store.combinedComputeLoad)
        return makeStatusSummary(
            displayedLoad: store.combinedComputeLoad,
            coreLevel: coreLevel
        ).tooltipText
    }

    private func updateStatusItemAccessibilityValue(
        displayedLoad: Double,
        coreLevel: MenuBarCoreLevel,
        showsAlert: Bool? = nil,
        showsHUDBadge: Bool? = nil
    ) {
        let summary = makeStatusSummary(
            displayedLoad: displayedLoad,
            coreLevel: coreLevel,
            showsAlert: showsAlert,
            showsHUDBadge: showsHUDBadge
        )
        guard summary != lastAccessibilitySummary else { return }
        lastAccessibilitySummary = summary
        statusItem.button?.setAccessibilityValue(summary.accessibilityValue)
    }

    private func makeStatusSummary(
        displayedLoad: Double,
        coreLevel: MenuBarCoreLevel? = nil,
        showsAlert: Bool? = nil,
        showsHUDBadge: Bool? = nil
    ) -> MenuBarStatusSummary {
        let breakdown = store.computeLoadBreakdown
        let alertVisible = showsAlert ?? (contentScope == .systemMonitor && PressureAlertCenter.shared.menuBarUnread)
        let hudVisible: Bool = {
            if let showsHUDBadge { return showsHUDBadge }
            #if DIRECT_DISTRIBUTION
            return contentScope == .systemMonitor && (AppDelegate.shared?.gameHUDCoordinator.isShowing ?? false)
            #else
            return false
            #endif
        }()
        let resolvedCoreLevel = coreLevel ?? MenuBarCoreLevel.normal.updated(for: displayedLoad)
        return MenuBarStatusSummary(
            combinedLoad: displayedLoad,
            coreLevel: resolvedCoreLevel,
            cpuUsage: breakdown.cpu,
            gpuUsage: breakdown.gpu,
            memoryPressure: breakdown.memoryPressure,
            showsAlert: alertVisible,
            showsHUDBadge: hudVisible
        )
    }

    /// 打开设置窗口前关闭面板(供 AppDelegate 的 openSettings 闭包调用)。
    /// 不直接调用 openSettingsAction,因为关闭面板和打开设置需要由外部协调。
    func dismissPanelForSettings() {
        guard panel?.isVisible == true || awaitingGeometry else { return }
        // 设置窗口需要立即接管焦点;沿用统一关闭状态机并跳过淡出。
        // macOS 27 由 session.cancel() 结束官方 expanded-interface 会话,
        // 旧系统的私有通知只在 dismissPanel 的 legacy availability 分支发送。
        dismissPanel(source: .userAction, animated: false)
    }

    #if DEBUG
    var isGeometryReadyForTesting: Bool { panelMotion?.currentFrame != nil }
    var isPanelLoadedForTesting: Bool { panel != nil && hostingView != nil }
    var panelForTesting: NSPanel? { panel }
    var hostingViewForTesting: NSView? { hostingView }
    func showPanelForTesting() { showPanel() }
    func dismissPanelForTesting() { dismissPanel(source: .userAction, animated: false) }
    func teardownPanelForTesting() { teardownPanelIfIdle() }
    #endif

    // MARK: - NSWindowDelegate

    nonisolated func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated {
            // 基准采集保持窗口可见,焦点切换不取消尚未完成的操作序列。
            guard ProcessInfo.processInfo.environment["HAGIMI_PANEL_BENCH"] == nil else { return }
            // macOS 27 的 expanded-interface session 由 AppKit 管理生命周期。
            // 面板在 session 内短暂失去 key 并不等于用户要求关闭;真正结束时
            // 由 statusItemDidEndExpandedInterfaceSession 统一收口。
            if #available(macOS 27.0, *), statusItem.expandedInterfaceSession != nil {
                return
            }
            dismissPanel(source: .userAction)
        }
    }
}



// MARK: - Layout Metrics / Root View

/// 控制器 → SwiftUI 的布局约束通道。目前只有一项:内容总高度上限
/// (菜单栏下沿到屏幕可视区底部的可用空间)。
@MainActor
final class FluidPanelLayoutMetrics: ObservableObject {
    @Published var maxContentHeight: CGFloat = .infinity
}

/// 根视图包装:观察 layoutMetrics 并把高度上限注入环境。单独包一层是因为
/// `.environment` 的值在 rootView 构造时就固定了,需要一个观察者视图在
/// 上限变化(换屏/Dock 变化)时重新注入。
private struct FluidPanelRootView: View {
    let store: MonitorStore
    let refreshGate: PanelRefreshGate
    @ObservedObject var metrics: FluidPanelLayoutMetrics
    let contentScope: MonitorPanelContentScope
    let dismiss: @MainActor () -> Void

    var body: some View {
        MonitorPanelView(store: store, refreshGate: refreshGate, contentScope: contentScope,
                         dismissMenuBarPanel: dismiss)
            .environment(\.panelMaxContentHeight, metrics.maxContentHeight)
    }
}

// MARK: - Panel Max Content Height Environment Key

/// 面板内容总高度上限。MonitorPanelView 据此计算主体 ScrollView 的 maxHeight,
/// 使 header 固定、仅主体滚动。默认 .infinity(钉住面板等其他宿主不封顶)。
enum PanelMaxContentHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = .infinity
}

extension EnvironmentValues {
    var panelMaxContentHeight: CGFloat {
        get { self[PanelMaxContentHeightKey.self] }
        set { self[PanelMaxContentHeightKey.self] = newValue }
    }
}

// MARK: - OpenSettings Environment Key

/// 自定义环境键,用于将 openSettings 闭包注入到 NSHostingView 承载的 SwiftUI 视图树中。
/// `OpenSettingsAction` 是 SwiftUI 内部类型,无法在 NSHostingView 构造时直接注入,
/// 因此用自定义环境键传递闭包,在 MonitorPanelView 中读取并调用。
enum OpenSettingsActionKey: EnvironmentKey {
    struct Action: Sendable {
        let action: @MainActor (SettingsTab?) -> Void

        init(_ action: @escaping @MainActor (SettingsTab?) -> Void) {
            self.action = action
        }

        @MainActor func callAsFunction(_ tab: SettingsTab? = nil) {
            action(tab)
        }
    }

    static let defaultValue: Action = Action({ _ in })
}

extension EnvironmentValues {
    var fluidOpenSettings: OpenSettingsActionKey.Action {
        get { self[OpenSettingsActionKey.self] }
        set { self[OpenSettingsActionKey.self] = newValue }
    }
}

// MARK: - Notification Names

private extension Notification.Name {
    static let beginMenuTracking = Notification.Name("com.apple.HIToolbox.beginMenuTrackingNotification")
    static let endMenuTracking = Notification.Name("com.apple.HIToolbox.endMenuTrackingNotification")
}

@available(macOS 27.0, *)
extension FluidPanelController: NSStatusItemExpandedInterfaceDelegate {
    func statusItem(_ statusItem: NSStatusItem, didBegin expandedInterfaceSession: NSStatusItemExpandedInterfaceSession) {
        showPanel()
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        // 系统已经清空 expandedInterfaceSession,这里不能再次 cancel;
        // dismissPanel 的幂等状态同时覆盖主动 cancel 触发的重入回调。
        dismissPanel(source: .systemEnd, animated: animated)
    }
}

extension FluidPanelController: PanelWindowSubmissionAdapter {
    var isWindowUnoccluded: Bool { panel?.isVisible == true && panel?.occlusionState.contains(.visible) == true }
    func bindMotion(_ motion: SingleHostMotionCoordinator) {
        panelMotion = motion
        if motion.currentFrame != nil { geometryDidPrepare() }
    }
    func geometryDidPrepare() {
        guard awaitingGeometry else { return }
        awaitingGeometry = false
        showPanel()
    }
    func submitWindowFrame(size: CGSize, frameID: UInt) {
        guard panel?.contentView != nil else { return }
        setPanelFrame(size: size, display: false)
    }
    func currentScreen() -> NSScreen? { NativePanelMotionMode.testScreen ?? statusItem.button?.window?.screen ?? panel?.screen }
    func completePresentationLayout() { hostingView?.layoutSubtreeIfNeeded() }
}
