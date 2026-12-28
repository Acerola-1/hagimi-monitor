import SwiftUI

struct ModuleSettingsView: View {
    let kind: MonitorKind
    @ObservedObject var settings: MonitorSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredMetric: String?
    @State private var trialMetric: String?
    @State private var batteryTab: BatteryPageTab = .health

    /// 与面板同源的调色板,供实时预览卡取令牌。
    private var palette: MonitorPalette {
        MonitorPalette(colorScheme: colorScheme, style: settings.panelStyle)
    }

    /// 内存压力主指标模式:预览行头与「压力」槽位示例随模式切换。
    private var memoryPressureMode: Bool {
        kind == .memory && settings.memoryPrimaryMetric == .pressure
    }

    var body: some View {
        SettingsPage {
            SettingsGroup {
                SettingsRow(title: String(localized: "settings.show-in-panel")) {
                    Toggle(String(localized: "settings.show-in-panel"), isOn: Binding(
                        get: { settings.isVisible(kind) },
                        set: { settings.setVisible($0, for: kind) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
            }

            // 模块关闭后，下方的指标 / 进程 / 重置等选项都失去意义，直接隐藏。
            if settings.isVisible(kind) {
                moduleOptions
            }
        }
        .animation(.default, value: settings.isVisible(kind))
        .onChange(of: batteryTab) { clearPreview() }
        .onChange(of: kind) { clearPreview() }
        .onChange(of: settings.isVisible(kind)) { clearPreview() }
    }

    private func clearPreview() {
        hoveredMetric = nil
        trialMetric = nil
    }

    @ViewBuilder
    private var moduleOptions: some View {
            SettingsGroup(String(localized: "settings.metrics")) {
                // 「默认展开」融入「监测项目」卡:开关决定是否自动摊开,网格决定摊开后显示哪些项,
                // 一张卡承载「展开 →(下列)监测项目」的因果整体。
                SettingsRow(title: String(localized: "settings.expand-by-default")) {
                    Toggle(String(localized: "settings.expand-by-default"), isOn: Binding(
                        get: { settings.isExpandedByDefault(kind) },
                        set: { settings.setExpandedByDefault($0, for: kind) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }

                if PanelHistoryChartStyle.supports(kind) {
                    SettingsDivider()
                    SettingsRow(title: String(localized: "settings.panel.chart-type")) {
                        SettingsChoice(label: String(localized: "settings.panel.chart-type"),
                                       selection: Binding(
                                           get: { settings.panelChartStyle(for: kind) },
                                           set: { settings.setPanelChartStyle($0, for: kind) }
                                       ), items: PanelHistoryChartStyle.allCases, title: { $0.title })
                    }
                }

                if kind == .battery {
                    SettingsDivider()
                    SettingsChoice(label: String(localized: "panel.power-pages"), selection: $batteryTab,
                                   items: BatteryPageTab.previewCases, title: { $0.title })
                        .padding(.top, 10)
                } else if !availableMetrics.isEmpty || PanelHistoryChartStyle.supports(kind) {
                    SettingsDivider()
                }

                if kind == .battery && selectionMetrics.isEmpty {
                    // 供电页无归属可勾指标,给出说明而非空白。
                    Text(String(localized: "settings.battery.tab-no-metrics"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                } else if !selectionMetrics.isEmpty {
                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ], spacing: 6) {
                        ForEach(selectionMetrics) { metric in
                            let isSelected = settings.isMetricEnabled(metric.id, for: kind)
                            let isShelved = metric.id == "power-flow" && PowerFlowArchive.isShelved
                            let canSelect = settings.canEnableMetric(metric.id, for: kind) && !isShelved
                            MetricSelectionRow(
                                title: metric.title,
                                isSelected: isSelected,
                                hovering: hoveredMetric == metric.id,
                                isEnabled: canSelect,
                                tip: metric.tip,
                                lockNote: isShelved ? String(localized: "metric.battery.power-flow.shelved") : nil
                            ) {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                    trialMetric = nil
                                    settings.setMetric(metric.id, enabled: !isSelected, for: kind)
                                }
                            }
                            .onHover { inside in
                                if inside && canSelect {
                                    hoveredMetric = metric.id
                                } else if hoveredMetric == metric.id {
                                    hoveredMetric = nil
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .task(id: hoveredMetric) {
                        trialMetric = nil
                        guard let id = hoveredMetric, !settings.isMetricEnabled(id, for: kind) else { return }
                        // 路过未选项时不打扰，停留后仅在示例中试放，不写入设置。
                        try? await Task.sleep(for: .milliseconds(250))
                        guard !Task.isCancelled, hoveredMetric == id, !settings.isMetricEnabled(id, for: kind) else { return }
                        trialMetric = id
                    }
                }

                // 风扇没有明细勾选项，但图表类型仍需要同源主行预览。
                if !availableMetrics.isEmpty || PanelHistoryChartStyle.supports(kind) {
                    ModuleRowPreview(
                        kind: kind,
                        metrics: previewMetrics,
                        memoryPressureMode: memoryPressureMode,
                        palette: palette,
                        metricOrders: settings.panelOrders,
                        chartStyle: settings.panelChartStyle(for: kind),
                        batteryTab: $batteryTab,
                        highlightedMetric: hoveredMetric,
                        isTrial: trialMetric != nil
                    )
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .padding(.top, selectionMetrics.isEmpty ? 8 : 0)
                }
            }

            if kind == .memory {
                SettingsGroup {
                    SettingsRow(title: String(localized: "settings.memory.primary-metric")) {
                        SettingsChoice(label: String(localized: "settings.memory.primary-metric"),
                                       selection: $settings.memoryPrimaryMetric,
                                       items: MemoryPrimaryMetricPreference.allCases, title: { $0.title })
                    }

                    SettingsDivider()

                    // 内存列表数据源(sysctl + proc_pidinfo)沙盒可用,双渠道均开放设置。
                    SettingsRow(title: String(localized: "settings.show-memory-processes")) {
                        Toggle(String(localized: "settings.show-memory-processes"), isOn: $settings.showMemoryProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    SettingsDivider()

                    SettingsRow(title: String(localized: "settings.memory.show-system-processes")) {
                        Toggle(String(localized: "settings.memory.show-system-processes"), isOn: $settings.memoryShowSystemProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }

            // CPU 列表数据源沙盒可用(直连版走 ps,沙盒版走 TASKINFO 差分),
            // 双渠道均开放设置。
            if kind == .cpu {
                SettingsGroup {
                    SettingsRow(title: String(localized: "settings.show-cpu-processes")) {
                        Toggle(String(localized: "settings.show-cpu-processes"), isOn: $settings.showCPUProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    SettingsDivider()

                    SettingsRow(title: String(localized: "settings.cpu.show-system-processes")) {
                        Toggle(String(localized: "settings.cpu.show-system-processes"), isOn: $settings.cpuShowSystemProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }

            // GPU 进程列表数据源为 IORegistry 只读属性(AGX user client 的
            // AppUsage),沙盒允许,双渠道均可用,故不加 DIRECT_DISTRIBUTION 门控。
            if kind == .gpu {
                SettingsGroup {
                    SettingsRow(title: String(localized: "settings.show-gpu-processes")) {
                        Toggle(String(localized: "settings.show-gpu-processes"), isOn: $settings.showGPUProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    SettingsDivider()

                    SettingsRow(title: String(localized: "settings.gpu.show-system-processes")) {
                        Toggle(String(localized: "settings.gpu.show-system-processes"), isOn: $settings.gpuShowSystemProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }

            // 存储列表依赖 proc_pid_rusage,沙盒下跨进程调用被策略拒绝,
            // App Store 版隐藏存储进程列表设置。
            #if DIRECT_DISTRIBUTION
            if kind == .storage {
                SettingsGroup {
                    SettingsRow(title: String(localized: "settings.show-disk-processes")) {
                        Toggle(String(localized: "settings.show-disk-processes"), isOn: $settings.showDiskProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    SettingsDivider()

                    SettingsRow(title: String(localized: "settings.disk.show-system-processes")) {
                        Toggle(String(localized: "settings.disk.show-system-processes"), isOn: $settings.diskShowSystemProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }
            #endif

            // 网络列表依赖 nettop 私有通道,沙盒下不可用,App Store 版隐藏网络进程列表设置。
            #if DIRECT_DISTRIBUTION
            if kind == .network {
                SettingsGroup {
                    SettingsRow(title: String(localized: "settings.show-network-processes")) {
                        Toggle(String(localized: "settings.show-network-processes"), isOn: $settings.showNetworkProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    SettingsDivider()

                    SettingsRow(title: String(localized: "settings.network.show-system-processes")) {
                        Toggle(String(localized: "settings.network.show-system-processes"), isOn: $settings.networkShowSystemProcesses)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }
            #endif

            // 功率流没有独立开关，归在分页可勾项里（直连版拓扑页、沙盒版健康页）。
            // 封存期间该行置灰并标明开发中，点击不改已保存的勾选。
            // 供电页为固定诊断视图、排名页为固定列表,均不含可勾指标,返回空。
            if PanelOrderCatalog.scopes.contains(where: { $0.moduleKind == kind }) {
                Button(String(localized: "settings.restore-metric-order")) {
                    settings.restoreDefaultMetricOrder(for: kind)
                }
                .compatibleButtonStyle()
                .disabled(!settings.hasCustomMetricOrder(for: kind))
            }

            if #available(macOS 26, *) {
                Button(String(localized: "settings.reset-defaults")) {
                    settings.resetMetrics(for: kind)
                }
                .compatibleButtonStyle()
            } else {
                Button(String(localized: "settings.reset-defaults")) {
                    settings.resetMetrics(for: kind)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(.quaternary.opacity(0.42), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
    }

    private var previewMetrics: [MetricSwitch] {
        availableMetrics.filter { settings.isMetricEnabled($0.id, for: kind) || $0.id == trialMetric }
    }

    /// 选项与预览使用同一排序，隐藏指标保留原位，独立于网格的功率流放在末尾。
    private var selectionMetrics: [MetricSwitch] {
        let scope: PanelOrderScope = kind == .battery ? .battery(batteryTab) : .metrics(kind)
        let available = availableMetrics.filter { kind != .battery || batteryTab.metricNames.contains($0.id) }
        let byID = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
        let ids = settings.orderedPanelIDs(for: scope, available: available.map(\.id))
        return ids.compactMap { byID[$0] } + available.filter { !ids.contains($0.id) }
    }

    /// 监测项目列表与面板实际显示保持一致:压力模式下面板里「压力」槽位
    /// 实际显示「使用率」,列表同步换名;开关仍存储在 pressure id 上,
    /// 两种模式共用同一槽位状态,来回切换不丢设置。
    private var availableMetrics: [MetricSwitch] {
        guard kind == .memory, settings.memoryPrimaryMetric == .pressure else {
            return kind.availableMetrics
        }
        return kind.availableMetrics.map { metric in
            metric.id == "pressure"
                ? MetricSwitch(id: metric.id, title: String(localized: "metric.memory.usage"), isDefault: metric.isDefault)
                : metric
        }
    }
}

private struct MetricSelectionRow: View {
    let title: String
    let isSelected: Bool
    let hovering: Bool
    let isEnabled: Bool
    /// 悬浮说明（如「部分 macOS 27 机型尚不可用」）。nil 时不渲染角标，
    /// 行为与普通行完全一致；角标只作提示，不阻断勾选。
    var tip: String? = nil
    /// 封存说明（如「开发中」）。有值时整行锁定、变淡，勾选原样显示，点击不生效。
    var lockNote: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(isEnabled || lockNote != nil ? .primary : .secondary)

                if let lockNote {
                    Text(lockNote)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let tip {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .help(tip)
                }

                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "plus.circle")
                    .font(.body.weight(.medium))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.045))
                    .overlay {
                        if hovering && isEnabled {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.65))
                        }
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .disabled(!isEnabled)
        .opacity(lockNote == nil ? 1 : 0.45)
        .help(tip ?? "")
    }
}

#if DISPLAY_CONTROL
struct DisplayModuleSettingsView: View {
    @ObservedObject var settings: MonitorSettings

    var body: some View {
        SettingsPage {
            SettingsGroup {
                SettingsRow(title: String(localized: "settings.show-in-panel")) {
                    Toggle(String(localized: "settings.show-in-panel"), isOn: $settings.displayModuleVisible)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                SettingsDivider()
                SettingsRow(
                    title: String(localized: "settings.display.menubar"),
                    subtitle: String(localized: "settings.display.menubar.subtitle")
                ) {
                    Toggle(String(localized: "settings.display.menubar"), isOn: $settings.displayControlMenuBarEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                if settings.displayModuleVisible {
                    SettingsDivider()
                    SettingsRow(title: String(localized: "settings.expand-by-default")) {
                        Toggle(String(localized: "settings.expand-by-default"), isOn: $settings.displayControlsExpandedByDefault)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }

            // 任一显示入口开启时，都可配置共用的控制项和媒体键。
            if settings.displayModuleVisible || settings.displayControlMenuBarEnabled {
                SettingsGroup(String(localized: "settings.controls")) {
                    SettingsRow(title: String(localized: "settings.brightness")) {
                        Toggle(String(localized: "settings.brightness"), isOn: $settings.displayBrightnessControlEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    SettingsDivider()

                    SettingsRow(title: String(localized: "settings.volume")) {
                        Toggle(String(localized: "settings.volume"), isOn: $settings.displayVolumeControlEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    SettingsDivider()

                    SettingsRow(title: String(localized: "settings.contrast")) {
                        Toggle(String(localized: "settings.contrast"), isOn: $settings.displayContrastControlEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }

                MediaKeySettingsSection(
                    settings: settings,
                    permission: AccessibilityPermissionService.shared
                )

                SettingsTip(String(localized: "settings.display.ddc-note"))
            }
        }
        .animation(.default, value: settings.displayModuleVisible)
        .animation(.default, value: settings.displayControlMenuBarEnabled)
    }
}
#else
/// 显示器信息行设置页(App Store 渠道):无控制能力,仅面板可见性开关。
struct DisplayInfoSettingsView: View {
    @ObservedObject var settings: MonitorSettings

    var body: some View {
        SettingsPage {
            SettingsGroup {
                SettingsRow(title: String(localized: "settings.show-in-panel")) {
                    Toggle(String(localized: "settings.show-in-panel"), isOn: $settings.displayModuleVisible)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
        }
    }
}
#endif
