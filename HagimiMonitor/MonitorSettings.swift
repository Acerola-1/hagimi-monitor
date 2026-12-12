import Combine
import Foundation
import ServiceManagement
import SwiftUI

enum AppThemePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system:
            String(localized: "theme.system")
        case .light:
            String(localized: "theme.light")
        case .dark:
            String(localized: "theme.dark")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system:
            nil
        case .light:
            .light
        case .dark:
            .dark
        }
    }

    /// 窗口外观:设置窗口与报表窗口按偏好设置 `NSWindow.appearance`。
    /// 跟随系统用 nil(交给系统外观);状态栏图标不走这里,它必须跟随菜单栏实际明暗。
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum MonitorColorSchemePreference: String, CaseIterable, Identifiable {
    case vibrant
    case balanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vibrant:
            String(localized: "color-scheme.vibrant")
        case .balanced:
            String(localized: "color-scheme.balanced")
        }
    }
}

/// 内存卡片头部主显示指标:压力等级(默认)或使用率。
/// 仅交换显示位置,不影响 severity / 负载环等由使用率驱动的逻辑。
/// case 顺序即设置页分段选择器的展示顺序。
enum MemoryPrimaryMetricPreference: String, CaseIterable, Identifiable {
    case pressure
    case usage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pressure:
            String(localized: "memory-primary-metric.pressure")
        case .usage:
            String(localized: "memory-primary-metric.usage")
        }
    }
}

/// 界面语言偏好:跟随系统或强制中文/英文。
/// 切换通过覆写 `AppleLanguages` 并重启进程生效——面板/设置等常驻视图树、
/// AppKit 菜单的本地化字符串均已按当前语言求值,不重启会出现新旧混杂,
/// 整进程重启是唯一原子切换方式(重启提示见 GeneralSettingsView)。
enum AppLanguagePreference: String, CaseIterable, Identifiable {
    case system
    case chinese
    case english

    var id: String { rawValue }

    /// 选项文案:语言名固定用各自原文(简体中文/English),任何界面语言下
    /// 用户都能认出;仅「跟随系统」随当前界面语言本地化。
    var title: String {
        switch self {
        case .system:
            String(localized: "language.system")
        case .chinese:
            "简体中文"
        case .english:
            "English"
        }
    }

    /// 覆写 AppleLanguages 用的语言代码;system 为 nil(移除覆写,回落系统首选)。
    var appleLanguageCode: String? {
        switch self {
        case .system:
            nil
        case .chinese:
            "zh-Hans"
        case .english:
            "en"
        }
    }

    /// 把偏好写入系统语言覆写键。该键在进程启动时由系统读取,变更后需重启生效。
    func applyAppleLanguageOverride() {
        let defaults = UserDefaults.standard
        if let appleLanguageCode {
            defaults.set([appleLanguageCode], forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
    }
}

/// 高负载警报白名单中的忽略应用条目。
nonisolated struct AlertIgnoredApp: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let displayName: String
    let bundleIdentifier: String?

    func matches(appKey: String, name: String) -> Bool {
        if appKey == id { return true }
        let selfBundleID: String? = {
            if let bundleIdentifier, !bundleIdentifier.isEmpty {
                return bundleIdentifier
            }
            if id.hasPrefix("bundle:") {
                let suffix = String(id.dropFirst("bundle:".count))
                return suffix.isEmpty ? nil : suffix
            }
            return nil
        }()
        if let selfBundleID, appKey == selfBundleID {
            return true
        }
        if appKey.hasPrefix("bundle:") {
            let otherBundleID = String(appKey.dropFirst("bundle:".count))
            if let selfBundleID, !otherBundleID.isEmpty {
                return selfBundleID == otherBundleID
            }
        }
        return !displayName.isEmpty && displayName.caseInsensitiveCompare(name) == .orderedSame
    }

    static func from(bundleURL: URL) -> AlertIgnoredApp? {
        guard let bundle = Bundle(url: bundleURL) else { return nil }
        let bundleID = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? bundleURL.deletingPathExtension().lastPathComponent
        let displayName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !displayName.isEmpty else { return nil }
        let normalizedBundleID = (bundleID?.isEmpty == false) ? bundleID : nil
        let id = normalizedBundleID.map { "bundle:\($0)" } ?? "name:\(displayName)"
        return AlertIgnoredApp(id: id, displayName: displayName, bundleIdentifier: normalizedBundleID)
    }

    static func from(runningApp: NSRunningApplication) -> AlertIgnoredApp? {
        let bundleID = runningApp.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName = runningApp.localizedName
            ?? runningApp.bundleURL?.deletingPathExtension().lastPathComponent
            ?? ""
        let displayName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !displayName.isEmpty else { return nil }
        let normalizedBundleID = (bundleID?.isEmpty == false) ? bundleID : nil
        let id = normalizedBundleID.map { "bundle:\($0)" } ?? "name:\(displayName)"
        return AlertIgnoredApp(id: id, displayName: displayName, bundleIdentifier: normalizedBundleID)
    }

    static func from(appKey: String, displayName: String) -> AlertIgnoredApp {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? appKey : trimmedName
        if appKey.hasPrefix("bundle:") {
            let bundleID = String(appKey.dropFirst("bundle:".count))
            if !bundleID.isEmpty {
                return AlertIgnoredApp(id: appKey, displayName: name, bundleIdentifier: bundleID)
            }
        }
        return AlertIgnoredApp(id: appKey.isEmpty ? "name:\(name)" : appKey, displayName: name, bundleIdentifier: nil)
    }
}

final class MonitorSettings: ObservableObject {
    @Published var launchAtLogin: Bool = false {
        didSet { persistLaunchAtLogin(launchAtLogin) }
    }
    @Published private(set) var launchAtLoginError: String?
    @Published private(set) var launchAtLoginNeedsApproval = false
    @Published var languagePreference: AppLanguagePreference = .system
    @Published var themePreference: AppThemePreference = .system
    @Published var colorSchemePreference: MonitorColorSchemePreference = .vibrant
    @Published var liquidGlassEnabled: Bool = false
    @Published var ringSource: HaloRingSource = .combined
    @Published var menuBarDisplayMode: MenuBarDisplayMode = .ring
    @Published private(set) var menuBarMetricKinds: [MenuBarMetricKind] = MenuBarMetricKind.defaultSelection
    @Published var menuBarMetricLayoutStyle: MenuBarMetricLayoutStyle = .icon
    @Published var displayModuleVisible: Bool = false
    @Published var displayControlMenuBarEnabled: Bool = false
    @Published var displayControlsExpandedByDefault: Bool = false
    @Published var displayBrightnessControlEnabled: Bool = true
    @Published var displayVolumeControlEnabled: Bool = true
    @Published var displayContrastControlEnabled: Bool = false
    @Published var mediaKeyBrightnessEnabled: Bool = false
    @Published var mediaKeyVolumeEnabled: Bool = false
    @Published var showMemoryProcesses: Bool = true
    /// 各类 TOP 列表默认包含系统进程:WindowServer 等系统进程常是占用大头,
    /// 隐藏后列表常显得空。
    @Published var memoryShowSystemProcesses: Bool = true
    @Published var memoryPrimaryMetric: MemoryPrimaryMetricPreference = .pressure
    @Published private(set) var panelChartStyles: [MonitorKind: PanelHistoryChartStyle] = [:]
    @Published var showCPUProcesses: Bool = true
    @Published var cpuShowSystemProcesses: Bool = true
    @Published var showGPUProcesses: Bool = true
    @Published var gpuShowSystemProcesses: Bool = true
    @Published var showDiskProcesses: Bool = true
    @Published var diskShowSystemProcesses: Bool = true
    @Published var showNetworkProcesses: Bool = true
    @Published var networkShowSystemProcesses: Bool = true
    /// 数据统计总开关:关闭后停止记录监控数据与使用打卡,历史数据保留。
    @Published var statisticsEnabled: Bool = true
    /// 通知总开关,**默认关**:关掉后菜单栏图标红点、系统通知与面板统计入口红点
    /// 一律不出现。它与 `statisticsEnabled` 是两个维度——那个管「记录与统计」,
    /// 这个只管「要不要打扰我」,所以不做成同一个开关。
    @Published var alertNotificationsEnabled: Bool = false
    /// 分项警报开关（在通知总开关开启后生效）。
    @Published var alertMemoryPressureEnabled: Bool = true
    @Published var alertThermalPressureEnabled: Bool = true
    @Published var alertHighLoadAppEnabled: Bool = true
    /// 高负载警报忽略名单：不发通知且不弹出设置页高负载横幅，但正常计入统计历史。
    @Published private(set) var alertIgnoredApps: [AlertIgnoredApp] = []
    /// 小工具(快捷功能)入口是否在面板中显示。
    @Published var quickToolsVisible: Bool = true
    /// 键盘锁定自动解锁时长(分钟),写入前约束在
    /// `KeyboardLockController.autoUnlockMinuteOptions`。
    @Published var keyboardLockAutoUnlockMinutes: Int = KeyboardLockController.defaultAutoUnlockMinutes
    /// 键盘锁定是否同时拦截外接键盘(默认 false:仅拦截内置键盘,外接键盘保持可用)。
    @Published var keyboardLockBlocksExternal: Bool = false
    /// 在工具浮层中显示的工具集合。集合由 QuickToolKind 驱动,新增工具只补枚举
    /// case 与本地化,存储/迁移/设置页/浮层自动跟随,无需逐处改动。
    @Published private(set) var visibleQuickTools: Set<QuickToolKind> = []
    @Published private(set) var visibleKinds: Set<MonitorKind> = []
    /// 呼出面板时默认展开的模块集合(逐模块设置,非全局开关)。
    @Published private(set) var defaultExpandedKinds: Set<MonitorKind> = []
    @Published private(set) var enabledMetrics: [MonitorKind: Set<String>] = [:]
    /// 排列偏好保存完整 ID，显隐或暂时缺失不修改顺序。
    @Published private(set) var panelOrders: [String: [String]] = [:]

    #if DIRECT_DISTRIBUTION
    // MARK: - Game HUD

    /// Game HUD 总开关:实际显示还需前台命中启用名单且
    /// 目标窗口可确认;开启不等于正在显示。新用户默认关闭。
    @Published var gameHUDMasterEnabled: Bool = false
    /// Game HUD 硬件指标勾选。与主面板模块显隐(`visibleKinds`/`enabledMetrics`)
    /// 完全独立:主面板隐藏 CPU 行不影响 HUD 读 CPU。
    @Published private(set) var gameHUDEnabledMetricIDs: Set<GameHUDMetricID> = GameHUDMetricCatalog.defaultEnabledIDs()
    /// 统一应用登记:自动来源、手动添加与黑名单的唯一所有者。
    /// 名单投影和显示资格都从这里读取,避免视图分别拼接多个集合。
    @Published private(set) var gameHUDRegistry = GameHUDAppRegistry()
    /// 卡片背景透明度(0...1,透出程度);默认还原现有背景外观。
    @Published private(set) var gameHUDCardTransparency: Double = GameHUDBackgroundAppearance.defaultTransparency(for: .card)
    /// 顶部横条背景透明度;与卡片分别保存。
    @Published private(set) var gameHUDTopStripTransparency: Double = GameHUDBackgroundAppearance.defaultTransparency(for: .topStrip)
    /// 硬件 HUD 在目标窗口的四象限(左上、右上、左下、右下，默认右下)。
    @Published var gameHUDSidePreference: GameHUDSide = .bottomRight
    /// 默认使用顶部单行横条；放不下时回退卡片布局。
    @Published var gameHUDPresentationStyle: GameHUDPresentationStyle = .topStrip

    #endif

    /// 钉住面板窗口位置持久化。
    @Published var pinnedPanelOriginX: Double? = nil
    @Published var pinnedPanelOriginY: Double? = nil

    private let loginItemStatus: () -> SMAppService.Status
    private let setLoginItemEnabled: (Bool) throws -> Void
    private let defaults: UserDefaults
    private var isUpdatingLaunchAtLogin = false
    private var cancellables = Set<AnyCancellable>()

    init(
        defaults: UserDefaults = .standard,
        loginItemStatus: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
        setLoginItemEnabled: @escaping (Bool) throws -> Void = { enabled in
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        }
    ) {
        self.defaults = defaults
        self.loginItemStatus = loginItemStatus
        self.setLoginItemEnabled = setLoginItemEnabled

        #if DIRECT_DISTRIBUTION
        // 必须在任何迁移写入之前取快照:新用户第二次启动时已被写入迁移标记,
        // 用当前键表判断会把新用户误判成旧档案。
        let hadExistingSettingsBeforeMigration = defaults.dictionaryRepresentation().keys.contains {
            $0.hasPrefix("settings.")
        }
        #endif

        // 在其他设置迁移写入标记前识别存量安装；旧版即使从未修改设置，
        // 也会保存 settings.metricsDefaultOnMigrated 等迁移标记。
        // 独立的一次性标记避免新用户第二次启动时被误判为升级用户。
        if !defaults.bool(forKey: Keys.panelChartStylesMigrated) {
            let hasExistingSettings = defaults.dictionaryRepresentation().keys.contains {
                $0.hasPrefix("settings.") && $0 != Keys.panelChartStylesMigrated
            }
            if defaults.object(forKey: Keys.panelChartStyles) == nil, hasExistingSettings {
                let styles = Dictionary(uniqueKeysWithValues: MonitorKind.allCases
                    .filter(PanelHistoryChartStyle.supports)
                    .map { ($0.rawValue, PanelHistoryChartStyle.line.rawValue) })
                defaults.set(styles, forKey: Keys.panelChartStyles)
            }
            defaults.set(true, forKey: Keys.panelChartStylesMigrated)
        }

        let themeRawValue = defaults.string(forKey: Keys.themePreference) ?? AppThemePreference.system.rawValue
        themePreference = AppThemePreference(rawValue: themeRawValue) ?? .system

        let languageRawValue = defaults.string(forKey: Keys.languagePreference) ?? AppLanguagePreference.system.rawValue
        languagePreference = AppLanguagePreference(rawValue: languageRawValue) ?? .system

        let colorSchemeRawValue = defaults.string(forKey: Keys.colorSchemePreference) ?? MonitorColorSchemePreference.vibrant.rawValue
        colorSchemePreference = MonitorColorSchemePreference(rawValue: colorSchemeRawValue) ?? .vibrant
        liquidGlassEnabled = defaults.bool(forKey: Keys.liquidGlassEnabled)

        ringSource = .combined

        let menuBarDisplayModeRawValue = defaults.string(forKey: Keys.menuBarDisplayMode) ?? MenuBarDisplayMode.ring.rawValue
        menuBarDisplayMode = MenuBarDisplayMode(rawValue: menuBarDisplayModeRawValue) ?? .ring
        // 旧键仅存「图标/文字」两态前缀样式,其历史存储值作为迁移兜底,避免升级后静默重置为默认值。
        let legacyPrefixStyleRawValue = defaults.string(forKey: Keys.legacyMenuBarMetricPrefixStyle)
        let layoutStyleRawValue = defaults.string(forKey: Keys.menuBarMetricLayoutStyle) ?? legacyPrefixStyleRawValue ?? MenuBarMetricLayoutStyle.icon.rawValue
        menuBarMetricLayoutStyle = MenuBarMetricLayoutStyle(rawValue: layoutStyleRawValue) ?? .icon
        menuBarMetricKinds = MonitorSettings.validatedMenuBarMetrics(
            defaults.array(forKey: Keys.menuBarMetricKinds) as? [String]
        )

        // 默认值分渠道:Direct 的控制区是 Beta 选择性能力,默认关;
        // App Store 的信息行默认展示。两渠道 Bundle ID 不同,UserDefaults 独立。
        #if DISPLAY_CONTROL
        displayModuleVisible = defaults.object(forKey: Keys.displayModuleVisible) as? Bool ?? false
        #else
        displayModuleVisible = defaults.object(forKey: Keys.displayModuleVisible) as? Bool ?? true
        #endif
        displayControlMenuBarEnabled = defaults.bool(forKey: Keys.displayControlMenuBarEnabled)
        displayControlsExpandedByDefault = defaults.object(forKey: Keys.displayControlsExpandedByDefault) as? Bool ?? false
        displayBrightnessControlEnabled = defaults.object(forKey: Keys.displayBrightnessControlEnabled) as? Bool ?? true
        displayVolumeControlEnabled = defaults.object(forKey: Keys.displayVolumeControlEnabled) as? Bool ?? true
        displayContrastControlEnabled = defaults.object(forKey: Keys.displayContrastControlEnabled) as? Bool ?? false
        showMemoryProcesses = defaults.object(forKey: Keys.showMemoryProcesses) as? Bool ?? true
        memoryShowSystemProcesses = defaults.object(forKey: Keys.memoryShowSystemProcesses) as? Bool ?? true
        let memoryPrimaryMetricRawValue = defaults.string(forKey: Keys.memoryPrimaryMetric) ?? MemoryPrimaryMetricPreference.pressure.rawValue
        memoryPrimaryMetric = MemoryPrimaryMetricPreference(rawValue: memoryPrimaryMetricRawValue) ?? .pressure
        for (rawKind, value) in defaults.dictionary(forKey: Keys.panelChartStyles) ?? [:] {
            guard let kind = MonitorKind(rawValue: rawKind), PanelHistoryChartStyle.supports(kind),
                  let rawStyle = value as? String, let style = PanelHistoryChartStyle(rawValue: rawStyle) else { continue }
            panelChartStyles[kind] = style
        }
        showCPUProcesses = defaults.object(forKey: Keys.showCPUProcesses) as? Bool ?? true
        cpuShowSystemProcesses = defaults.object(forKey: Keys.cpuShowSystemProcesses) as? Bool ?? true
        showGPUProcesses = defaults.object(forKey: Keys.showGPUProcesses) as? Bool ?? true
        gpuShowSystemProcesses = defaults.object(forKey: Keys.gpuShowSystemProcesses) as? Bool ?? true
        showDiskProcesses = defaults.object(forKey: Keys.showDiskProcesses) as? Bool ?? true
        diskShowSystemProcesses = defaults.object(forKey: Keys.diskShowSystemProcesses) as? Bool ?? true
        showNetworkProcesses = defaults.object(forKey: Keys.showNetworkProcesses) as? Bool ?? true
        networkShowSystemProcesses = defaults.object(forKey: Keys.networkShowSystemProcesses) as? Bool ?? true
        statisticsEnabled = defaults.object(forKey: Keys.statisticsEnabled) as? Bool ?? true
        alertNotificationsEnabled = defaults.object(forKey: Keys.alertNotificationsEnabled) as? Bool ?? false
        alertMemoryPressureEnabled = defaults.object(forKey: Keys.alertMemoryPressureEnabled) as? Bool ?? true
        alertThermalPressureEnabled = defaults.object(forKey: Keys.alertThermalPressureEnabled) as? Bool ?? true
        alertHighLoadAppEnabled = defaults.object(forKey: Keys.alertHighLoadAppEnabled) as? Bool ?? true
        if let rawIgnoredApps = defaults.data(forKey: Keys.alertIgnoredApps),
           let decodedIgnoredApps = try? JSONDecoder().decode([AlertIgnoredApp].self, from: rawIgnoredApps) {
            alertIgnoredApps = decodedIgnoredApps
        }
        quickToolsVisible = defaults.object(forKey: Keys.quickToolsVisible) as? Bool ?? true
        let storedAutoUnlock = defaults.object(forKey: Keys.keyboardLockAutoUnlockMinutes) as? Int
        keyboardLockAutoUnlockMinutes = KeyboardLockController.autoUnlockMinuteOptions.contains(storedAutoUnlock ?? -1)
            ? storedAutoUnlock!
            : KeyboardLockController.defaultAutoUnlockMinutes
        keyboardLockBlocksExternal = defaults.object(forKey: Keys.keyboardLockBlocksExternal) as? Bool ?? false
        if let storedTools = defaults.array(forKey: Keys.visibleQuickTools) as? [String] {
            var stored = Set(storedTools.compactMap { key in
                QuickToolKind.allCases.first { $0.storageKey == key }
            })
            // 一次性迁移:存量老配置补齐键盘锁定(此前 App Store 渠道未默认开启/遗漏登记)。
            if !defaults.bool(forKey: Keys.keyboardLockVisibilityMigrated) {
                stored.insert(.keyboardLock)
                defaults.set(stored.map(\.storageKey), forKey: Keys.visibleQuickTools)
                defaults.set(true, forKey: Keys.keyboardLockVisibilityMigrated)
            }
            // 剥离 Game HUD: 存量中若有 "gameHUD"，已在 compactMap 中剔除，在此回写持久化
            if storedTools.contains("gameHUD") {
                defaults.set(stored.map(\.storageKey), forKey: Keys.visibleQuickTools)
            }
            visibleQuickTools = stored
        } else {
            visibleQuickTools = Set(QuickToolKind.allCases)
        }

        pinnedPanelOriginX = defaults.object(forKey: Keys.pinnedPanelOriginX) as? Double
        pinnedPanelOriginY = defaults.object(forKey: Keys.pinnedPanelOriginY) as? Double
        mediaKeyBrightnessEnabled = defaults.object(forKey: Keys.mediaKeyBrightnessEnabled) as? Bool ?? false
        mediaKeyVolumeEnabled = defaults.object(forKey: Keys.mediaKeyVolumeEnabled) as? Bool ?? false

        if let storedKinds = defaults.array(forKey: Keys.visibleKinds) as? [String] {
            var kinds = storedKinds.compactMap(MonitorKind.init(rawValue:))
            // 一次性迁移:老用户的已存储列表是风扇可开关之前写入的,不含 fan;
            // 不补会被当成「用户已隐藏」,升级后风扇行凭空消失。
            // 补上后立即回写存储——迁移标记只挡一次,不回写的话下次启动
            // 会按旧列表(无 fan)加载,风扇行再次消失。
            if !defaults.bool(forKey: Keys.fanVisibilityMigrated) {
                if !kinds.contains(.fan) {
                    kinds.append(.fan)
                    defaults.set(kinds.map(\.rawValue), forKey: Keys.visibleKinds)
                }
                defaults.set(true, forKey: Keys.fanVisibilityMigrated)
            }
            if !defaults.bool(forKey: Keys.bluetoothVisibilityMigrated) {
                if !kinds.contains(.bluetooth) {
                    kinds.append(.bluetooth)
                    defaults.set(kinds.map(\.rawValue), forKey: Keys.visibleKinds)
                }
                defaults.set(true, forKey: Keys.bluetoothVisibilityMigrated)
            }
            // 蓝牙改为**默认关闭**,存量按新默认移除一次。
            //
            // 取舍:无法区分「上一次迁移自动补上的」与「用户后来手动打开的」——两者
            // 在存量里长得一样,所以手动开过蓝牙的人也会被这次迁移关掉一次。接受这点
            // 误伤,换取「默认关闭」对新老用户一致;之后再开走正常读写,不会被本迁移覆盖。
            if !defaults.bool(forKey: Keys.bluetoothDefaultOffMigrated) {
                kinds.removeAll { $0 == .bluetooth }
                defaults.set(kinds.map(\.rawValue), forKey: Keys.visibleKinds)
                defaults.set(true, forKey: Keys.bluetoothDefaultOffMigrated)
            }
            visibleKinds = Set(kinds)
        } else {
            visibleKinds = Set(MonitorKind.defaultVisibleCases)
        }

        if let storedExpanded = defaults.array(forKey: Keys.defaultExpandedKinds) as? [String] {
            defaultExpandedKinds = Set(storedExpanded.compactMap(MonitorKind.init(rawValue:)))
        }

        var loadedMetrics: [MonitorKind: Set<String>] = [:]
        for kind in MonitorKind.allCases {
            let key = Keys.enabledMetricsPrefix + kind.rawValue
            if let stored = defaults.array(forKey: key) as? [String] {
                let migrated = migrateMetrics(stored, for: kind)
                loadedMetrics[kind] = Set(migrated)
                if kind == .cpu, migrated.contains(CPUUsageGroup.id), Set(stored) != Set(migrated) {
                    defaults.set(migrated, forKey: key)
                }
            }
        }
        // 一次性迁移:migrateMetrics 对存量只做交集,后来新增的默认开指标
        // (热压力/P-E 核/压缩内存/SMART/Wi-Fi 系列等)不在旧存量里,升级后
        // 会被当成「用户已关」。这里把各模块默认开的指标并回存量并立即回写;
        // 之后用户的手动开关走正常读写,不再被本迁移覆盖。
        if !defaults.bool(forKey: Keys.metricsDefaultOnMigrated) {
            for kind in MonitorKind.allCases where loadedMetrics[kind] != nil {
                // 用户明确关闭全部指标(存储为空数组)的模块是合法全关状态,
                // 不被默认补齐迁移复活。
                let stored = defaults.array(forKey: Keys.enabledMetricsPrefix + kind.rawValue) as? [String] ?? []
                guard !stored.isEmpty else { continue }
                var merged = loadedMetrics[kind] ?? []
                var defaultsForKind = defaultMetricIds(for: kind)
                // 三项原本均关闭时，默认补齐迁移也不能重新打开时间分布。
                if kind == .cpu { defaultsForKind.remove(CPUUsageGroup.id) }
                merged.formUnion(defaultsForKind)
                if merged != loadedMetrics[kind] {
                    loadedMetrics[kind] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + kind.rawValue)
                }
            }
            defaults.set(true, forKey: Keys.metricsDefaultOnMigrated)
        }
        // 一次性迁移:电池模块新增的电压/电流/容量三项默认开指标不在存量
        // 列表里,升级后会被当成「用户已关」。只把这三项并入电池存量并回写,
        // 不重跑全量并回,避免复活用户手动关过的其他指标。
        if !defaults.bool(forKey: Keys.batteryElectricalMetricsMigrated) {
            if var merged = loadedMetrics[.battery], !merged.isEmpty {
                merged.formUnion(["voltage", "current", "capacity"])
                if merged != loadedMetrics[.battery] {
                    loadedMetrics[.battery] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + MonitorKind.battery.rawValue)
                }
            }
            defaults.set(true, forKey: Keys.batteryElectricalMetricsMigrated)
        }
        // 一次性迁移:CPU 模块新增进程数默认开指标,给存量用户的 CPU 指标
        // 列表补上该项,语义同 batteryElectricalMetricsMigrated。
        if !defaults.bool(forKey: Keys.cpuProcessCountMigrated) {
            if var merged = loadedMetrics[.cpu], !merged.isEmpty {
                merged.formUnion(["process-count"])
                if merged != loadedMetrics[.cpu] {
                    loadedMetrics[.cpu] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + MonitorKind.cpu.rawValue)
                }
            }
            defaults.set(true, forKey: Keys.cpuProcessCountMigrated)
        }
        // 一次性迁移:电池模块新增电芯平衡默认开指标,给存量用户的电池指标
        // 列表补上该项,语义同 batteryElectricalMetricsMigrated。
        if !defaults.bool(forKey: Keys.batteryCellBalanceMigrated) {
            if var merged = loadedMetrics[.battery], !merged.isEmpty {
                merged.formUnion(["cell-balance"])
                if merged != loadedMetrics[.battery] {
                    loadedMetrics[.battery] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + MonitorKind.battery.rawValue)
                }
            }
            defaults.set(true, forKey: Keys.batteryCellBalanceMigrated)
        }
        #if DIRECT_DISTRIBUTION
        // Direct 版新增 IOReport 分项功耗时，只并入非空的电池存量；用户明确
        // 全关的集合保持为空，且不复活此前手动关闭的其他指标。
        if !defaults.bool(forKey: Keys.batteryComponentPowerMetricsMigrated) {
            if var merged = loadedMetrics[.battery], !merged.isEmpty {
                merged.formUnion(["power", "display-power", "gpu-power"])
                if merged != loadedMetrics[.battery] {
                    loadedMetrics[.battery] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + MonitorKind.battery.rawValue)
                }
            }
            defaults.set(true, forKey: Keys.batteryComponentPowerMetricsMigrated)
        }
        // Direct 版重新引入 CPU 功耗并新增 ANE 功耗（Energy Model 的 CPU Energy 与
        // ANE* 通道）：CPU 一项旧版曾按「读不到真值」废弃并做过一次静默清理，故用
        // 独立标记再补一次。语义同上：只并入非空存量，已全关的集合保持为空。
        if !defaults.bool(forKey: Keys.batteryEnergyRailsMigrated) {
            if var merged = loadedMetrics[.battery], !merged.isEmpty {
                merged.formUnion(["cpu-power", "ane-power"])
                if merged != loadedMetrics[.battery] {
                    loadedMetrics[.battery] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + MonitorKind.battery.rawValue)
                }
            }
            defaults.set(true, forKey: Keys.batteryEnergyRailsMigrated)
        }
        if !defaults.bool(forKey: Keys.memoryBandwidthMigrated) {
            if var merged = loadedMetrics[.memory], !merged.isEmpty {
                merged.insert("memory-bandwidth")
                if merged != loadedMetrics[.memory] {
                    loadedMetrics[.memory] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + MonitorKind.memory.rawValue)
                }
            }
            defaults.set(true, forKey: "settings.memoryBandwidthMigrated")
        }
        // Direct 版新增 GPU 时钟态/限频/功耗上限三项默认开指标,给非空的 GPU
        // 存量补齐一次,语义同 memoryBandwidthMigrated:不动全关状态,也不复活
        // 用户手动关过的其他指标。
        if !defaults.bool(forKey: Keys.gpuClockStateMetricsMigrated) {
            if var merged = loadedMetrics[.gpu], !merged.isEmpty {
                merged.formUnion(["clock-state", "throttle", "power-cap"])
                if merged != loadedMetrics[.gpu] {
                    loadedMetrics[.gpu] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + MonitorKind.gpu.rawValue)
                }
            }
            defaults.set(true, forKey: Keys.gpuClockStateMetricsMigrated)
        }
        #endif
        // 一次性迁移:功率流图从独立开关内化为分页可勾选项(双渠道),给
        // 存量用户的电池指标列表补上该项;尊重用户历史关闭偏好(若旧开关显式为 false 则不补)。
        if !defaults.bool(forKey: Keys.batteryPowerFlowMigrated) {
            if var merged = loadedMetrics[.battery], !merged.isEmpty {
                let previouslyEnabled = defaults.object(forKey: Keys.legacyBatteryShowPowerFlow) as? Bool ?? true
                if previouslyEnabled {
                    merged.insert("power-flow")
                } else {
                    merged.remove("power-flow")
                }
                if merged != loadedMetrics[.battery] {
                    loadedMetrics[.battery] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + MonitorKind.battery.rawValue)
                }
            }
            defaults.set(true, forKey: Keys.batteryPowerFlowMigrated)
        }
        // 一次性迁移:GPU 模块新增整机占用默认开指标,给非空的 GPU 存量补齐一次,
        // 不动全关状态,也不复活用户手动关过的其他指标。
        if !defaults.bool(forKey: Keys.gpuUsageMetricMigrated) {
            if var merged = loadedMetrics[.gpu], !merged.isEmpty {
                merged.insert("usage")
                if merged != loadedMetrics[.gpu] {
                    loadedMetrics[.gpu] = merged
                    defaults.set(Array(merged), forKey: Keys.enabledMetricsPrefix + MonitorKind.gpu.rawValue)
                }
            }
            defaults.set(true, forKey: Keys.gpuUsageMetricMigrated)
        }
        enabledMetrics = loadedMetrics
        panelOrders = (defaults.dictionary(forKey: Keys.panelOrders) ?? [:]).compactMapValues { $0 as? [String] }
        let cpuScope = PanelOrderScope.metrics(.cpu).storageKey
        if let order = panelOrders[cpuScope] {
            let migrated = CPUUsageGroup.migratedOrder(order)
            if migrated != order {
                panelOrders[cpuScope] = migrated
                defaults.set(panelOrders, forKey: Keys.panelOrders)
            }
        }

        #if DIRECT_DISTRIBUTION
        // 一次性迁移:GPU 频率档调整为紧随 GPU 占用之后,调整已有顺序并将两项排在开头
        if !defaults.bool(forKey: Keys.gpuClockStateOrderMigrated) {
            let gpuScopeKey = PanelOrderScope.metrics(.gpu).storageKey
            if var gpuOrder = panelOrders[gpuScopeKey] {
                gpuOrder.removeAll { $0 == "clock-state" }
                if let usageIndex = gpuOrder.firstIndex(of: "usage") {
                    gpuOrder.insert("clock-state", at: usageIndex + 1)
                } else {
                    gpuOrder.insert("usage", at: 0)
                    gpuOrder.insert("clock-state", at: 1)
                }
                panelOrders[gpuScopeKey] = gpuOrder
                defaults.set(panelOrders, forKey: Keys.panelOrders)
            }
            defaults.set(true, forKey: Keys.gpuClockStateOrderMigrated)
        }
        #endif

        #if DIRECT_DISTRIBUTION
        gameHUDMasterEnabled = GameHUDSettingsMigration.resolveMasterEnabled(
            defaults: defaults,
            existingInstallBeforeMigration: hadExistingSettingsBeforeMigration
        )
        if let storedMetrics = defaults.array(forKey: Keys.gameHUDEnabledMetrics) as? [String] {
            var restored = Set(storedMetrics.compactMap { GameHUDMetricID(rawValue: $0) })
            if !defaults.bool(forKey: Keys.gameHUDFPSMigrated) {
                if !storedMetrics.contains(GameHUDMetricID.fps.rawValue) && !storedMetrics.contains(GameHUDMetricID.onePercentLow.rawValue) {
                    restored.insert(.fps)
                    restored.insert(.averageFPS)
                    restored.insert(.onePercentLow)
                }
                defaults.set(true, forKey: Keys.gameHUDFPSMigrated)
            }
            let isV2Migrated = defaults.bool(forKey: Keys.gameHUDNewMetricsV2Migrated) || defaults.bool(forKey: "gameHUDNewMetricsV2Migrated")
            if !isV2Migrated {
                if restored.contains(.fps) && !restored.contains(.averageFPS) {
                    restored.insert(.averageFPS)
                }
                restored.insert(.frameTime)
                restored.insert(.gpuPower)
                restored.insert(.cpuPower)
                restored.insert(.fanSpeed)
                defaults.set(true, forKey: Keys.gameHUDNewMetricsV2Migrated)
                defaults.set(Array(restored).map(\.rawValue), forKey: Keys.gameHUDEnabledMetrics)
            }
            if !defaults.bool(forKey: Keys.gameHUDMemoryPressureMigrated) {
                restored.insert(.memoryPressure)
                defaults.set(restored.map(\.rawValue), forKey: Keys.gameHUDEnabledMetrics)
                defaults.set(true, forKey: Keys.gameHUDMemoryPressureMigrated)
            }
            gameHUDEnabledMetricIDs = restored
        } else {
            gameHUDEnabledMetricIDs = GameHUDMetricCatalog.defaultEnabledIDs()
            defaults.set(true, forKey: Keys.gameHUDFPSMigrated)
            defaults.set(true, forKey: Keys.gameHUDNewMetricsV2Migrated)
            defaults.set(true, forKey: Keys.gameHUDMemoryPressureMigrated)
        }
        // 渠道不可读项不残留:目录跨渠道能力不同,存储里可能带着上一渠道
        // (换装/迁移)写下的不可读 ID,读取时按当前目录过滤。
        gameHUDEnabledMetricIDs = GameHUDMetricCatalog.readableIDs(from: gameHUDEnabledMetricIDs)
        // 统一登记:优先读取新版数据;首次升级从旧 custom/excluded 迁移。
        gameHUDRegistry = GameHUDRegistryStore.load(defaults: defaults)
        gameHUDCardTransparency = GameHUDBackgroundAppearance.storedTransparency(
            defaults.object(forKey: Keys.gameHUDBackgroundTransparencyCard) as? Double,
            for: .card
        )
        gameHUDTopStripTransparency = GameHUDBackgroundAppearance.storedTransparency(
            defaults.object(forKey: Keys.gameHUDBackgroundTransparencyTopStrip) as? Double,
            for: .topStrip
        )
        gameHUDSidePreference = GameHUDSide(fromStored: defaults.string(forKey: Keys.gameHUDSide) ?? "")
        gameHUDPresentationStyle = GameHUDPresentationStyle(fromStored: defaults.string(forKey: Keys.gameHUDPresentationStyle) ?? "")
        #endif

        launchAtLogin = loginItemStatus() == .enabled
        launchAtLoginNeedsApproval = loginItemStatus() == .requiresApproval

        setupBindings()
    }

    func isVisible(_ kind: MonitorKind) -> Bool {
        visibleKinds.contains(kind)
    }

    var enabledAlertCategoryCount: Int {
        [alertMemoryPressureEnabled, alertThermalPressureEnabled, alertHighLoadAppEnabled].filter { $0 }.count
    }

    func addIgnoredAlertApp(_ app: AlertIgnoredApp) {
        let duplicate = alertIgnoredApps.contains { existing in
            if existing.id == app.id { return true }
            if let existingBundle = existing.bundleIdentifier, !existingBundle.isEmpty,
               let newBundle = app.bundleIdentifier, !newBundle.isEmpty {
                return existingBundle == newBundle
            }
            return existing.matches(appKey: app.id, name: app.displayName)
        }
        guard !duplicate else { return }
        alertIgnoredApps.append(app)
    }

    func removeIgnoredAlertApp(id: String) {
        alertIgnoredApps.removeAll { $0.id == id }
    }

    func isAlertAppIgnored(appKey: String, name: String) -> Bool {
        alertIgnoredApps.contains { $0.matches(appKey: appKey, name: name) }
    }

    func setVisible(_ isVisible: Bool, for kind: MonitorKind) {
        if isVisible {
            visibleKinds.insert(kind)
        } else {
            visibleKinds.remove(kind)
        }
    }

    func isQuickToolVisible(_ kind: QuickToolKind) -> Bool {
        visibleQuickTools.contains(kind)
    }

    func setQuickToolVisible(_ isVisible: Bool, for kind: QuickToolKind) {
        if isVisible {
            visibleQuickTools.insert(kind)
        } else {
            visibleQuickTools.remove(kind)
            // 全部工具隐藏时「在面板中显示」自动关闭:留一个只有空浮层的
            // 工具入口没有意义,联动避免出现「按钮在、点开无内容」的状态。
            if visibleQuickTools.isEmpty {
                quickToolsVisible = false
            }
        }
    }

    func isExpandedByDefault(_ kind: MonitorKind) -> Bool {
        defaultExpandedKinds.contains(kind)
    }

    func setExpandedByDefault(_ isOn: Bool, for kind: MonitorKind) {
        if isOn {
            defaultExpandedKinds.insert(kind)
        } else {
            defaultExpandedKinds.remove(kind)
        }
    }

    func isMetricEnabled(_ id: String, for kind: MonitorKind) -> Bool {
        let id = kind == .cpu ? CPUUsageGroup.settingID(for: id) : id
        if let stored = enabledMetrics[kind] {
            return stored.contains(id)
        }
        return kind.availableMetrics.first(where: { $0.id == id })?.isDefault ?? false
    }

    func canEnableMetric(_ id: String, for kind: MonitorKind) -> Bool {
        return true
    }

    func setMetric(_ id: String, enabled: Bool, for kind: MonitorKind) {
        // 封存中的功率流只展示、不改写，避免置灰行上的点击把原勾选清掉。
        if kind == .battery, id == "power-flow", PowerFlowArchive.isShelved { return }
        let id = kind == .cpu ? CPUUsageGroup.settingID(for: id) : id
        var current = enabledMetrics[kind] ?? defaultMetricIds(for: kind)
        if enabled {
            current.insert(id)
        } else {
            current.remove(id)
        }
        enabledMetrics[kind] = current
    }

    func resetMetrics(for kind: MonitorKind) {
        enabledMetrics[kind] = defaultMetricIds(for: kind)
        setPanelChartStyle(.bars, for: kind)
    }

    func panelChartStyle(for kind: MonitorKind) -> PanelHistoryChartStyle {
        panelChartStyles[kind] ?? .bars
    }

    func setPanelChartStyle(_ style: PanelHistoryChartStyle, for kind: MonitorKind) {
        guard PanelHistoryChartStyle.supports(kind), panelChartStyle(for: kind) != style else { return }
        if style == .bars {
            panelChartStyles.removeValue(forKey: kind)
        } else {
            panelChartStyles[kind] = style
        }
    }

    #if DIRECT_DISTRIBUTION
    // MARK: - Game HUD 设置写入

    /// 勾选/取消一个 HUD 硬件指标。
    func setGameHUDMetric(_ id: GameHUDMetricID, enabled: Bool) {
        var current = gameHUDEnabledMetricIDs
        if enabled {
            current.insert(id)
        } else {
            current.remove(id)
        }
        gameHUDEnabledMetricIDs = current
    }

    /// 合并扫描结果:所有有效自动识别结果直接获得资格,不设确认门槛。
    /// 扫描缺席不会删除记录,黑名单永远不被合并覆盖。
    func mergeGameHUDScan(_ games: [GameHUDDiscoveredGame]) {
        mergeGameHUDScannedApps(games.map {
            GameHUDScannedApp(
                bundleID: $0.bundleID,
                name: $0.name,
                applicationPath: $0.applicationURL?.path,
                source: $0.source.recognitionSource
            )
        })
    }

    /// 扫描输入的独立入口(设置页/验收夹具共用同一条合并通路)。
    func mergeGameHUDScannedApps(_ apps: [GameHUDScannedApp]) {
        var registry = gameHUDRegistry
        guard registry.merge(scannedApps: apps) else { return }
        gameHUDRegistry = registry
    }

    /// 前台激活的即时登记:只有拿到类别证据时才调用,先登记再发布显示资格。
    @discardableResult
    func registerGameHUDRecognizedApp(
        bundleID: String,
        name: String,
        applicationPath: String?,
        source: GameHUDRecognitionSource
    ) -> Bool {
        guard !bundleID.isEmpty else { return false }
        var registry = gameHUDRegistry
        let changed = registry.merge(scannedApps: [
            GameHUDScannedApp(
                bundleID: bundleID,
                name: name,
                applicationPath: applicationPath,
                source: source
            ),
        ])
        if changed {
            gameHUDRegistry = registry
        }
        return changed
    }

    /// 添加应用:建立/更新同一条手动登记;已在黑名单的应用会被移出排除。
    @discardableResult
    func addGameHUDManualApp(
        bundleID: String,
        name: String,
        applicationPath: String?,
        origin: GameHUDManualOrigin = .userAdded
    ) -> GameHUDRegistryChange {
        var registry = gameHUDRegistry
        let change = registry.addManually(
            bundleID: bundleID,
            name: name,
            applicationPath: applicationPath,
            origin: origin
        )
        gameHUDRegistry = registry
        return change
    }

    /// 排除应用:来源/手动意图保留,写入黑名单后立即影响显示资格。
    @discardableResult
    func excludeGameHUDGame(
        bundleID: String,
        name: String,
        applicationPath: String?
    ) -> GameHUDRegistryChange {
        var registry = gameHUDRegistry
        let change = registry.exclude(
            bundleID: bundleID,
            name: name,
            applicationPath: applicationPath
        )
        gameHUDRegistry = registry
        return change
    }

    /// 移出排除:只解除黑名单,按保留的来源恢复正常资格。
    @discardableResult
    func removeGameHUDExcludedGame(_ bundleID: String) -> GameHUDRegistryChange? {
        var registry = gameHUDRegistry
        guard let change = registry.removeExclusion(bundleID: bundleID) else { return nil }
        gameHUDRegistry = registry
        return change
    }

    // MARK: - Game HUD 背景透明度

    func gameHUDBackgroundTransparency(for style: GameHUDPresentationStyle) -> Double {
        switch style {
        case .card: gameHUDCardTransparency
        case .topStrip: gameHUDTopStripTransparency
        }
    }

    /// 透明度只保存当前样式的值,夹取到 0...1;非法值回退该样式默认。
    func setGameHUDBackgroundTransparency(_ value: Double, for style: GameHUDPresentationStyle) {
        let normalized = GameHUDBackgroundAppearance.normalized(value, for: style)
        switch style {
        case .card:
            guard normalized != gameHUDCardTransparency else { return }
            gameHUDCardTransparency = normalized
        case .topStrip:
            guard normalized != gameHUDTopStripTransparency else { return }
            gameHUDTopStripTransparency = normalized
        }
    }

    /// 恢复默认只作用于当前样式,不连带修改另一样式。
    func resetGameHUDBackgroundTransparency(for style: GameHUDPresentationStyle) {
        setGameHUDBackgroundTransparency(
            GameHUDBackgroundAppearance.defaultTransparency(for: style),
            for: style
        )
    }

    #if DEBUG
    /// 原生验收夹具专用:清空隔离偏好中的登记与透明度,不影响正式路径。
    /// 仅在 Debug 构建且显式设置 HAGIMI_GAMEHUD_VERIFY_CONFIG 时调用。
    func resetGameHUDStateForVerification() {
        gameHUDRegistry = GameHUDAppRegistry()
        gameHUDCardTransparency = GameHUDBackgroundAppearance.defaultTransparency(for: .card)
        gameHUDTopStripTransparency = GameHUDBackgroundAppearance.defaultTransparency(for: .topStrip)
    }
    #endif
    #endif

    func panelOrder(for scope: PanelOrderScope) -> [String] {
        PanelOrderList.reconciled(
            panelOrders[scope.storageKey],
            defaults: PanelOrderCatalog.defaultIDs(for: scope)
        )
    }

    func orderedPanelIDs(for scope: PanelOrderScope, available: [String]) -> [String] {
        PanelOrderList.visible(panelOrder(for: scope), available: available)
    }

    @discardableResult
    func movePanelItem(_ id: String, in scope: PanelOrderScope, before target: String?, visible: [String]) -> Bool {
        let order = panelOrder(for: scope)
        guard let moved = PanelOrderList.moved(order, id: id, before: target, visible: visible) else {
            return false
        }
        panelOrders[scope.storageKey] = moved
        return true
    }

    func restoreDefaultMetricOrder(for kind: MonitorKind) {
        let keys = PanelOrderCatalog.scopes.filter { $0.moduleKind == kind }.map(\.storageKey)
        guard keys.contains(where: { panelOrders[$0] != nil }) else { return }
        var reset = panelOrders
        for key in keys { reset.removeValue(forKey: key) }
        panelOrders = reset
    }

    func hasCustomMetricOrder(for kind: MonitorKind) -> Bool {
        PanelOrderCatalog.scopes.contains {
            $0.moduleKind == kind && panelOrders[$0.storageKey] != nil
        }
    }

    func isMenuBarMetricSelected(_ kind: MenuBarMetricKind) -> Bool {
        menuBarMetricKinds.contains(kind)
    }

    func setMenuBarMetric(_ kind: MenuBarMetricKind, selected: Bool) {
        var current = menuBarMetricKinds
        if selected {
            guard !current.contains(kind) else { return }
            current.append(kind)
        } else {
            guard current.count > 1, current.contains(kind) else { return }
            current.removeAll { $0 == kind }
        }
        menuBarMetricKinds = current
    }

    func moveMenuBarMetric(_ kind: MenuBarMetricKind, direction: Int) {
        guard let index = menuBarMetricKinds.firstIndex(of: kind) else { return }
        let target = index + direction
        guard menuBarMetricKinds.indices.contains(target) else { return }
        menuBarMetricKinds.swapAt(index, target)
    }

    /// 应用 macOS 27 原生重排容器给出的目标位置。只在已选指标集合内移动,
    /// 不改变备选池顺序;批量 source 也按当前菜单栏顺序稳定处理。
    func reorderMenuBarMetrics(_ sources: [MenuBarMetricKind], before destination: MenuBarMetricKind?) {
        let moving = menuBarMetricKinds.filter { sources.contains($0) }
        guard !moving.isEmpty else { return }
        if let destination, moving.contains(destination) { return }

        var remaining = menuBarMetricKinds.filter { !sources.contains($0) }
        let insertionIndex: Int
        if let destination, let index = remaining.firstIndex(of: destination) {
            insertionIndex = index
        } else {
            insertionIndex = remaining.endIndex
        }
        remaining.insert(contentsOf: moving, at: insertionIndex)
        menuBarMetricKinds = remaining
    }

    /// 保存钉住面板窗口位置。
    func savePinnedPanelOrigin(_ origin: CGPoint) {
        pinnedPanelOriginX = origin.x
        pinnedPanelOriginY = origin.y
    }

    /// 读取钉住面板窗口位置,无历史值返回 nil。
    var pinnedPanelOrigin: CGPoint? {
        guard let x = pinnedPanelOriginX, let y = pinnedPanelOriginY else { return nil }
        return CGPoint(x: x, y: y)
    }

    private static func validatedMenuBarMetrics(_ rawValues: [String]?) -> [MenuBarMetricKind] {
        guard let rawValues else {
            return MenuBarMetricKind.defaultSelection
        }

        var result: [MenuBarMetricKind] = []
        for rawValue in rawValues {
            // 旧值里可能残留当前版本不可用的指标(如沙盒版的 CPU 温度);风扇指标
            // 保留(不按 hasFan 过滤),无风扇机迁到有风扇机时自动恢复。
            guard let kind = MenuBarMetricKind(rawValue: rawValue),
                  !result.contains(kind) else {
                continue
            }
            result.append(kind)
        }

        return result.isEmpty ? MenuBarMetricKind.defaultSelection : result
    }

    private func migrateMetrics(_ ids: [String], for kind: MonitorKind) -> [String] {
        // 旧 metric ID 为本地化名称(现为英文 key),映射需同时覆盖中文和英文旧 key,
        // 确保跨语言升级不丢失设置。
        let mapping: [String: String] = {
            switch kind {
            case .cpu:
                return [
                    // 中文旧 key
                    "系统": "system", "用户": "user", "闲置": "idle", "启动时间": "uptime", "温度": "temperature",
                    // 英文旧 key
                    "System": "system", "User": "user", "Idle": "idle", "Uptime": "uptime", "Temperature": "temperature",
                ]
            case .gpu:
                return [
                    "占用": "usage", "GPU占用": "usage", "GPU 占用": "usage", "频率档": "clock-state", "频率": "clock-state", "时钟态": "clock-state", "GPU内存": "gpu-memory", "已分配": "allocated", "渲染": "render", "分块": "tiler", "温度": "temperature",
                    "Usage": "usage", "GPU Usage": "usage", "Clock": "clock-state", "GPU Clock": "clock-state", "GPU Memory": "gpu-memory", "Allocated": "allocated", "Render": "render", "Tiler": "tiler", "Temperature": "temperature",
                ]
            case .memory:
                return [
                    "已用": "used", "压力": "pressure", "交换已用": "swap-used", "总量": "total",
                    "Used": "used", "Pressure": "pressure", "Swap Used": "swap-used", "Total": "total",
                ]
            case .storage:
                return [
                    "已用": "used", "可用": "free", "总量": "total",
                    "Used": "used", "Free": "free", "Total": "total",
                ]
            case .network:
                return [
                    "IP 地址": "ipv4", "上传": "upload", "下载": "download",
                    "IP Address": "ipv4", "Upload": "upload", "Download": "download",
                ]
            case .battery:
                return [
                    "充电功率": "charging-power", "健康度": "health", "循环数": "cycle-count", "温度": "temperature", "适配器": "adapter", "功耗": "power",
                    "整机功耗": "power", "屏幕功耗": "display-power", "CPU 功耗": "cpu-power", "GPU 功耗": "gpu-power", "ANE 功耗": "ane-power",
                    "Charging Power": "charging-power", "Health": "health", "Cycle Count": "cycle-count", "Temperature": "temperature", "Adapter": "adapter", "Power": "power",
                    "System Power": "power", "Display Power": "display-power", "CPU Power": "cpu-power", "GPU Power": "gpu-power", "ANE Power": "ane-power",
                ]
            case .fan:
                // 风扇行无子指标,展开区由 FanList 直接渲染;此处无需迁移映射。
                return [:]
            case .bluetooth:
                // 蓝牙行无子指标,展开区由 BluetoothDeviceList 直接渲染;此处无需迁移映射。
                return [:]
            }
        }()

        var result = Set<String>()
        for id in ids {
            let mapped = mapping[id] ?? id
            result.insert(kind == .cpu ? CPUUsageGroup.settingID(for: mapped) : mapped)
        }

        let availableIds = Set(kind.availableMetrics.map { $0.id })
        let filtered = result.intersection(availableIds)

        if filtered.isEmpty {
            // 用户主动关闭全部指标(存储为空数组)是合法持久态,保持为空;
            // 仅当存储非空但过滤后为空(历史失效指标)时才回退默认。
            guard !ids.isEmpty else { return [] }
            return Array(defaultMetricIds(for: kind))
        }

        return Array(filtered)
    }

    private func defaultMetricIds(for kind: MonitorKind) -> Set<String> {
        Set(kind.availableMetrics.filter { $0.isDefault }.map { $0.id })
    }

    private func setupBindings() {
        $languagePreference
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.rawValue, forKey: Keys.languagePreference)
                // 语言覆写与偏好同步写入;新进程重启后才生效,
                // 重启提示由设置页发起(见 GeneralSettingsView)。
                newValue.applyAppleLanguageOverride()
            }
            .store(in: &cancellables)

        $themePreference
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.rawValue, forKey: Keys.themePreference)
            }
            .store(in: &cancellables)

        $colorSchemePreference
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.rawValue, forKey: Keys.colorSchemePreference)
            }
            .store(in: &cancellables)

        $liquidGlassEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.liquidGlassEnabled)
            }
            .store(in: &cancellables)

        $ringSource
            .dropFirst()
            .sink { [weak self] _ in
                self?.persist(HaloRingSource.combined.rawValue, forKey: Keys.ringSource)
            }
            .store(in: &cancellables)

        $menuBarDisplayMode
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.rawValue, forKey: Keys.menuBarDisplayMode)
            }
            .store(in: &cancellables)

        $menuBarMetricKinds
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.map(\.rawValue), forKey: Keys.menuBarMetricKinds)
            }
            .store(in: &cancellables)

        $menuBarMetricLayoutStyle
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.rawValue, forKey: Keys.menuBarMetricLayoutStyle)
            }
            .store(in: &cancellables)

        $displayModuleVisible
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.displayModuleVisible)
            }
            .store(in: &cancellables)

        $displayControlMenuBarEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.displayControlMenuBarEnabled)
            }
            .store(in: &cancellables)

        $displayControlsExpandedByDefault
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.displayControlsExpandedByDefault)
            }
            .store(in: &cancellables)

        $displayBrightnessControlEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.displayBrightnessControlEnabled)
            }
            .store(in: &cancellables)

        $displayVolumeControlEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.displayVolumeControlEnabled)
            }
            .store(in: &cancellables)

        $displayContrastControlEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.displayContrastControlEnabled)
            }
            .store(in: &cancellables)

        $mediaKeyBrightnessEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.mediaKeyBrightnessEnabled)
            }
            .store(in: &cancellables)

        $mediaKeyVolumeEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.mediaKeyVolumeEnabled)
            }
            .store(in: &cancellables)

        $showMemoryProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.showMemoryProcesses)
            }
            .store(in: &cancellables)

        $memoryShowSystemProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.memoryShowSystemProcesses)
            }
            .store(in: &cancellables)

        $memoryPrimaryMetric
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.rawValue, forKey: Keys.memoryPrimaryMetric)
            }
            .store(in: &cancellables)

        $panelChartStyles
            .dropFirst()
            .sink { [weak self] styles in
                let stored = Dictionary(uniqueKeysWithValues: styles.map { ($0.key.rawValue, $0.value.rawValue) })
                self?.persist(stored, forKey: Keys.panelChartStyles)
            }
            .store(in: &cancellables)

        $showCPUProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.showCPUProcesses)
            }
            .store(in: &cancellables)

        $cpuShowSystemProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.cpuShowSystemProcesses)
            }
            .store(in: &cancellables)

        $showGPUProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.showGPUProcesses)
            }
            .store(in: &cancellables)

        $gpuShowSystemProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.gpuShowSystemProcesses)
            }
            .store(in: &cancellables)

        $showDiskProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.showDiskProcesses)
            }
            .store(in: &cancellables)

        $diskShowSystemProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.diskShowSystemProcesses)
            }
            .store(in: &cancellables)

        $showNetworkProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.showNetworkProcesses)
            }
            .store(in: &cancellables)

        $networkShowSystemProcesses
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.networkShowSystemProcesses)
            }
            .store(in: &cancellables)

        $statisticsEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.statisticsEnabled)
            }
            .store(in: &cancellables)

        $alertNotificationsEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.alertNotificationsEnabled)
            }
            .store(in: &cancellables)

        $alertMemoryPressureEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.alertMemoryPressureEnabled)
            }
            .store(in: &cancellables)

        $alertThermalPressureEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.alertThermalPressureEnabled)
            }
            .store(in: &cancellables)

        $alertHighLoadAppEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.alertHighLoadAppEnabled)
            }
            .store(in: &cancellables)

        $alertIgnoredApps
            .dropFirst()
            .sink { [weak self] newValue in
                guard let self, let data = try? JSONEncoder().encode(newValue) else { return }
                self.persist(data, forKey: Keys.alertIgnoredApps)
            }
            .store(in: &cancellables)

        $quickToolsVisible
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.quickToolsVisible)
            }
            .store(in: &cancellables)

        $keyboardLockAutoUnlockMinutes
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.keyboardLockAutoUnlockMinutes)
                Task { @MainActor in
                    QuickToolsStore.shared.setKeyboardLockAutoUnlockMinutes(newValue)
                }
            }
            .store(in: &cancellables)

        $keyboardLockBlocksExternal
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.keyboardLockBlocksExternal)
                Task { @MainActor in
                    QuickToolsStore.shared.setKeyboardLockScope(newValue ? .all : .internalOnly)
                }
            }
            .store(in: &cancellables)

        $visibleQuickTools
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.map(\.storageKey), forKey: Keys.visibleQuickTools)
            }
            .store(in: &cancellables)

        $visibleKinds
            .dropFirst()
            .sink { [weak self] newValue in
                let values = newValue.map(\.rawValue)
                self?.persist(values, forKey: Keys.visibleKinds)
            }
            .store(in: &cancellables)

        $defaultExpandedKinds
            .dropFirst()
            .sink { [weak self] newValue in
                let values = newValue.map(\.rawValue)
                self?.persist(values, forKey: Keys.defaultExpandedKinds)
            }
            .store(in: &cancellables)

        $enabledMetrics
            .dropFirst()
            .sink { [weak self] newValue in
                guard let self else { return }
                for (kind, ids) in newValue {
                    let key = Keys.enabledMetricsPrefix + kind.rawValue
                    self.persist(Array(ids), forKey: key)
                }
            }
            .store(in: &cancellables)

        $panelOrders
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.panelOrders)
            }
            .store(in: &cancellables)

        $pinnedPanelOriginX
            .dropFirst()
            .sink { [weak self] newValue in
                if let newValue {
                    self?.persist(newValue, forKey: Keys.pinnedPanelOriginX)
                } else {
                    self?.defaults.removeObject(forKey: Keys.pinnedPanelOriginX)
                }
            }
            .store(in: &cancellables)

        $pinnedPanelOriginY
            .dropFirst()
            .sink { [weak self] newValue in
                if let newValue {
                    self?.persist(newValue, forKey: Keys.pinnedPanelOriginY)
                } else {
                    self?.defaults.removeObject(forKey: Keys.pinnedPanelOriginY)
                }
            }
            .store(in: &cancellables)

        #if DIRECT_DISTRIBUTION
        $gameHUDMasterEnabled
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.gameHUDMasterEnabled)
            }
            .store(in: &cancellables)

        $gameHUDEnabledMetricIDs
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(Array(newValue).map(\.rawValue), forKey: Keys.gameHUDEnabledMetrics)
            }
            .store(in: &cancellables)

        $gameHUDRegistry
            .dropFirst()
            .sink { [weak self] registry in
                guard let self else { return }
                // 新格式是权威;同时输出旧 custom/excluded 供旧版回退读取。
                GameHUDRegistryStore.save(registry, defaults: self.defaults)
            }
            .store(in: &cancellables)

        $gameHUDCardTransparency
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.gameHUDBackgroundTransparencyCard)
            }
            .store(in: &cancellables)

        $gameHUDTopStripTransparency
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue, forKey: Keys.gameHUDBackgroundTransparencyTopStrip)
            }
            .store(in: &cancellables)

        $gameHUDSidePreference
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.rawValue, forKey: Keys.gameHUDSide)
            }
            .store(in: &cancellables)

        $gameHUDPresentationStyle
            .dropFirst()
            .sink { [weak self] newValue in
                self?.persist(newValue.rawValue, forKey: Keys.gameHUDPresentationStyle)
            }
            .store(in: &cancellables)

        #endif

    }

    private func persist<T>(_ value: T, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    private func persistLaunchAtLogin(_ newValue: Bool) {
        guard !isUpdatingLaunchAtLogin else { return }
        updateLaunchAtLogin(newValue)
    }

    private func updateLaunchAtLogin(_ newValue: Bool) {
        guard !isUpdatingLaunchAtLogin else { return }
        isUpdatingLaunchAtLogin = true
        defer { isUpdatingLaunchAtLogin = false }
        launchAtLoginError = nil
        do {
            let status = loginItemStatus()
            if newValue, status != .enabled, status != .requiresApproval {
                try setLoginItemEnabled(true)
            } else if !newValue, status == .enabled || status == .requiresApproval {
                try setLoginItemEnabled(false)
            }
        } catch {
            launchAtLoginError = String(localized: "settings.login-item.failed")
        }
        let status = loginItemStatus()
        launchAtLoginNeedsApproval = status == .requiresApproval
        launchAtLogin = status == .enabled
    }
}

private enum Keys {
    static let themePreference = "settings.themePreference"
    static let languagePreference = "settings.languagePreference"
    static let colorSchemePreference = "settings.colorSchemePreference"
    static let liquidGlassEnabled = "settings.liquidGlassEnabled"
    static let ringSource = "settings.ringSource"
    static let menuBarDisplayMode = "settings.menuBar.displayMode"
    static let menuBarMetricKinds = "settings.menuBar.metricKinds"
    static let menuBarMetricLayoutStyle = "settings.menuBar.metricLayoutStyle"
    /// 遗留键名:仅用于读取迁移,不写入。
    static let legacyMenuBarMetricPrefixStyle = "settings.menuBar.metricPrefixStyle"
    static let defaultExpandedKinds = "settings.panel.defaultExpandedKinds"
    static let displayModuleVisible = "settings.display.moduleVisible"
    static let displayControlMenuBarEnabled = "settings.display.menuBarEnabled"
    static let displayControlsExpandedByDefault = "settings.display.expandedByDefault"
    static let displayBrightnessControlEnabled = "settings.display.brightnessControlEnabled"
    static let displayVolumeControlEnabled = "settings.display.volumeControlEnabled"
    static let displayContrastControlEnabled = "settings.display.contrastControlEnabled"
    static let mediaKeyBrightnessEnabled = "settings.mediaKey.brightnessEnabled"
    static let mediaKeyVolumeEnabled = "settings.mediaKey.volumeEnabled"
    static let showMemoryProcesses = "settings.memory.showProcesses"
    static let memoryShowSystemProcesses = "settings.memory.showSystemProcesses"
    static let memoryPrimaryMetric = "settings.memory.primaryMetric"
    static let panelChartStyles = "settings.panel.chartStyles"
    static let panelChartStylesMigrated = "settings.panel.chartStylesMigrated"
    static let showCPUProcesses = "settings.cpu.showProcesses"
    static let cpuShowSystemProcesses = "settings.cpu.showSystemProcesses"
    static let showGPUProcesses = "settings.gpu.showProcesses"
    static let gpuShowSystemProcesses = "settings.gpu.showSystemProcesses"
    static let showDiskProcesses = "settings.disk.showProcesses"
    static let diskShowSystemProcesses = "settings.disk.showSystemProcesses"
    static let showNetworkProcesses = "settings.network.showProcesses"
    static let networkShowSystemProcesses = "settings.network.showSystemProcesses"
    static let statisticsEnabled = "settings.statistics.enabled"
    static let alertNotificationsEnabled = "settings.alerts.notificationsEnabled"
    static let alertMemoryPressureEnabled = "settings.alerts.memoryPressureEnabled"
    static let alertThermalPressureEnabled = "settings.alerts.thermalPressureEnabled"
    static let alertHighLoadAppEnabled = "settings.alerts.highLoadAppEnabled"
    static let alertIgnoredApps = "settings.alerts.ignoredApps"
    static let quickToolsVisible = "settings.quickTools.visible"
    /// 键盘锁定自动解锁时长的持久化键:与 QuickToolsStore 的启动恢复路径共用
    /// 同一常量,避免两处字面量漂移。
    static let keyboardLockAutoUnlockMinutes = QuickToolsStore.autoUnlockMinutesDefaultsKey
    static let keyboardLockBlocksExternal = QuickToolsStore.blocksExternalDefaultsKey
    static let visibleQuickTools = "settings.quickTools.visibleKinds"
    /// 一次性迁移标记:小工具新增工具 case 时,把新工具并回老用户的已启用集合
    /// (语义同 fanVisibilityMigrated:缺省会补,用户手动关过的不复活)。
    static let quickToolsMigrated = "settings.quickToolsMigrated"
    /// 一次性迁移标记:App Store 渠道引入键盘锁定,向存量设置补齐显示状态。
    static let keyboardLockVisibilityMigrated = "settings.quickTools.keyboardLockVisibilityMigrated"
    static let visibleKinds = "settings.visibleKinds"
    /// 一次性迁移标记:风扇模块从「硬件自动门控」升级为「用户可开关」时,
    /// 给老用户的已存储可见列表补上 fan(否则会被当作「用户已隐藏」)。
    static let fanVisibilityMigrated = "settings.fanVisibilityMigrated"
    /// 一次性迁移标记:蓝牙模块新增时,给老用户的已存储可见列表补上 bluetooth,
    /// 语义同 fanVisibilityMigrated。
    static let bluetoothVisibilityMigrated = "settings.bluetoothVisibilityMigrated"
    static let bluetoothDefaultOffMigrated = "settings.bluetoothDefaultOffMigrated"
    /// 一次性迁移标记:内存模块新增总线带宽默认开指标时,给存量用户的内存
    /// 指标列表补上该项(语义同 metricsDefaultOnMigrated,只限带宽一项)。
    static let memoryBandwidthMigrated = "settings.memoryBandwidthMigrated"
    static let metricsDefaultOnMigrated = "settings.metricsDefaultOnMigrated"
    /// 一次性迁移标记:电池模块新增电压/电流/容量默认开指标时,给存量用户
    /// 的电池指标列表补上这三项(语义同 metricsDefaultOnMigrated,但只限电池三项)。
    static let batteryElectricalMetricsMigrated = "settings.batteryElectricalMetricsMigrated"
    /// 一次性迁移标记:CPU 模块新增进程数默认开指标时,给存量用户的
    /// CPU 指标列表补上该项(语义同 batteryElectricalMetricsMigrated)。
    static let cpuProcessCountMigrated = "settings.cpuProcessCountMigrated"
    /// 一次性迁移标记:电池模块新增电芯平衡默认开指标时,给存量用户的
    /// 电池指标列表补上该项(语义同 batteryElectricalMetricsMigrated)。
    static let batteryCellBalanceMigrated = "settings.batteryCellBalanceMigrated"
    /// Direct 版新增整机/屏幕/GPU 功耗明细时，给非空的电池存量补齐一次。
    static let batteryComponentPowerMetricsMigrated = "settings.batteryComponentPowerMetricsMigrated"
    /// Direct 版重新引入 CPU 功耗并新增 ANE 功耗明细时，给非空的电池存量补齐一次。
    static let batteryEnergyRailsMigrated = "settings.batteryEnergyRailsMigrated"
    /// Direct 版新增 GPU 时钟态/限频/功耗上限时，给非空的 GPU 存量补齐一次。
    static let gpuClockStateMetricsMigrated = "settings.gpuClockStateMetricsMigrated"
    /// 一次性迁移标记:GPU 模块新增整机占用默认开指标时,给非空的 GPU 存量补齐一次。
    static let gpuUsageMetricMigrated = "settings.gpuUsageMetricMigrated"
    #if DIRECT_DISTRIBUTION
    /// 一次性迁移标记:GPU 频率档默认排序调整至 GPU 占用之后。
    static let gpuClockStateOrderMigrated = "settings.gpuClockStateOrderMigrated"
    #endif
    /// 一次性迁移标记:功率流图内化为分页可勾选项时,给非空的电池存量补齐一次(双渠道)。
    static let batteryPowerFlowMigrated = "settings.batteryPowerFlowMigrated"
    /// 存量键:功率流独立开关(旧版偏好迁移用)。
    static let legacyBatteryShowPowerFlow = "settings.battery.showPowerFlow"
    static let enabledMetricsPrefix = "settings.enabledMetrics."
    static let panelOrders = "settings.panel.orders"
    static let pinnedPanelOriginX = "settings.pinnedPanel.originX"
    static let pinnedPanelOriginY = "settings.pinnedPanel.originY"
    #if DIRECT_DISTRIBUTION
    // MARK: Game HUD
    static let gameHUDMasterEnabled = GameHUDPreferenceKeys.masterEnabled
    static let gameHUDMasterEnabledResolved = GameHUDPreferenceKeys.masterEnabledResolved
    static let gameHUDMasterEnabledDefaultOnMigrated = GameHUDPreferenceKeys.masterEnabledDefaultOnMigrated
    static let gameHUDEnabledMetrics = GameHUDPreferenceKeys.enabledMetrics
    /// 统一登记 JSON(权威数据)。
    static let gameHUDRegistryData = GameHUDPreferenceKeys.registryData
    /// 损坏新格式的原始载荷备份前缀(保留可恢复证据,不静默覆盖)。
    static let gameHUDRegistryCorruptBackupPrefix = GameHUDPreferenceKeys.registryCorruptBackupPrefix
    /// 旧版回退输出键;新版本只写不读(迁移时除外)。
    static let gameHUDCustomGames = GameHUDPreferenceKeys.customGames
    static let gameHUDExcludedGames = GameHUDPreferenceKeys.excludedGames
    static let gameHUDSide = GameHUDPreferenceKeys.side
    static let gameHUDPresentationStyle = GameHUDPreferenceKeys.presentationStyle
    static let gameHUDBackgroundTransparencyCard = GameHUDPreferenceKeys.backgroundTransparencyCard
    static let gameHUDBackgroundTransparencyTopStrip = GameHUDPreferenceKeys.backgroundTransparencyTopStrip
    static let gameHUDFPSMigrated = GameHUDPreferenceKeys.fpsMigrated
    static let gameHUDNewMetricsV2Migrated = GameHUDPreferenceKeys.newMetricsV2Migrated
    static let gameHUDMemoryPressureMigrated = GameHUDPreferenceKeys.memoryPressureMigrated
    #endif
}
