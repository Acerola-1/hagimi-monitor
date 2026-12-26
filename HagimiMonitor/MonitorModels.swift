import Foundation
import SwiftUI
import Combine
import OSLog
import IOKit.ps

nonisolated enum HaloRingSource: String, CaseIterable, Identifiable, Sendable {
    case combined
    case cpu
    case gpu
    case memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .combined: String(localized: "ring-source.combined")
        case .cpu: String(localized: "ring-source.cpu")
        case .gpu: String(localized: "ring-source.gpu")
        case .memory: String(localized: "ring-source.memory")
        }
    }
}

nonisolated enum MemoryPressureLevel: Int, Equatable, Sendable {
    case normal = 0
    case warning = 1
    case critical = 2
    case unknown = 3

    var identifier: String {
        switch self {
        case .normal:
            "normal"
        case .warning:
            "warning"
        case .critical:
            "critical"
        case .unknown:
            "--"
        }
    }
}

nonisolated enum MonitorSeverity: Sendable {
    case calm
    case warning
    case critical

    var title: String {
        switch self {
        case .calm:
            String(localized: "severity.calm")
        case .warning:
            String(localized: "severity.warning")
        case .critical:
            String(localized: "severity.critical")
        }
    }
}

/// 面板主行摘要数值/状态词的着色语义：常态保持中性，异常或离散健康词走严重度色。
nonisolated enum RowValueTone: Equatable, Sendable {
    case neutral
    case severity(MonitorSeverity)
}

nonisolated enum MonitorKind: String, CaseIterable, Identifiable, Sendable {
    case cpu
    case gpu
    /// 风扇:独立于 SystemMonitorSampler,数据由 FanSampler 注入,仅 fanAvailable 时存在。
    /// 可见性与其余模块一致走用户开关;无风扇机型由设置侧栏按 fanAvailable 隐藏入口。
    /// 声明顺序即设置侧栏顺序——放在 GPU 之后与面板侧 applyFanModule 的插入位
    /// (GPU 之后、内存之前)对齐,两处顺序共用这一个来源,不再各排各的。
    case fan
    case memory
    case storage
    case network
    case battery
    /// 蓝牙设备电量:独立于 SystemMonitorSampler,数据由 BluetoothBatterySampler 注入,
    /// 蓝牙开启时常驻(无连接设备时显示未连接状态)。声明在 battery 之后,面板中落在电源行与
    /// 显示器区之间;可见性与其余模块一致走用户开关。
    case bluetooth

    var id: String { rawValue }

    /// 用户可开关的模块全集(含风扇)。无风扇机型由 SettingsSidebar 按
    /// fanAvailable 过滤掉风扇入口,不出现无效开关。
    static let userVisibleCases: [MonitorKind] = allCases

    /// **默认可见**的模块。蓝牙默认关闭:设备电量属于「偶尔一看」的信息,
    /// 常驻一行反而占地方,用户在设置里需要时再打开。
    /// 无存量设置的新用户按这份集合初始化(见 MonitorSettings 的读取分支)。
    static let defaultVisibleCases: [MonitorKind] = allCases.filter { $0 != .bluetooth }

    /// SystemMonitorSampler 管线驱动的模块全集。风扇/蓝牙的输出是「设备列表」
    /// 而非「单模块值」,由各自独立采样器产出、MonitorStore 合成注入,不进采样
    /// 排期——排期会令无注册采样器的类目每秒空转报错。
    static let samplerBackedCases: [MonitorKind] = [.cpu, .gpu, .memory, .storage, .network, .battery]

    var title: String {
        switch self {
        case .cpu:
            String(localized: "kind.cpu")
        case .gpu:
            String(localized: "kind.gpu")
        case .memory:
            String(localized: "kind.memory")
        case .storage:
            String(localized: "kind.storage")
        case .network:
            String(localized: "kind.network")
        case .battery:
            String(localized: "kind.battery")
        case .fan:
            String(localized: "kind.fan")
        case .bluetooth:
            String(localized: "kind.bluetooth")
        }
    }

    var symbol: String {
        switch self {
        case .cpu:
            "cpu"
        case .gpu:
            "display"
        case .memory:
            "memorychip"
        case .storage:
            "internaldrive"
        case .network:
            "network"
        case .battery:
            "powerplug"
        case .fan:
            "fan.fill"
        case .bluetooth:
            // SF Symbols 无蓝牙符号(Apple 因商标原因不提供),symbolImage 改用
            // 自绘符文资产;symbol 保留耳机形仅作兜底。
            "headphones"
        }
    }

    /// 面板/设置侧栏实际渲染的图标。蓝牙模块用自绘符文模板资产,
    /// 其余模块用 SF Symbols。
    var symbolImage: Image {
        if self == .bluetooth {
            return Image("BluetoothGlyph")
        }
        return Image(systemName: symbol)
    }

    var availableMetrics: [MetricSwitch] {
        switch self {
        case .cpu:
            // 温度读数来自 SMC(IOServiceOpen AppleSMC),App Store 沙盒版被拒,
            // CPUSampler 只在 DISPLAY_CONTROL 下产出该指标。面板中温度与热压力
            // 合并为「热压力」整行(直连版展示「温度 / 热压力」);菜单栏温度选项
            // 独立读取温度指标,不受面板合并影响。
            // P/E 合并为单一指标「P/E 核」,值为「82% / 35%」。
            return [
                MetricSwitch(id: CPUUsageGroup.id, title: String(localized: "metric.cpu.usage-breakdown"), isDefault: true),
                MetricSwitch(id: "process-count", title: String(localized: "metric.cpu.process-count"), isDefault: true),
                MetricSwitch(id: "uptime", title: String(localized: "metric.cpu.uptime"), isDefault: true),
                MetricSwitch(id: "thermal-pressure", title: String(localized: "metric.cpu.thermal-pressure"), isDefault: true),
                MetricSwitch(id: "core-split", title: String(localized: "metric.cpu.core-split"), isDefault: true),
            ]
        case .gpu:
            // 总占用已由主行展示，展开区只提供补充指标。
            var metrics: [MetricSwitch] = []
            #if DIRECT_DISTRIBUTION
            metrics.append(MetricSwitch(id: "clock-state", title: String(localized: "metric.gpu.clock-state"), isDefault: true))
            #endif
            metrics.append(contentsOf: [
                MetricSwitch(id: "gpu-memory", title: String(localized: "metric.gpu.gpu-memory"), isDefault: true),
                MetricSwitch(id: "allocated", title: String(localized: "metric.gpu.allocated"), isDefault: true),
                MetricSwitch(id: "render", title: String(localized: "metric.gpu.render"), isDefault: true),
                MetricSwitch(id: "tiler", title: String(localized: "metric.gpu.tiler"), isDefault: true),
            ])
            #if DIRECT_DISTRIBUTION
            metrics.append(MetricSwitch(id: "throttle", title: String(localized: "metric.gpu.throttle"), isDefault: true))
            metrics.append(MetricSwitch(id: "power-cap", title: String(localized: "metric.gpu.power-cap"), isDefault: true))
            #endif
            return metrics
        case .memory:
            var metrics = [
                MetricSwitch(id: "used", title: String(localized: "metric.memory.used"), isDefault: true),
                MetricSwitch(id: "pressure", title: String(localized: "metric.memory.pressure"), isDefault: true),
                MetricSwitch(id: "swap-used", title: String(localized: "metric.memory.swap-used"), isDefault: true),
                MetricSwitch(id: "total", title: String(localized: "metric.memory.total"), isDefault: true),
                MetricSwitch(id: "compressed", title: String(localized: "metric.memory.compressed"), isDefault: true),
            ]
            #if DIRECT_DISTRIBUTION
            metrics.append(MetricSwitch(id: "memory-bandwidth", title: String(localized: "metric.memory.memory-bandwidth"), isDefault: true))
            #endif
            return metrics
        case .storage:
            return [
                MetricSwitch(id: "used", title: String(localized: "metric.storage.used"), isDefault: true),
                MetricSwitch(id: "free", title: String(localized: "metric.storage.free"), isDefault: true),
                MetricSwitch(id: "total", title: String(localized: "metric.storage.total"), isDefault: true),
                MetricSwitch(id: "smart", title: String(localized: "metric.storage.smart"), isDefault: true),
            ]
        case .network:
            return [
                MetricSwitch(id: "ipv4", title: String(localized: "metric.network.ipv4"), isDefault: true),
                MetricSwitch(id: "ipv6", title: String(localized: "metric.network.ipv6"), isDefault: true),
                MetricSwitch(id: "public-ip", title: String(localized: "metric.network.public-ip"), isDefault: true),
                MetricSwitch(id: "wifi-rssi", title: String(localized: "metric.network.wifi-rssi"), isDefault: true),
                MetricSwitch(id: "gateway-latency", title: String(localized: "metric.network.gateway-latency"), isDefault: true),
                MetricSwitch(id: "wifi-ssid", title: String(localized: "metric.network.wifi-ssid"), isDefault: true),
            ]
        case .battery:
            var metrics = [
                // 充电功率在电源行以常驻 CHG pill 展示,不作为可开关的明细项。
                // 充电限制/低电量模式不进明细网格:前者只保留在功率流电池条的
                // 刻度线上,后者只保留行头图标着色(纯状态文本行信息量低)。
                MetricSwitch(id: "health", title: String(localized: "metric.battery.health"), isDefault: true),
                MetricSwitch(id: "cycle-count", title: String(localized: "metric.battery.cycle-count"), isDefault: true),
                MetricSwitch(id: "temperature", title: String(localized: "metric.battery.temperature"), isDefault: true),
                MetricSwitch(id: "power-loss", title: String(localized: "metric.battery.power-loss"), isDefault: true)
            ]
            #if DIRECT_DISTRIBUTION
            // IOReport 是私有 API，整机与分项功耗只在 Direct 版开放为明细开关。
            metrics.append(contentsOf: [
                MetricSwitch(id: "power", title: String(localized: "metric.battery.power"), isDefault: true),
                MetricSwitch(id: "display-power", title: String(localized: "metric.battery.display-power"), isDefault: true),
                MetricSwitch(
                    id: "cpu-power",
                    title: String(localized: "metric.battery.cpu-power"),
                    isDefault: true,
                    tip: String(localized: "settings.battery.cpu-power.tip")
                ),
                MetricSwitch(id: "gpu-power", title: String(localized: "metric.battery.gpu-power"), isDefault: true),
                MetricSwitch(
                    id: "ane-power",
                    title: String(localized: "metric.battery.ane-power"),
                    isDefault: true,
                    tip: String(localized: "settings.battery.ane-power.tip")
                )
            ])
            #endif
            // 功率流图没有对应采样指标,作为分页选项内化(直连版在拓扑页,沙盒版在健康页):
            // 勾选即在该页尾部渲染流向图(适配器/系统负载/电池),取代原独立 Beta 开关。
            metrics.append(MetricSwitch(id: "power-flow", title: String(localized: "metric.battery.power-flow"), isDefault: true))
            metrics.append(contentsOf: [
                MetricSwitch(id: "voltage", title: String(localized: "metric.battery.voltage"), isDefault: true),
                MetricSwitch(id: "current", title: String(localized: "metric.battery.current"), isDefault: true),
                MetricSwitch(id: "cell-balance", title: String(localized: "metric.battery.cell-balance"), isDefault: true),
                // 剩余/满充容量合并为单一开关(展示为「剩余 / 满充 mAh」整行格)。
                MetricSwitch(id: "capacity", title: String(localized: "metric.battery.capacity"), isDefault: true),
                // 深度诊断指标（默认关闭，按需在设置中勾选开启）
                MetricSwitch(id: "cell-qmax", title: String(localized: "metric.battery.cell-qmax"), isDefault: false),
                MetricSwitch(id: "cell-resistance", title: String(localized: "metric.battery.cell-resistance"), isDefault: false),
                MetricSwitch(id: "thermal-limit-seconds", title: String(localized: "metric.battery.thermal-limit-seconds"), isDefault: false),
                MetricSwitch(id: "time-at-high-soc", title: String(localized: "metric.battery.time-at-high-soc"), isDefault: false)
            ])
            return metrics
        case .fan:
            // 风扇行无子指标开关,展开区直接显示所有风扇(由 FanList 渲染)。
            return []
        case .bluetooth:
            // 蓝牙行无子指标开关,展开区直接显示已连接设备列表(由 BluetoothDeviceList 渲染)。
            return []
        }
    }
}

nonisolated struct MetricSwitch: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let isDefault: Bool
    /// 设置页监测项目行的悬浮提示（如「部分机型尚不可用」）；nil 不渲染角标。
    var tip: String? = nil
}

/// 面板来源类型,用于引用计数式可见性判定。
nonisolated enum PanelKind: Hashable, Sendable {
    case menuBar
    case pinned
}

nonisolated struct MonitorMetric: Identifiable, Equatable, Sendable {
    let name: String
    let value: String
    var numericValue: Double?
    /// 值的单位后缀(如 "%"、"°C"、" W"):当 value 以它结尾时,明细网格把数值与
    /// 单位拆开渲染(数值主角化、单位弱化)。value 本身保持完整字符串,
    /// 复制/其他展示面语义不变;不设置时回退整串渲染。
    var unit: String? = nil
    /// 功率解释随数值同帧发布，并通过状态区分缺失、冻结与缓存区间。
    var powerReading: PowerReading? = nil

    var id: String { name }
}

/// 风扇运行状态。基于 RPM 与 min/max 范围判断,只用于面板着色。
/// 转速高不单独发通知:热压力由系统档位通知,风扇不另作判断。
/// 判断规则见 `FanInfo.status`。
nonisolated enum FanStatus: Equatable, Comparable, Sendable {
    /// 实测停转，不单凭零转速推断故障或正常休眠。
    case stopped
    /// 正常:RPM > 0 且未接近最大值(< 85% maxRPM)。
    case normal
    /// 警告:RPM 接近最大值(>= 85% maxRPM),散热压力高。
    case warning
    /// 异常:RPM > maxRPM(传感器读数超范围)。
    case fault
    /// 未知:缺少 maxRPM 数据,无法判断。
    case unknown

    /// 状态严重度排序,用于取多风扇中最差状态。unknown 排在 normal 之下(无法判断 ≠ 正常)。
    var rank: Int {
        switch self {
        case .unknown: return 0
        case .stopped: return 1
        case .normal: return 2
        case .warning: return 3
        case .fault: return 4
        }
    }

    /// 映射到全局 MonitorSeverity,复用面板已有的 severity 着色。
    var severity: MonitorSeverity {
        switch self {
        case .normal, .stopped, .unknown: return .calm
        case .warning: return .warning
        case .fault: return .critical
        }
    }

    static func < (lhs: FanStatus, rhs: FanStatus) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// 单个风扇读数。由 FanSampler 从 SMC F0Ac/F0Mn/F0Mx 等键读出。
/// 面板展开区按此数组渲染多风扇列表;菜单栏只取 max(currentRPM)。
nonisolated struct FanInfo: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    let currentRPM: Int
    let minRPM: Int
    let maxRPM: Int
    /// SMC 当前转速键 `F{i}Ac` 是否真实读取成功；false 表示读取失败（`currentRPM` 仅占位 0，并非真实停转）。
    let isCurrentRPMValid: Bool

    init(
        id: Int,
        name: String,
        currentRPM: Int,
        minRPM: Int,
        maxRPM: Int,
        isCurrentRPMValid: Bool = true
    ) {
        self.id = id
        self.name = name
        self.currentRPM = currentRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.isCurrentRPMValid = isCurrentRPMValid
    }

    /// 根据当前 RPM 与 min/max 范围判断风扇运行状态。
    /// - !isCurrentRPMValid → unknown(当前转速读取失败,不误判为停转)
    /// - RPM = 0 → stopped(只表达实测转速，不判断健康状态)
    /// - RPM > maxRPM → fault(传感器读数异常)
    /// - RPM >= 85% maxRPM → warning(接近满载,散热压力高)
    /// - maxRPM <= 0 → unknown(SMC 未提供上限,无法判断)
    /// - 其余 → normal
    var status: FanStatus {
        if !isCurrentRPMValid { return .unknown }
        if currentRPM < 0 { return .unknown }
        if currentRPM == 0 { return .stopped }
        if maxRPM <= 0 { return .unknown }
        if currentRPM > maxRPM { return .fault }
        if Double(currentRPM) >= Double(maxRPM) * MonitorConstants.fanWarningRatio { return .warning }
        return .normal
    }

    /// 面板转速数值展示用的严重度着色：常态返回 nil（保持中性色），
    /// ≥ 85% maxRPM 进 warning，≥ 95% maxRPM 或超传感器上限进 critical。
    var displaySeverity: MonitorSeverity? {
        guard isCurrentRPMValid, currentRPM > 0, maxRPM > 0 else { return nil }
        if currentRPM > maxRPM || Double(currentRPM) >= Double(maxRPM) * MonitorConstants.fanCriticalRatio {
            return .critical
        }
        if Double(currentRPM) >= Double(maxRPM) * MonitorConstants.fanWarningRatio {
            return .warning
        }
        return nil
    }

    /// 取多个风扇中最差的状态(用于整体风扇系统健康度)。
    static func overallStatus(of fans: [FanInfo]) -> FanStatus {
        guard let worst = fans.map(\.status).max() else { return .unknown }
        return worst
    }
}

/// 逐核类别用于圆环着色；与市场名称分开，避免把非 P 核一概当作 E 核。
nonisolated enum CPUCoreKind: String, Codable, Sendable {
    case superCore
    case performance
    case efficiency
}

/// 单个逻辑 CPU 的瞬时负载,供展开区逐核环形图渲染。
nonisolated struct CPUCoreLoad: Identifiable, Equatable, Sendable {
    let index: Int
    /// 0-100 占用百分比。
    let usage: Double
    let kind: CPUCoreKind

    init(index: Int, usage: Double, kind: CPUCoreKind) {
        self.index = index
        self.usage = usage
        self.kind = kind
    }

    init(index: Int, usage: Double, isPerformance: Bool) {
        self.init(index: index, usage: usage, kind: isPerformance ? .performance : .efficiency)
    }

    var isPerformance: Bool { kind == .performance }

    var id: Int { index }
}

nonisolated struct CPUCoreGroupUsage: Identifiable, Equatable, Sendable {
    let kind: CPUCoreKind
    let usage: Double
    var id: CPUCoreKind { kind }
}

/// CPU 逐核负载与分组占用(仅 CPU 模块有值)，供逐核圆环和分组占用行共享。
/// 核心类别取自拓扑，某组没有有效 tick 增量时保留其核心并省略汇总值。
nonisolated struct CPUCoreDetail: Equatable, Sendable {
    let cores: [CPUCoreLoad]
    let performanceUsage: Double?
    let efficiencyUsage: Double?
    var superUsage: Double? = nil

    var groups: [CPUCoreGroupUsage] {
        var result: [CPUCoreGroupUsage] = []
        if let superUsage {
            result.append(CPUCoreGroupUsage(kind: .superCore, usage: superUsage))
        }
        if let performanceUsage {
            result.append(CPUCoreGroupUsage(kind: .performance, usage: performanceUsage))
        }
        if let efficiencyUsage {
            result.append(CPUCoreGroupUsage(kind: .efficiency, usage: efficiencyUsage))
        }
        return result
    }
}

nonisolated struct MonitorModule: Identifiable, Equatable, Sendable {
    let kind: MonitorKind
    var context: String? = nil
    var value: Double
    var summary: String
    var metrics: [MonitorMetric]
    var samples: [Double]
    var pressure: MemoryPressureLevel? = nil
    /// 连续内存压力百分比(0-100,口径同活动监视器压力图),仅内存模块有值。
    var pressureValue: Double? = nil
    /// 压力百分比历史序列,与 samples 同法滚动积累,供压力模式下的迷你曲线使用。
    var pressureSamples: [Double] = []
    /// 多风扇读数(仅风扇模块有值)。面板展开区按此数组渲染所有风扇;
    /// 菜单栏只取 max(currentRPM)。独立于 metrics 字段,避免冲撞统一采样契约。
    var fans: [FanInfo]? = nil
    /// 已连接蓝牙设备(仅蓝牙模块有值)。面板展开区按此数组渲染设备电量列表;
    /// 独立于 metrics 字段,避免冲撞统一采样契约。
    var bluetoothDevices: [BluetoothDeviceInfo]? = nil
    /// 逐核负载与 P/E 分组占用(仅 CPU 模块且拓扑可识别时有值)。
    /// 面板展开区据此渲染逐核环形图,独立于 metrics 字段。
    var cpuCoreDetail: CPUCoreDetail? = nil
    /// 分应用能耗排名(仅 Direct 版且能读到同用户进程时有值)。
    /// 电源展开区的「排名」分页按此渲染前 5 名列表,独立于 metrics 字段。
    var processEnergy: ProcessEnergyBreakdown? = nil
    /// 采样失败/未产出时的占位模块标记:数值无真实数据源,
    /// 统计入库据此过滤,避免把兜底值当作真实读数写入历史。
    var isPlaceholder: Bool = false

    var id: MonitorKind { kind }

    var severity: MonitorSeverity {
        switch kind {
        case .cpu, .gpu, .memory:
            if value >= MonitorConstants.criticalThreshold { return .critical }
            if value >= MonitorConstants.warningThreshold { return .warning }
            return .calm
        case .storage:
            if value >= MonitorConstants.storageCriticalThreshold { return .critical }
            if value >= MonitorConstants.storageWarningThreshold { return .warning }
            return .calm
        case .network:
            if value >= MonitorConstants.networkWarningThreshold { return .warning }
            return .calm
        case .battery:
            // 缺失帧(isPlaceholder)不参与阈值判定:value 沿用上一帧,不得据此报红。
            if isPlaceholder { return .calm }
            if metrics.first(where: { $0.name == MonitorMetricKey.type })?.value == MonitorMetricKey.acPower {
                return .calm
            }
            if value <= MonitorConstants.batteryCriticalThreshold { return .critical }
            if value <= MonitorConstants.batteryWarningThreshold { return .warning }
            return .calm
        case .fan:
            // 风扇无严重度概念(没有"过载"阈值);永远 calm,避免误报警。
            return .calm
        case .bluetooth:
            // 取上报电量设备中的最低值着色(阈值复用电池口径);全部未上报
            // 电量时 value=0 但无低电语义,判 calm 不误报。
            let levels = (bluetoothDevices ?? []).compactMap(\.batteryLevel)
            guard let lowest = levels.min() else { return .calm }
            if Double(lowest) <= MonitorConstants.batteryCriticalThreshold { return .critical }
            if Double(lowest) <= MonitorConstants.batteryWarningThreshold { return .warning }
            return .calm
        }
    }

    /// 内存模块统一压力状态：显式模块状态优先，兼容仅携带 pressure 指标的占位/夹具。
    var resolvedMemoryPressureLevel: MemoryPressureLevel {
        if let level = pressure {
            return level
        }
        guard let raw = metrics.first(where: { $0.name == "pressure" })?.numericValue,
              let level = MemoryPressureLevel(rawValue: Int(raw)) else {
            return .unknown
        }
        return level
    }

    /// 面板主行主数值/状态文字着色规则：日常保持中性，负载/压力/低电进入告警区间才染色；
    /// 内存压力模式的「正常」词走 calm 绿，与展开区明细格及设置预览统一。
    func mainRowValueTone(memoryPressureMode: Bool = false) -> RowValueTone {
        guard !isPlaceholder else { return .neutral }
        switch kind {
        case .cpu, .gpu:
            if value >= MonitorConstants.criticalThreshold { return .severity(.critical) }
            if value >= MonitorConstants.warningThreshold { return .severity(.warning) }
            return .neutral
        case .storage:
            if value >= MonitorConstants.storageCriticalThreshold { return .severity(.critical) }
            if value >= MonitorConstants.storageWarningThreshold { return .severity(.warning) }
            return .neutral
        case .memory:
            let level = resolvedMemoryPressureLevel
            if memoryPressureMode {
                switch level {
                case .normal: return .severity(.calm)
                case .warning: return .severity(.warning)
                case .critical: return .severity(.critical)
                case .unknown: return .neutral
                }
            }
            switch level {
            case .warning: return .severity(.warning)
            case .critical: return .severity(.critical)
            case .normal: return .neutral
            case .unknown:
                if value >= MonitorConstants.memoryFallbackCriticalThreshold { return .severity(.critical) }
                if value >= MonitorConstants.memoryFallbackWarningThreshold { return .severity(.warning) }
                return .neutral
            }
        case .battery:
            if metrics.first(where: { $0.name == MonitorMetricKey.type })?.value == MonitorMetricKey.acPower {
                return .neutral
            }
            let status = metrics.first(where: { $0.name == "status" })?.value ?? "unknown"
            guard status == "on-battery" else { return .neutral }
            if value <= MonitorConstants.batteryCriticalThreshold { return .severity(.critical) }
            if value <= MonitorConstants.batteryWarningThreshold { return .severity(.warning) }
            return .neutral
        case .fan:
            let severities = (fans ?? []).compactMap(\.displaySeverity)
            if severities.contains(.critical) { return .severity(.critical) }
            if severities.contains(.warning) { return .severity(.warning) }
            return .neutral
        case .network, .bluetooth:
            return .neutral
        }
    }

    nonisolated static func placeholder(kind: MonitorKind) -> MonitorModule {
        MonitorModule(
            kind: kind,
            context: nil,
            value: 0,
            summary: "--",
            metrics: [
                MonitorMetric(name: "current", value: "--"),
                MonitorMetric(name: "average", value: "--"),
                MonitorMetric(name: "peak", value: "--")
            ],
            samples: Array(repeating: 0, count: 28),
            isPlaceholder: true
        )
    }
}

/// 采样指标 name 的跨文件契约键。采样器产出与消费方(severity 判定等)共享,
/// 任一端改名编译器即报错,避免裸字符串断约后的静默降级(如电池交流供电判成 critical)。
nonisolated enum MonitorMetricKey: Sendable {
    static let type = "type"
    static let acPower = "ac-power"
    /// 电池模块 type 的缺失态取值:IOPS 接口不可信,读数不参与 UI/统计消费。
    static let batteryUnavailable = "battery-unavailable"
}

final class MonitorStore: ObservableObject {
    let settings: MonitorSettings
    #if DISPLAY_CONTROL
    /// 各显示入口共享设备状态和媒体键接管，只在首次使用显示器面板时创建。
    @MainActor lazy var displayControlController: DisplayControlController = {
        let controller = DisplayControlController()
        controller.attach(settings: settings)
        return controller
    }()
    #endif

    @Published private(set) var modules: [MonitorModule]
    @Published var topMemoryProcesses: [TopMemoryProcess] = []
    @Published var topCPUProcesses: [TopCPUProcess] = []
    @Published var topGPUProcesses: [TopGPUProcess] = []
    @Published var topDiskProcesses: [TopDiskProcess] = []
    @Published var topNetworkProcesses: [TopNetworkProcess] = []
    var selectedKind: MonitorKind = .cpu

    /// 菜单栏负载环的平滑动画状态,独立发布(而非 MonitorStore 自身的
    /// @Published),避免 MonitorPanelView 等只用 `@ObservedObject` 订阅整个 store、
    /// 却从不读取该值的视图,在负载爬升/回落期间被拖着重算整棵视图树。
    let loadAnimator = MenuBarLoadAnimator()

    /// 展开动画的单一进度驱动器。独立 ObservableObject(与 loadAnimator 同思路):
    /// 仅动画的 ~0.15s 内逐显示帧发布相位,平时不发布;相位由各 CollapsibleDetail
    /// 按 key 自读,宿主行与面板其余部分不受逐帧重算拖累。每个面板实例持有各自的
    /// 驱动器(菜单栏面板与钉住面板并存时展开态互不牵动)。
    /// 面板是否可见,用于按需启停进程采样。
    @Published private(set) var isPanelVisible = false

    /// 历史统计记录器:把每秒采样帧聚合成分钟行落库(见 StatisticsRecorder)。
    /// 设置页「数据统计」与网页报表共用其数据。
    let statisticsRecorder: StatisticsRecorder

    /// Game HUD 的未过滤采样结果访问器。主面板行显隐由 `modules` 承担,
    /// Game HUD 勾选与其独立,必须直接读全量模块;只读出、不绕过任何过滤。
    var allModulesForHUD: [MonitorModule] { allModules }

    /// 未过滤的全量模块流：供压力/进程告警中心与菜单栏无障碍摘要订阅，不受面板模块显隐设置影响。
    let allModulesPublisher = PassthroughSubject<[MonitorModule], Never>()
    private(set) var reportLivePressure = ReportLivePressureObservations()

    /// 可见面板来源集合。任一来源可见时 isPanelVisible 为真,仅当集合为空时为假。
    private var visiblePanelKinds: Set<PanelKind> = []
    /// 面板进程采样代次。最后一个面板消失时推进，令关闭前已在途的采样结果失效；
    /// 仅检查“当前可见”不足以覆盖关闭后立即重开的场景。
    private var processSampleGeneration: UInt64 = 0

    /// 展开/收起动画截止时刻;窗口期内的采样结果推迟应用(见 applySamplingResult)。
    /// 由 `beginExpansionAnimation` 在每次展开/收起起点置位。
    private var expansionAnimationDeadline = Date.distantPast
    private let panelPublications = PanelPublicationGate()

    private var allModules: [MonitorModule]
    private let refreshSchedule = MonitorRefreshSchedule()
    /// Game HUD 正在显示且勾选 CPU 温度时的独立温度消费者。由 AppDelegate
    /// 从 HUD 协调器与设置接线;主面板关闭、菜单栏不含温度时仍要保留温度采样。
    private var gameHUDRequiresTemperature = false

    #if DIRECT_DISTRIBUTION
    /// Game HUD 的硬件快照源:与采样管线同源,不新增采样器。
    private lazy var gameHUDSnapshotProvider = GameHUDSnapshotProvider(store: self)

    /// Game HUD 数据源访问器(设置页预览与 HUD 控制器共用)。
    var gameHUDDataSource: GameHUDSnapshotProviding { gameHUDSnapshotProvider }
    #endif

/// 自动在 deinit 时从主 RunLoop 移除电源变化通知 source 的包装对象。
/// 安全不变式：仅持有不可变的 CFRunLoopSource 引用，在 deinit 执行 CFRunLoopRemoveSource 保证资源安全释放。
///
/// deinit 可能运行在任意线程(Apple 文档明确警告不要从非主线程操作主 RunLoop 的
/// source,否则与正在派发回调的主 RunLoop 并发产生 use-after-free 窗口),
/// 因此非主线程路径必须 hop 回主线程同步移除,移除完成前不释放 source。
nonisolated private final class PowerSourceRunLoopBox: @unchecked Sendable {
    private let source: CFRunLoopSource
    init(_ source: CFRunLoopSource) {
        self.source = source
    }
    deinit {
        if Thread.isMainThread {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
        } else {
            DispatchQueue.main.sync {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), self.source, .defaultMode)
            }
        }
    }
}

    private var timerCancellable: AnyCancellable?
    private var procSampleTimer: AnyCancellable?
    /// 电源状态(交流/电池、充电与否)变化通知源。插拔电源时系统即时回调,
    /// 立刻重采电池模块,让菜单栏图标(充电闪电)与充电功率无需等下一个 2s 采样周期。
    private var powerSourceRunLoopSource: PowerSourceRunLoopBox?
    private let sampler = SystemMonitorSampler()
    private let samplingQueue = DispatchQueue(label: "com.acerola.hagimi-monitor.sampling", qos: .utility)
    private let procSampleQueue = DispatchQueue(label: "com.acerola.hagimi-monitor.proc-sample", qos: .utility)
    // 面板首屏的 CPU、GPU 各有一条串行队列，避免 ps、统计或其他排行延迟出数。
    private let panelCPUQueue = DispatchQueue(label: "com.acerola.hagimi-monitor.panel-cpu", qos: .utility)
    private let panelGPUQueue = DispatchQueue(label: "com.acerola.hagimi-monitor.panel-gpu", qos: .utility)
    private var processSamplesInFlight = Set<MonitorKind>()
    /// nettop 单次实测数十~数百毫秒,单独一条串行队列,避免阻塞磁盘/GPU 等
    /// 毫秒级快照的出数。无锁前提:队列上的每个游标快照只被这一条队列读写。
    private let nettopQueue = DispatchQueue(label: "com.acerola.hagimi-monitor.nettop-sample", qos: .utility)
    private var cancellables: Set<AnyCancellable> = []
    private var isSampling = false
    private var pendingSampleKinds: Set<MonitorKind> = []
    /// 风扇采样器(独立于 SystemMonitorSampler,因为它读 SMC 而非 Mach,
    /// 且输出是「多风扇列表」而非「单模块值」)。
    private let fanSampler = FanSampler()
    /// 当前所有风扇读数。fans 为空 = 该机无风扇 / 读取失败 / 面板未启动采样。
    /// 由 fanSampler.$fans Combine sink 同步更新。
    @Published private(set) var fans: [FanInfo] = []
    /// 风扇系统整体状态(由 FanSampler 发布,供面板着色)。
    @Published private(set) var fanStatus: FanStatus = .unknown
    /// 目标机型是否有风扇(由 FNum 启动时一次性检测决定)。
    /// UI 用此值决定:面板是否插入风扇行、设置选单是否显示风扇选项。
    var fanAvailable: Bool { fanSampler.available }
    /// 蓝牙采样器(独立于 SystemMonitorSampler:数据源是 system_profiler 探针,
    /// 输出是「设备列表」而非「单模块值」)。
    private let bluetoothSampler = BluetoothBatterySampler()
    /// 当前已连接蓝牙设备。由 bluetoothSampler.$devices Combine sink 同步更新。
    @Published private(set) var bluetoothDevices: [BluetoothDeviceInfo] = []
    /// 蓝牙控制器三态。由 bluetoothSampler.$controllerOn sink 同步更新;
    /// unknown(数据源尚未确认)时面板保留蓝牙占位行,只有 off 才移除行。
    @Published private(set) var bluetoothControllerState: BluetoothControllerState = .unknown

    init(settings: MonitorSettings = MonitorSettings(), statisticsRecorder: StatisticsRecorder? = nil) {
        let initialModules = MonitorKind.allCases.map(MonitorModule.placeholder)
        self.settings = settings
        self.statisticsRecorder = statisticsRecorder ?? StatisticsRecorder(recordingEnabled: settings.statisticsEnabled)
        allModules = initialModules
        modules = initialModules.filter { settings.isVisible($0.kind) }
        // 采样器默认允许读取/查询;首轮采样前先同步门控,
        // 让面板仍关闭的冷启动直接使用最终状态。
        syncIdleProbeGating()
        advance(kinds: MonitorKind.samplerBackedCases)
        refreshSchedule.markInitialSample(at: Date())
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.modules = self.visibleModules(from: self.allModules)
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        timerCancellable = Timer.publish(every: refreshSchedule.tickInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.advance()
            }

        startPowerSourceMonitoring()

        // 进程采样按需驱动：初始 visiblePanelKinds 为空，定时器保持休眠。
        // 仅当面板出现时（panelDidAppear）才启动 2 秒定时器并按需刷新，收起时（panelDidDisappear）休眠并清空列表。

        settings.$memoryShowSystemProcesses
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshProcesses(for: [.memory])
            }
            .store(in: &cancellables)

        settings.$cpuShowSystemProcesses
            .dropFirst()
            .merge(with: settings.$showCPUProcesses.dropFirst())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshProcesses(for: [.cpu])
            }
            .store(in: &cancellables)

        settings.$gpuShowSystemProcesses
            .dropFirst()
            .merge(with: settings.$showGPUProcesses.dropFirst())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshProcesses(for: [.gpu])
            }
            .store(in: &cancellables)

        settings.$diskShowSystemProcesses
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshProcesses(for: [.storage])
            }
            .store(in: &cancellables)

        settings.$networkShowSystemProcesses
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshProcesses(for: [.network])
            }
            .store(in: &cancellables)

        // 风扇采样:仅在面板可见时启用,避免无谓的 SMC 读取。
        fanSampler.$fans
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newFans in
                guard let self else { return }
                settleAfterExpansion(key: "fans") { [weak self] in self?.fans = newFans }
            }
            .store(in: &cancellables)

        // 风扇状态订阅:同步到 store.fanStatus,供面板着色。
        fanSampler.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newStatus in
                guard let self else { return }
                settleAfterExpansion(key: "fan-status") { [weak self] in self?.fanStatus = newStatus }
            }
            .store(in: &cancellables)

        // 风扇后台采样:启动即常驻,不随面板显隐启停。
        // 菜单栏风扇读数和统计都读这一路。
        // SMC 读取(FNum/F0Ac)极轻量(单次 IOConnectCall),2s 周期对功耗无感。
        fanSampler.start()

        // 蓝牙设备电量:独立采样器(IOBluetooth 连断事件驱动 + profiler 10s 兜底
        // 轮询,高成本源后台执行),结果经 Combine 回主线程。
        bluetoothSampler.$devices
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newDevices in
                guard let self else { return }
                settleAfterExpansion(key: "bluetooth-devices") { [weak self] in self?.bluetoothDevices = newDevices }
            }
            .store(in: &cancellables)

        bluetoothSampler.$controllerOn
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                settleAfterExpansion(key: "bluetooth-state") { [weak self] in self?.bluetoothControllerState = state }
            }
            .store(in: &cancellables)

        // 蓝牙采样随模块可见性启停:行被用户隐藏后,连断监听、BLE 和
        // profiler 全部停掉。行还开着但面板都关上时,连断和 IO 清单继续,
        // 周期性 system_profiler 不跑。重新勾选时 start() 幂等重建管线。
        settings.$visibleKinds
            .map { $0.contains(.bluetooth) }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in
                guard let self else { return }
                if visible {
                    self.bluetoothSampler.start()
                    if self.visiblePanelKinds.isEmpty == false {
                        self.bluetoothSampler.activateBLE()
                    }
                } else {
                    self.bluetoothSampler.stop()
                }
                self.syncIdleProbeGating()
            }
            .store(in: &cancellables)

        if settings.isVisible(.bluetooth) {
            bluetoothSampler.start()
        }
        syncIdleProbeGating()
        settings.$menuBarMetricKinds
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncIdleProbeGating()
            }
            .store(in: &cancellables)
        settings.$menuBarDisplayMode
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncIdleProbeGating()
            }
            .store(in: &cancellables)
        settings.$enabledMetrics
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncIdleProbeGating()
            }
            .store(in: &cancellables)

        startStatisticsProcessSampling()
    }

    // MARK: - 统计进程采样

    /// 统计专用 TOP 应用采样定时器(面板无关常驻):60s 一次、始终包含系统进程,
    /// 结果交 StatisticsRecorder 聚合落 SwiftData。与面板内存/磁盘采样共用串行队列;
    /// 增量类目(磁盘/网络/GPU 与沙盒 CPU)各走独立游标,保证 60s 统计窗口不被面板 2s 采样截断。
    /// 随「数据统计」开关启停:关闭时不做进程采样,也不积累分钟累加器。
    private var statsProcTimer: AnyCancellable?
    private let statsDiskCursor = DiskSnapshotCursor()
    private let statsGPUCursor = GPUDeltaCursor()
    // 面板 TOP 榜的增量游标。**每个 store 各持一份**:游标是有状态的差分器
    // (`previous*` 跨调用保持),而统计路径的游标同样如此——原先面板这四个是
    // 文件级全局实例,多个 store 实例(测试里很常见)会并发改写同一份差分状态,
    // 实测表现为在状态写回处释放已释放对象的 SIGSEGV 与 `UInt64(±inf)` trap。
    // 收归实例所有后,同一 store 内的所有采样都跑在它自己的串行队列上,天然串行。
    private var panelGPUCursor = GPUDeltaCursor()
    private var panelDiskCursor = DiskSnapshotCursor()
    private var panelNetworkCursor = NetworkDeltaCursor()
    #if !DIRECT_DISTRIBUTION
    // 直连版的 CPU TOP 走 ps 通道(`sampleTopCPUViaPS`),没有差分游标;
    // `CPUDeltaCursor` 本身也只在非直连渠道编译。
    private var panelCPUCursor = CPUDeltaCursor()
    #endif
    #if DIRECT_DISTRIBUTION
    private let statsNetworkCursor = NetworkDeltaCursor()
    #else
    private let statsCPUCursor = CPUDeltaCursor()
    #endif

    private var statisticsSamplingActive = false

    private func startStatisticsProcessSampling() {
        guard statisticsRecorder.hasStorageBacking else { return }
        // 初始记录状态已按设置构造；关闭分支的 suspend 只作幂等兜底。
        // 这里只检查路径配置，不能为安装订阅而同步打开存储。
        let enabled = settings.statisticsEnabled
        statisticsSamplingActive = enabled
        settings.$statisticsEnabled
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                self?.setStatisticsSampling(enabled)
            }
            .store(in: &cancellables)
        if enabled {
            installStatisticsProcessTimer()
        } else {
            statisticsRecorder.suspend()
        }
    }

    /// 开关切换:开启时重装定时器并补一次水位维护(关闭期间积累的水位由
    /// maintain 全量重扫自然补齐);关闭时撤销定时器并丢弃进行中的分钟累加,
    /// 让「停止记录」立刻干净生效,不再写入半个未关闭的分钟。
    private func setStatisticsSampling(_ enabled: Bool) {
        guard statisticsRecorder.hasStorageBacking else { return }
        if enabled {
            guard !statisticsSamplingActive else { return }
            statisticsSamplingActive = true
            statisticsRecorder.resume()
            installStatisticsProcessTimer()
        } else {
            statisticsSamplingActive = false
            statsProcTimer = nil
            statisticsRecorder.suspend()
        }
    }

    private func installStatisticsProcessTimer() {
        statsProcTimer = Timer.publish(every: 60, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.sampleProcessesForStatistics()
            }
    }

    /// 统计与告警保留包括本应用在内的全量进程视角，不走面板的自身隐藏过滤。
    private func sampleProcessesForStatistics() {
        let gpuCursor = statsGPUCursor
        #if DIRECT_DISTRIBUTION
        let diskCursor = statsDiskCursor
        let networkCursor = statsNetworkCursor
        #else
        let cpuCursor = statsCPUCursor
        #endif
        let sampleFast: @Sendable () -> Void = { [weak self] in
            #if DIRECT_DISTRIBUTION
            // 直连版 CPU 来自 ps,无基线,不与面板游标共享状态。
            let cpu = enrichCPU(sampleTopCPUViaPS(limit: 12, includeSystemProcesses: true))
            #else
            let cpu = enrichCPU(cpuCursor.sample(limit: 12, includeSystemProcesses: true) ?? [])
            #endif
            let memory = enrich(sampleTopMemoryProcesses(limit: 12, includeSystemProcesses: true))
            let gpu = enrichGPU(gpuCursor.sample(limit: 12, includeSystemProcesses: true) ?? [])
            #if DIRECT_DISTRIBUTION
            let disk = enrichDisk(diskCursor.sampleTopDiskProcesses(includeSystemProcesses: true))
            #else
            let disk: [TopDiskProcess] = []
            #endif
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.statisticsRecorder.recordProcesses(
                        cpu: cpu,
                        memory: memory,
                        gpu: gpu,
                        network: [],
                        disk: disk,
                        at: Date(),
                        providedMetrics: [.cpu, .memory, .gpu]
                    )
                }
            }
        }
        procSampleQueue.async(execute: sampleFast)
        #if DIRECT_DISTRIBUTION
        // nettop 独占 nettopQueue,单次实测数十~数百毫秒;速率为窗口均值,按真实窗口积分近似为分钟字节量
        let sampleNetwork: @Sendable () -> Void = { [weak self] in
            switch networkCursor.sampleOutcome(limit: 5, includeSystemProcesses: true) {
            case .failed:
                return
            case .baselineEstablished(let sampledAt):
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.statisticsRecorder.establishNetworkBaseline(at: sampledAt)
                    }
                }
            case .sampled(let raw, let sampledAt):
                let network = enrichNetwork(raw)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.statisticsRecorder.recordProcesses(
                            cpu: [],
                            memory: [],
                            gpu: [],
                            network: network,
                            disk: [],
                            at: sampledAt,
                            providedMetrics: [.network]
                        )
                    }
                }
            }
        }
        nettopQueue.async(execute: sampleNetwork)
        #endif
    }

    /// 面板出现时调用（菜单栏面板便捷封装）。
    func panelDidAppear() {
        panelDidAppear(.menuBar)
    }

    /// 面板消失时调用（菜单栏面板便捷封装）。
    func panelDidDisappear() {
        panelDidDisappear(.menuBar)
    }

    /// 面板出现时调用:记录来源。当首个面板出现时启动 2 秒进程采样定时器并立即刷新。
    func panelDidAppear(_ kind: PanelKind) {
        let wasEmpty = visiblePanelKinds.isEmpty
        visiblePanelKinds.insert(kind)
        // CoreBluetooth 的系统授权弹窗推迟到面板首次可见时触发,不打断应用
        // 启动;已授权则幂等补挂监视(覆盖运行期授权变化)。
        bluetoothSampler.activateBLE()
        if wasEmpty {
            isPanelVisible = true
            startProcSampleTimer()
            refreshAllProcesses()
        }
        syncIdleProbeGating()
    }

    /// 面板消失时调用:移除来源。当所有面板均收起时，暂停 2 秒高频定时器并清空 TOP 进程列表，切断后台开销。
    func panelDidDisappear(_ kind: PanelKind) {
        visiblePanelKinds.remove(kind)
        if visiblePanelKinds.isEmpty {
            isPanelVisible = false
            processSampleGeneration &+= 1
            expansionAnimationDeadline = .distantPast
            panelPublications.resume()
            stopProcSampleTimer()
            // 新一轮的占用率只计算面板可见期间的活动。
            panelGPUCursor = GPUDeltaCursor()
            panelDiskCursor = DiskSnapshotCursor()
            panelNetworkCursor = NetworkDeltaCursor()
            #if !DIRECT_DISTRIBUTION
            panelCPUCursor = CPUDeltaCursor()
            #endif
            clearProcesses()
        }
        syncIdleProbeGating()
    }

    #if DIRECT_DISTRIBUTION
    /// Game HUD 是独立于主面板的温度消费者:浮窗显示且勾选温度时仍按原节奏读取。
    /// 由 AppDelegate 组合协调器状态与 HUD 指标设置后写入,store 不反向依赖 HUD 对象。
    func setGameHUDRequiresTemperature(_ required: Bool) {
        guard gameHUDRequiresTemperature != required else { return }
        gameHUDRequiresTemperature = required
        syncIdleProbeGating()
    }
    #endif

    /// 面板全部隐藏时停掉无人查看的探针:公网 IP 请求、蓝牙周期性画像,
    /// 以及菜单栏与 Game HUD 都不需要的 SMC 温度键。CPU 占用、风扇采样保持原样。
    private func syncIdleProbeGating() {
        let panelOpen = !visiblePanelKinds.isEmpty
        sampler.setTemperatureReadsEnabled(IdleProbeGating.temperatureReadsEnabled(
            panelVisible: panelOpen,
            menuBarShowsMetrics: settings.menuBarDisplayMode == .metrics,
            menuBarTemperatureSelected: settings.isMenuBarMetricSelected(.cpuTemperature),
            gameHUDActive: gameHUDRequiresTemperature
        ))
        sampler.setPublicIPQueriesEnabled(IdleProbeGating.publicIPQueriesEnabled(
            panelVisible: panelOpen,
            metricEnabled: settings.isMetricEnabled("public-ip", for: .network)
        ))
        bluetoothSampler.setProfilerPollingEnabled(IdleProbeGating.bluetoothProfilerPollingEnabled(
            panelVisible: panelOpen,
            bluetoothVisible: settings.isVisible(.bluetooth)
        ))
    }

    /// 由 SwiftUI 侧在每次展开/收起起点调用:置位动画截止时刻。
    /// 窗口期内合并最新界面数据，运动结束后一次发布；采样缓存与统计持续更新，
    /// 避免周期数据发布与运动布局争用主线程。
    func beginExpansionAnimation(duration: TimeInterval = MonitorConstants.panelExpansionSettleTime) {
        expansionAnimationDeadline = Date().addingTimeInterval(duration)
        panelPublications.pause(until: expansionAnimationDeadline)
        // 动画窗口内同步停更负载环，不与展开动画抢绘制。
        loadAnimator.suspend(until: expansionAnimationDeadline)
    }

    /// 是否处于展开/收起动画窗口期。功率流等 GPU 重型流光在窗口内停更,
    /// 让出动画期间的渲染余量(外接屏扩放负载时尤为关键)。
    var isExpansionAnimating: Bool {
        Date() < expansionAnimationDeadline
    }

    /// 把一个 @Published 应用动作推迟到展开/收起动画窗口结束再执行,窗口外直接执行。
    /// 每个发布切片在运动结束后只应用最新结果；旧截止回调由门控代际作废。
    private func deferUntilExpansionSettles(key: String, _ action: @escaping () -> Void) {
        if ProcessInfo.processInfo.environment["HAGIMI_NODEFER_SAMPLING"] != nil { action() }
        else { panelPublications.submit(key: key, action) }
    }

    /// 当前设置里已开启进程列表的类目集合。
    /// GPU 列表的数据源是 IORegistry 只读属性(AGX user client 的 AppUsage);
    /// CPU/内存列表走 sysctl + proc_pidinfo(TASKINFO),均被沙盒放行,
    /// 这三类双渠道均可采样;存储/网络依赖 proc_pid_rusage/nettop 等他进程
    /// 接口,沙盒下被拒,仅直连版启用。
    private func enabledProcessKinds() -> Set<MonitorKind> {
        var enabled = Set<MonitorKind>()
        if settings.showGPUProcesses { enabled.insert(.gpu) }
        if settings.showMemoryProcesses { enabled.insert(.memory) }
        if settings.showCPUProcesses { enabled.insert(.cpu) }
        #if DIRECT_DISTRIBUTION
        if settings.showDiskProcesses { enabled.insert(.storage) }
        if settings.showNetworkProcesses { enabled.insert(.network) }
        #endif
        return enabled
    }

    /// 计算实际需要采样的进程类目:展开集合与「设置里开启的进程列表」集合的交集。
    /// 纯函数,便于单测。
    static func activeProcessKinds(expanded: Set<MonitorKind>, enabled: Set<MonitorKind>) -> Set<MonitorKind> {
        expanded.intersection(enabled)
    }

    /// 启动进程采样定时器(2 秒间隔)。
    private func startProcSampleTimer() {
        guard procSampleTimer == nil else { return }
        procSampleTimer = Timer.publish(every: 2, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refreshAllProcesses()
            }
    }

    private func stopProcSampleTimer() {
        procSampleTimer?.cancel()
        procSampleTimer = nil
    }

    /// 清空所有 TOP 进程列表，释放持有的进程模型与图标对象。
    private func clearProcesses() {
        topMemoryProcesses = []
        topCPUProcesses = []
        topGPUProcesses = []
        topDiskProcesses = []
        topNetworkProcesses = []
    }

    /// 刷新设置里开启的进程列表(不论是否展开)。由 2 秒定时器驱动。
    private func refreshAllProcesses() {
        guard !visiblePanelKinds.isEmpty else { return }
        refreshProcesses(for: enabledProcessKinds())
    }

    private func refreshProcesses(for kinds: Set<MonitorKind>, allowsBaselineRetry: Bool = true) {
        guard !visiblePanelKinds.isEmpty else { return }
        let active = Self.activeProcessKinds(expanded: kinds, enabled: enabledProcessKinds())
        let selfPID = ProcessInfo.processInfo.processIdentifier

        if active.contains(.cpu) {
            #if DIRECT_DISTRIBUTION
            samplePanelProcesses(
                .cpu, on: panelCPUQueue, includeSystem: \.cpuShowSystemProcesses, result: \.topCPUProcesses
            ) { enrichCPU(sampleTopCPUViaPS(limit: 5, includeSystemProcesses: $0, excludedPID: selfPID)) }
            #else
            let cursor = panelCPUCursor
            samplePanelProcesses(
                .cpu, on: panelCPUQueue, includeSystem: \.cpuShowSystemProcesses, result: \.topCPUProcesses,
                baselineDelay: allowsBaselineRetry ? .milliseconds(200) : nil
            ) { cursor.sample(limit: 5, includeSystemProcesses: $0, excludedPID: selfPID).map(enrichCPU) }
            #endif
        }

        if active.contains(.gpu) {
            let cursor = panelGPUCursor
            samplePanelProcesses(
                .gpu, on: panelGPUQueue, includeSystem: \.gpuShowSystemProcesses, result: \.topGPUProcesses,
                baselineDelay: allowsBaselineRetry ? .milliseconds(550) : nil
            ) { cursor.sample(limit: 5, includeSystemProcesses: $0, excludedPID: selfPID).map(enrichGPU) }
        }

        if active.contains(.memory) {
            samplePanelProcesses(
                .memory, on: procSampleQueue, includeSystem: \.memoryShowSystemProcesses, result: \.topMemoryProcesses
            ) { enrich(sampleTopMemoryProcesses(includeSystemProcesses: $0, excludedPID: selfPID)) }
        }

        #if DIRECT_DISTRIBUTION
        // 磁盘和网络都要两次快照才能算速率。新会话仅补采一次，沿用可见性和代际校验。
        let ioBaselineDelay: DispatchTimeInterval? = allowsBaselineRetry ? .milliseconds(200) : nil
        if active.contains(.storage) {
            let cursor = panelDiskCursor
            samplePanelProcesses(
                .storage, on: procSampleQueue, includeSystem: \.diskShowSystemProcesses, result: \.topDiskProcesses,
                baselineDelay: ioBaselineDelay
            ) {
                let hadBaseline = cursor.hasBaseline
                let rows = cursor.sampleTopDiskProcesses(limit: 5, includeSystemProcesses: $0, excludedPID: selfPID)
                return !hadBaseline && cursor.hasBaseline ? nil : enrichDisk(rows)
            }
        }

        if active.contains(.network) {
            let cursor = panelNetworkCursor
            samplePanelProcesses(
                .network, on: nettopQueue, includeSystem: \.networkShowSystemProcesses, result: \.topNetworkProcesses,
                baselineDelay: ioBaselineDelay
            ) {
                switch cursor.sampleOutcome(limit: 5, includeSystemProcesses: $0, excludedPID: selfPID) {
                case .failed, .baselineEstablished: return nil
                case .sampled(let raw, _): return enrichNetwork(raw)
                }
            }
        }
        #endif
    }

    /// 各排行独立提交结果。同一类目最多有一个采样在途，定时器不会在慢探针后积压任务。
    private func samplePanelProcesses<Row: Sendable>(
        _ kind: MonitorKind,
        on queue: DispatchQueue,
        includeSystem setting: KeyPath<MonitorSettings, Bool>,
        result: ReferenceWritableKeyPath<MonitorStore, [Row]>,
        baselineDelay: DispatchTimeInterval? = nil,
        sample: @escaping @Sendable (Bool) -> [Row]?
    ) {
        guard processSamplesInFlight.insert(kind).inserted else { return }
        let generation = processSampleGeneration
        let includeSystem = settings[keyPath: setting]

        let canPublish: @MainActor (MonitorStore) -> Bool = { store in
            Self.shouldPublishProcessSample(
                startedAt: generation,
                current: store.processSampleGeneration,
                hasVisiblePanel: !store.visiblePanelKinds.isEmpty
            ) && store.settings[keyPath: setting] == includeSystem && store.enabledProcessKinds().contains(kind)
        }

        let finish: @MainActor @Sendable ([Row]?) -> Void = { [weak self] rows in
            guard let self else { return }
            self.processSamplesInFlight.remove(kind)
            guard canPublish(self) else {
                self.refreshProcesses(for: [kind])
                return
            }
            if let rows {
                self.deferUntilExpansionSettles(key: "processes:" + kind.id) { [weak self] in
                    guard let self, canPublish(self) else { return }
                    self[keyPath: result] = rows
                }
            } else if let baselineDelay {
                // 差分榜单的首拍只有基线，在可见会话里补采一次。
                DispatchQueue.main.asyncAfter(deadline: .now() + baselineDelay) { [weak self] in
                    guard let self, canPublish(self) else { return }
                    self.refreshProcesses(for: [kind], allowsBaselineRetry: false)
                }
            }
        }
        queue.async {
            let rows = sample(includeSystem)
            DispatchQueue.main.async { finish(rows) }
        }
    }

    /// 采样结果仅能发布到启动它的同一轮面板会话。
    static func shouldPublishProcessSample(
        startedAt generation: UInt64,
        current: UInt64,
        hasVisiblePanel: Bool
    ) -> Bool {
        hasVisiblePanel && generation == current
    }

    /// 注册电源状态变化通知:插拔适配器/充电状态翻转时立即重采电池。
    /// 回调在主运行循环触发(与采样定时器同线程),故可直接调 advance,无数据竞争。
    /// C 函数指针回调不能捕获上下文,通过 context 传入 self 的非持有指针。
    private func startPowerSourceMonitoring() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<MonitorStore>.fromOpaque(ctx).takeUnretainedValue().powerSourceDidChange()
        }, context)?.takeRetainedValue() else {
            AppLogger.sampler.warning("Failed to create power source notification run loop source")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        powerSourceRunLoopSource = PowerSourceRunLoopBox(source)
    }

    /// 电源状态变化时立即重采电池,不影响其他模块的既定节奏。
    private func powerSourceDidChange() {
        advance(kinds: [.battery])
    }

    var selectedModule: MonitorModule {
        allModules.first { $0.kind == selectedKind }
            ?? allModules.first
            ?? MonitorModule.placeholder(kind: selectedKind)
    }

    var computeLoadBreakdown: (cpu: Double, gpu: Double, memoryPressure: MemoryPressureLevel) {
        let cpuValue = allModules.first { $0.kind == .cpu }?.value ?? 0
        let gpuValue = allModules.first { $0.kind == .gpu }?.value ?? 0
        let memoryPressure = allModules.first { $0.kind == .memory }?.pressure ?? .unknown
        return (cpuValue, gpuValue, memoryPressure)
    }

    var combinedComputeLoad: Double {
        let breakdown = computeLoadBreakdown
        return ComputeLoadModel.combined(
            cpuValue: breakdown.cpu,
            gpuValue: breakdown.gpu,
            memoryPressure: breakdown.memoryPressure
        )
    }

    var haloRingLoadLevel: MenuBarComputeLoadLevel {
        ComputeLoadModel.loadLevel(for: combinedComputeLoad)
    }

    var menuBarMetricItems: [MenuBarMetricItem] {
        settings.menuBarMetricKinds.map { kind in
            MenuBarMetricItem(kind: kind, value: menuBarMetricValue(for: kind))
        }
    }

    func previewMenuBarMetricItems() -> [MenuBarMetricItem] {
        settings.menuBarMetricKinds.map { kind in
            MenuBarMetricItem(kind: kind, value: previewMenuBarMetricValue(for: kind))
        }
    }

    private func menuBarMetricValue(for kind: MenuBarMetricKind) -> String {
        switch kind {
        case .cpuUsage:
            return MenuBarMetricFormatter.fixedPercentage(moduleValue(.cpu))
        case .gpuUsage:
            return MenuBarMetricFormatter.fixedPercentage(moduleValue(.gpu))
        case .memoryUsage:
            return MenuBarMetricFormatter.fixedPercentage(moduleValue(.memory))
        case .memoryPressure:
            // 连续压力百分比,口径同面板压力曲线(活动监视器压力图)。
            return MenuBarMetricFormatter.fixedPercentage(allModules.first { $0.kind == .memory }?.pressureValue)
        case .memorySwapUsed:
            return MenuBarMetricFormatter.capacity(metricValue("swap-used", in: .memory))
        case .batteryLevel:
            // IOPS 缺失帧显示 " --%"(与数值缺失的既有格式一致),不消费沿用值。
            guard let battery = allModules.first(where: { $0.kind == .battery }), !battery.isPlaceholder else {
                return MenuBarMetricFormatter.fixedPercentage(nil)
            }
            return MenuBarMetricFormatter.fixedPercentage(battery.value)
        case .networkDownload:
            return MenuBarMetricFormatter.throughput(metricValue("download", in: .network), direction: "↓")
        case .networkUpload:
            return MenuBarMetricFormatter.throughput(metricValue("upload", in: .network), direction: "↑")
        case .cpuTemperature:
            return MenuBarMetricFormatter.temperature(metricValue("temperature", in: .cpu))
        case .storageFree:
            return MenuBarMetricFormatter.capacity(metricValue("free", in: .storage))
        case .systemPower:
            return MenuBarMetricFormatter.power(metricValue("power", in: .battery))
        case .fanSpeed:
            // 取多风扇的 max RPM;fans 为空(无风扇 / 未采样)走 unavailable 占位。
            return MenuBarMetricFormatter.fanRPM(fans.map { $0.currentRPM }.max())
        // 分项功耗/总线带宽由采样串行队列推进并发布到模块指标，菜单栏只读
        // 已发布数值：不在主线程触发 IOReport 采样，也消除跨线程共享状态。
        case .gpuPower:
            #if DIRECT_DISTRIBUTION
            return MenuBarMetricFormatter.power(metricValue("gpu-power", in: .battery))
            #else
            return MenuBarMetricFormatter.unavailable
            #endif
        case .memoryBandwidth:
            #if DIRECT_DISTRIBUTION
            return MenuBarMetricFormatter.bandwidth(metricValue("memory-bandwidth", in: .memory))
            #else
            return MenuBarMetricFormatter.unavailable
            #endif
        case .displayRefreshRate:
            // 公开 CG API,沙盒可用,双渠道同源。
            return MenuBarMetricFormatter.refreshRate(DisplayTelemetryReader.readBuiltInRefreshRate())
        case .displayPower:
            #if DIRECT_DISTRIBUTION
            return MenuBarMetricFormatter.displayPower(metricValue("display-power", in: .battery))
            #else
            return MenuBarMetricFormatter.unavailable
            #endif
        }
    }

    private func previewMenuBarMetricValue(for kind: MenuBarMetricKind) -> String {
        switch kind {
        case .cpuUsage:
            "35%"
        case .gpuUsage:
            "34%"
        case .gpuPower:
            "  5W"
        case .memoryUsage:
            "61%"
        case .memoryPressure:
            "23%"
        case .memorySwapUsed:
            "1.2G"
        case .memoryBandwidth:
            "9.4G"
        case .batteryLevel:
            "76%"
        case .networkDownload:
            "↓2.4M"
        case .networkUpload:
            "↑320K"
        case .cpuTemperature:
            " 88°"
        case .storageFree:
            "128G"
        case .displayRefreshRate:
            "120Hz"
        case .displayPower:
            " 1.5W"
        case .systemPower:
            " 12W"
        case .fanSpeed:
            "3200"
        }
    }

    private func moduleValue(_ kind: MonitorKind) -> Double? {
        allModules.first { $0.kind == kind }?.value
    }

    private func metricValue(_ name: String, in kind: MonitorKind) -> Double? {
        guard let module = allModules.first(where: { $0.kind == kind }) else { return nil }
        return Self.numericMetricValue(name, in: module)
    }

    static func numericMetricValue(_ name: String, in module: MonitorModule) -> Double? {
        guard !module.isPlaceholder else { return nil }
        return module.metrics.first { $0.name == name }?.numericValue
    }

    private func advance() {
        let kinds = refreshSchedule.dueKinds(at: Date())
        guard !kinds.isEmpty else {
            return
        }
        advance(kinds: kinds)
    }

    private func advance(kinds: some Sequence<MonitorKind>) {
        let requestedKinds = Set(kinds)
        guard !requestedKinds.isEmpty else {
            return
        }

        if isSampling {
            pendingSampleKinds.formUnion(requestedKinds)
            return
        }

        isSampling = true
        runSampling(kinds: requestedKinds)
    }

    private func runSampling(kinds: Set<MonitorKind>) {
        let previousModules = allModules
        sampler.sampleAsync(kinds: kinds, previousModules: previousModules, on: samplingQueue) { [weak self] result in
            guard let self else { return }
            self.applySamplingResult(result, freshKinds: kinds)
        }
    }

    /// 独立采样器按字段合并发布，风扇与蓝牙不会互相覆盖最新值。
    private func settleAfterExpansion(key: String, _ apply: @escaping @MainActor @Sendable () -> Void) {
        deferUntilExpansionSettles(key: key, apply)
    }

    private func applySamplingResult(_ result: Result<SystemMonitorSnapshot, SamplingError>, freshKinds: Set<MonitorKind>) {
        switch result {
        case .success(let snapshot):
            // 采样缓存和统计立即推进，界面发布独立等待运动收敛。
            allModules = snapshot.modules
            let sampledAt = Date()
            if freshKinds.contains(.memory) || freshKinds.contains(.cpu) {
                let levels = PressureAlertCenter.levels(from: snapshot.modules)
                reportLivePressure.record(
                    memoryLevel: levels.memory, thermalLevel: levels.thermal,
                    freshKinds: freshKinds, at: sampledAt
                )
            }
            allModulesPublisher.send(snapshot.modules)
            if statisticsSamplingActive {
                statisticsRecorder.record(modules: snapshot.modules, fans: fanSampler.fans,
                    freshKinds: freshKinds, at: sampledAt)
            }
            deferUntilExpansionSettles(key: "modules") { [weak self] in
                self?.publishSamplingSuccess()
            }

        case .failure(let error):
            let message = "Sampling failed: \(error.description)"
            AppLogger.sampler.error("\(message, privacy: .public)")
            AppLogStore.shared.error(message, category: "sampler")
        }

        if pendingSampleKinds.isEmpty {
            isSampling = false
        } else {
            let kinds = pendingSampleKinds
            pendingSampleKinds.removeAll()
            runSampling(kinds: kinds)
        }
    }

    /// 应用一次成功采样的结果到发布属性。
    private func publishSamplingSuccess() {
        // 注入风扇模块:仅在 fanAvailable 时插入,位置固定在 GPU 之后、内存之前。
        // FanSampler 独立于 SystemMonitorSampler 管线(读 SMC 而非 Mach),此处
        // 把它的输出合成成 MonitorModule.fan 填入 allModules。
        applyFanModule()
        // 注入蓝牙模块:蓝牙开启即插入(常驻),位置固定在电池之后。
        applyBluetoothModule()
        let newVisibleModules = visibleModules(from: allModules)
        if modules != newVisibleModules {
            modules = newVisibleModules
        }
        updateMenuBarTargetComputeLoad()
        #if DIRECT_DISTRIBUTION
        // Game HUD 快照发布:由 provider 内部依据活跃订阅数与勾选短路,
        // HUD 隐藏(无订阅)或无勾选时无下游开销。
        gameHUDSnapshotProvider.publishIfChanged(enabledIDs: settings.gameHUDEnabledMetricIDs)
        #endif
    }



    private func updateMenuBarTargetComputeLoad() {
        loadAnimator.updateTarget(combinedComputeLoad)
    }

    /// 把 FanSampler 的输出合成成 .fan MonitorModule,插入到 allModules:
    /// - fanAvailable == false:无模块可插入,直接返回(panel 不会显示风扇行)
    /// - fanAvailable == true:替换 allModules 中的 .fan 占位 / 新插入到 GPU 之后、内存之前
    /// 风扇 RPM 历史用 [Double] 装进 samples,供 sparkline 使用。
    private func applyFanModule() {
        // 先读取旧 fan 模块的 RPM 历史(必须在 removeAll 之前,否则丢失累计采样)。
        let previousSamples = allModules.first(where: { $0.kind == .fan })?.samples ?? []
        // 移除已存在的 .fan 占位 / 旧数据
        allModules.removeAll { $0.kind == .fan }
        guard fanAvailable else { return }

        let currentFans = fans
        let maxRPM = currentFans.map(\.currentRPM).max() ?? 0
        // 面板展示带 RPM 单位;菜单栏走 MenuBarMetricFormatter.fanRPM() 不受影响。
        let summary = maxRPM > 0 ? "\(maxRPM) RPM" : "—"
        // 累计 RPM 历史(滚动窗口与 sparklineMaxPoints 对齐)。
        let newSamples = Array((previousSamples + [Double(maxRPM)]).suffix(MonitorConstants.sparklineMaxPoints))

        var fanModule = MonitorModule(
            kind: .fan,
            value: Double(maxRPM),
            summary: summary,
            metrics: [],
            samples: newSamples
        )
        fanModule.fans = currentFans

        // 插入到 GPU 之后、内存之前(若 allModules 中无 GPU/内存则追加到末尾)
        if let gpuIdx = allModules.firstIndex(where: { $0.kind == .gpu }) {
            // 找 GPU 之后的第一个非 fan 项插入(避免重复)
            let insertIdx = allModules[(gpuIdx + 1)...].firstIndex(where: { $0.kind != .fan }) ?? allModules.endIndex
            allModules.insert(fanModule, at: min(insertIdx, allModules.endIndex))
        } else {
            allModules.append(fanModule)
        }
    }

    /// 把 BluetoothBatterySampler 的输出合成成 .bluetooth MonitorModule,插入到
    /// allModules 的电池之后(面板中落在电源行与显示器区之间):
    /// - 蓝牙确认关闭:不插入模块,面板行消失
    /// - 蓝牙开启即常驻(无连接设备时显示未连接状态,与风扇「无硬件才隐藏」的
    ///   门控不同:蓝牙开关是瞬态,隐藏会让用户误以为功能消失)
    /// - 数据源尚未确认(unknown):保留占位行,与其他模块启动期占位一致;
    ///   「尚未确认」不是「已关闭」,按关闭处理会让行在启动竞态下消失又出现
    /// - summary = 未连接状态或设备数,value = 上报电量设备中的最低值(均未上报时为 0,
    ///   severity 已对无电量情形判 calm 不误报)
    private func applyBluetoothModule() {
        allModules.removeAll { $0.kind == .bluetooth }
        guard bluetoothControllerState != .off else { return }

        let isConfirmed = bluetoothControllerState == .on
        let lowestLevel = bluetoothDevices.compactMap(\.batteryLevel).min()
        let summary: String
        if !isConfirmed {
            summary = "--"
        } else if bluetoothDevices.isEmpty {
            summary = String(localized: "bluetooth.summary.none")
        } else {
            summary = String(localized: "bluetooth.summary.count \(bluetoothDevices.count)")
        }

        var bluetoothModule = MonitorModule(
            kind: .bluetooth,
            value: isConfirmed ? Double(lowestLevel ?? 0) : 0,
            summary: summary,
            metrics: [],
            samples: []
        )
        if isConfirmed {
            bluetoothModule.bluetoothDevices = bluetoothDevices
        }

        if let batteryIdx = allModules.firstIndex(where: { $0.kind == .battery }) {
            allModules.insert(bluetoothModule, at: batteryIdx + 1)
        } else {
            allModules.append(bluetoothModule)
        }
    }

    private func visibleModules(from modules: [MonitorModule]) -> [MonitorModule] {
        // 风扇模块仅 fanAvailable 时被 applyFanModule 插入;插入后与其余模块
        // 一致走 settings.visibleKinds 用户开关(设置页可隐藏风扇行)。
        modules.filter { settings.isVisible($0.kind) }
    }
}

enum ComputeLoadModel {
    static func combined(
        cpuValue: Double,
        gpuValue: Double,
        memoryPressure: MemoryPressureLevel = .normal,
        sharpness: Double = MonitorConstants.computeLoadSoftmaxSharpness
    ) -> Double {
        let cpu = min(100, max(0, cpuValue))
        let gpu = min(100, max(0, gpuValue))
        let memory = memoryPressureScore(memoryPressure)
        return softmaxAggregate([cpu, gpu, memory], sharpness: sharpness)
    }

    /// 归一化 LSE（softmax mean）：结果严格落在 [mean, max] 之间。
    /// sharpness(k)→0 趋近均值，→∞ 趋近最大值；体现「多个子系统同时吃紧 = 整体更糟」。
    /// 减去 max 做指数平移以避免溢出。
    static func softmaxAggregate(_ values: [Double], sharpness k: Double) -> Double {
        guard let maxValue = values.max(), !values.isEmpty else {
            return 0
        }
        guard k > 0 else {
            return values.reduce(0, +) / Double(values.count)
        }
        let expSum = values.reduce(0.0) { $0 + exp(k * ($1 - maxValue)) }
        return maxValue + log(expSum / Double(values.count)) / k
    }

    static func memoryPressureScore(_ pressure: MemoryPressureLevel) -> Double {
        switch pressure {
        case .normal:
            return 0
        case .warning:
            return 50
        case .critical:
            return 85
        case .unknown:
            return 0
        }
    }

    static func loadLevel(for load: Double) -> MenuBarComputeLoadLevel {
        // 阈值按 softmax 聚合(k=0.08)的值分布校准：单瓶颈天花板≈86，
        // stressed 从 78 起表示单子系统近满或多个高负载；内存 critical 单独贡献约 71。
        switch load {
        case ..<MonitorConstants.menuBarLoadLevelBoundaries[0]: return .idle
        case ..<MonitorConstants.menuBarLoadLevelBoundaries[1]: return .working
        case ..<MonitorConstants.menuBarLoadLevelBoundaries[2]: return .busy
        default: return .stressed
        }
    }

    static func shouldUpdateMenuBarTarget(
        currentTarget: Double,
        nextTarget: Double,
        threshold: Double = MonitorConstants.menuBarLoadChangeThreshold
    ) -> Bool {
        abs(min(100, max(0, nextTarget)) - min(100, max(0, currentTarget))) >= threshold
            || loadLevel(for: currentTarget) != loadLevel(for: nextTarget)
    }
}

final class MonitorRefreshSchedule {
    let tickInterval: TimeInterval

    private let intervals: [MonitorKind: TimeInterval]
    private var lastRefreshDates: [MonitorKind: Date] = [:]

    init(
        tickInterval: TimeInterval = 1,
        intervals: [MonitorKind: TimeInterval] = [
            .cpu: 1, .gpu: 2, .memory: 3,
            .storage: 10, .network: 1, .battery: 2
        ]
    ) {
        self.tickInterval = tickInterval
        self.intervals = intervals
    }

    func dueKinds(at date: Date) -> [MonitorKind] {
        // 只对采样管线类目排期:风扇/蓝牙由独立采样器驱动(见 samplerBackedCases)。
        let dueKinds = MonitorKind.samplerBackedCases.filter { kind in
            let interval = intervals[kind] ?? tickInterval
            guard let lastRefreshDate = lastRefreshDates[kind] else {
                return true
            }

            return date.timeIntervalSince(lastRefreshDate) >= interval
        }
        markRefreshed(dueKinds, at: date)
        return dueKinds
    }

    func markInitialSample(at date: Date) {
        // 首轮只取得磁盘累计字节，下一次计时器触发时补采一次，之后沿用常规周期。
        markRefreshed(MonitorKind.samplerBackedCases.filter { $0 != .storage }, at: date)
    }

    private func markRefreshed(_ kinds: some Sequence<MonitorKind>, at date: Date) {
        for kind in kinds {
            lastRefreshDates[kind] = date
        }
    }
}
