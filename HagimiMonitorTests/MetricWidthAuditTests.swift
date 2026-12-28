import AppKit
import Foundation
import Testing
@testable import HagimiMonitorDirect

/// 指标格宽度审计:各语言「标签宽 + 最坏值宽」必须落在该语言判定为
/// 半行的半格预算内。审计口径与渲染一致(字体、间距取 StaticMetricSizing /
/// MetricGridMetrics),数据源是 Localizable.xcstrings 与 auditInventory
/// 登记表。整行/半行的布局决策在 fullRowMetricIDsByLanguage:从某语言
/// 登记中移除条目,该语言立即恢复半行审计——放不下会被拦截,登记即
/// 布局决策。
struct MetricWidthAuditTests {
    private let languages = ["zh-Hans", "en"]

    @Test func expandedReadingsSeparateUnitsWithoutChangingTextValues() {
        func check(_ text: String, name: String, unit: String? = nil, number: String, suffix: String?) {
            let metric = MonitorMetric(name: name, value: text, unit: unit)
            let parts = PanelDetailReading.split(text, metric: metric)
            #expect(parts.number == number)
            #expect(parts.unit == suffix)
        }
        check("22.84 GB", name: "used", number: "22.84", suffix: "GB")
        check("63.9 MB", name: "swap-used", number: "63.9", suffix: "MB")
        check("28.7 GB/s", name: "memory-bandwidth", unit: " GB/s", number: "28.7", suffix: "GB/s")
        check("123 KB/s", name: "download", number: "123", suffix: "KB/s")
        check("46°C", name: "temperature", unit: "°C", number: "46", suffix: "°C")
        check("71%", name: "usage", unit: "%", number: "71%", suffix: nil)
        check("--", name: "power", unit: " W", number: "--", suffix: nil)
        check("Office GB", name: "wifi-ssid", number: "Office GB", suffix: nil)
        #expect(PanelDetailReading.split("1.25 W").unit == "W")
    }

    /// xcstrings 源文件:测试文件位于 HagimiMonitorTests/,仓库根为上两级。
    private let xcstringsURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("HagimiMonitor/Localizable.xcstrings")

    private func localized(_ key: String, _ lang: String) throws -> String {
        let data = try Data(contentsOf: xcstringsURL)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let value = (json?["strings"] as? [String: Any])?[key]
            .flatMap { $0 as? [String: Any] }?["localizations"]
            .flatMap { $0 as? [String: Any] }?[lang]
            .flatMap { $0 as? [String: Any] }?["stringUnit"]
            .flatMap { $0 as? [String: Any] }?["value"]
            .flatMap { $0 as? String }
        #expect(value != nil, "缺少本地化:\(key) [\(lang)]")
        return value ?? "<缺失:\(key)>"
    }

    /// 与渲染同规格的单行文本宽度。
    private func width(_ text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// 值段宽度:数字 + 2pt 间距 + 单位(splitValue 的 HStack spacing)。
    private func valueWidth(_ worst: StaticMetricSizing.WorstValue) -> CGFloat {
        var result = width(worst.number, font: StaticMetricSizing.valueFont)
        if let unit = worst.unit {
            result += 2 + width(unit, font: StaticMetricSizing.unitFont)
        }
        return result
    }

    private let panelWidths: [CGFloat] = [
        CGFloat(MonitorConstants.panelMinWidth),
        CGFloat(MonitorConstants.panelIdealWidth),
        CGFloat(MonitorConstants.panelMaxWidth)
    ]

    private func isHalfRow(
        _ entry: StaticMetricSizing.AuditEntry,
        language: String,
        panelWidth: CGFloat
    ) -> Bool {
        !StaticMetricSizing.isFullRow(kind: entry.kind, name: entry.name, language: language, panelWidth: panelWidth)
    }

    @Test func measuredMetricsFitBudgetInHalfRowLanguages() throws {
        let spacing = StaticMetricSizing.cellHorizontalSpacing

        for panelWidth in panelWidths {
            let budget = StaticMetricSizing.halfCellContentWidth(for: panelWidth)
            for entry in StaticMetricSizing.auditInventory {
                guard case let .measured(worst) = entry.layout else { continue }
                for lang in languages where isHalfRow(entry, language: lang, panelWidth: panelWidth) {
                    let label = try localized(entry.labelKey, lang)
                    let total = width(label, font: StaticMetricSizing.labelFont)
                        + spacing + valueWidth(worst)
                    #expect(total <= budget, """
                    [\(lang) @ \(Int(panelWidth))pt] \(entry.kind.rawValue).\(entry.name) 超预算:\
                    「\(label)」+「\(worst.number)\(worst.unit.map { " \($0)" } ?? "")」\
                    = \(Int(total))pt > \(Int(budget))pt
                    """)
                }
            }
        }
    }

    @Test func enumMetricsFitBudgetInHalfRowLanguages() throws {
        let spacing = StaticMetricSizing.cellHorizontalSpacing

        for panelWidth in panelWidths {
            let budget = StaticMetricSizing.halfCellContentWidth(for: panelWidth)
            for entry in StaticMetricSizing.auditInventory {
                guard case let .enumMeasured(valueKeys) = entry.layout else { continue }
                for lang in languages where isHalfRow(entry, language: lang, panelWidth: panelWidth) {
                    // 最坏值 = 该语言下最长的枚举文案
                    let candidates = try valueKeys.map { try localized($0, lang) }
                    let worst = candidates.max {
                        width($0, font: StaticMetricSizing.valueFont) < width($1, font: StaticMetricSizing.valueFont)
                    } ?? ""
                    let label = try localized(entry.labelKey, lang)
                    var extraWidth: CGFloat = 0
                    if entry.kind == .cpu, entry.name == "thermal-pressure" {
                        extraWidth = valueWidth(StaticMetricSizing.WorstValue(number: "100", unit: "°C")) + 4
                    }
                    let total = width(label, font: StaticMetricSizing.labelFont)
                        + spacing + extraWidth + width(worst, font: StaticMetricSizing.valueFont)
                    #expect(total <= budget, """
                    [\(lang) @ \(Int(panelWidth))pt] \(entry.kind.rawValue).\(entry.name) 超预算:\
                    「\(label)」+「\(worst)」(+merge=\(Int(extraWidth))) = \(Int(total))pt > \(Int(budget))pt
                    """)
                }
            }
        }
    }

    /// 整行登记(结构性 + 各语言)中的每个键都必须有对应的审计条目。
    @Test func registryKeysCoveredByAuditInventory() {
        let auditKeys = Set(StaticMetricSizing.auditInventory.map { "\($0.kind.rawValue).\($0.name)" })
        var registryKeys = StaticMetricSizing.structuralFullRowMetricIDs
        for set in StaticMetricSizing.fullRowMetricIDsByLanguage.values {
            registryKeys.formUnion(set)
        }
        for key in registryKeys {
            #expect(auditKeys.contains(key), "整行登记 \(key) 缺少 auditInventory 条目")
        }
    }

    /// 网格外特殊形态不得出现在任何整行登记中。
    @Test func specialFormEntriesStayOutOfRegistries() {
        for entry in StaticMetricSizing.auditInventory {
            guard case .specialForm = entry.layout else { continue }
            let key = "\(entry.kind.rawValue).\(entry.name)"
            #expect(!StaticMetricSizing.structuralFullRowMetricIDs.contains(key), """
            \(key) 是网格外形态,不应登记结构性整行
            """)
            for (language, set) in StaticMetricSizing.fullRowMetricIDsByLanguage {
                #expect(!set.contains(key), """
                \(key) 是网格外形态,不应出现在 [\(language)] 整行登记
                """)
            }
        }
    }

    /// 所有审计条目的标签键两语齐备(压缩改文案时防漏删)。
    @Test func everyAuditLabelExistsInAllLanguages() throws {
        for entry in StaticMetricSizing.auditInventory {
            for lang in languages {
                _ = try localized(entry.labelKey, lang)
            }
        }
    }

    /// 带标签胶囊把整行宽度留给读数，网络速率与电源功率都不依赖缩放或截断。
    @Test func pillsFitHeaderPillBudget() {
        let availableTextWidth = RowHeaderPillMetrics.width - 2 * RowHeaderPillMetrics.horizontalPadding

        let worstTexts = [
            "1024 KB/s",
            "1024 MB/s",
            "999 MB/s",
            "999 KB/s",
            "9.9 MB/s",
            "1.2 GB/s",
            "188.0 W",
            "188 W",
            "88.8 W",
            "--",
            "0 W"
        ]

        for style in [PanelStyle.jetBrains, .enamel] {
            let pillFont = RowHeaderPillMetrics.valueFont(for: style)
            for text in worstTexts {
                let textWidth = width(text, font: pillFont)
                #expect(textWidth <= availableTextWidth, "主题 \(style.rawValue) 胶囊文本 \(text) 宽度 \(textWidth) 超过预算 \(availableTextWidth)")
            }
        }
    }

    @Test @MainActor func labeledHeaderPillsFitWithoutScaling() throws {
        let budget = RowHeaderPillMetrics.width - 2 * RowHeaderPillMetrics.horizontalPadding
        for style in [PanelStyle.jetBrains, .enamel] {
            let labelFont = RowHeaderPillMetrics.labelFont(for: style)
            let valueFont = RowHeaderPillMetrics.valueFont(for: style)
            for language in languages {
                for key in ["panel.power.input", "panel.power.load", "panel.network.upload", "panel.network.download"] {
                    let label = try localized(key, language)
                    #expect(width(label, font: labelFont) <= budget)
                }
            }
            for value in ["999.9 W", "188.0 W", "13.1 W", "—"] {
                #expect(width(value, font: valueFont) <= budget)
            }
        }
    }

    @Test @MainActor func batteryPowerAndLongestLocalizedEtaFitOriginalBar() throws {
        // 比正式最窄面板再少留一圈外边距，覆盖嵌套宿主与展开区的内衬。
        let barWidth = CGFloat(MonitorConstants.panelMinWidth) - 40
        let percentageFont = NSFont.monospacedSystemFont(ofSize: PowerFlowBatteryMetrics.percentageSize, weight: .bold)
        let statusFont = NSFont.systemFont(ofSize: PowerFlowBatteryMetrics.detailSize)
        let detailFont = NSFont.monospacedDigitSystemFont(ofSize: PowerFlowBatteryMetrics.detailSize, weight: .regular)
        for language in languages {
            let formatter = DateComponentsFormatter()
            formatter.allowedUnits = [.hour, .minute]
            formatter.unitsStyle = .short
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: language)
            formatter.calendar = calendar
            let duration = try #require(formatter.string(from: 9999 * 60))
            let statusKeys = ["battery-state.charging", "panel.power.discharging", "battery-state.maintain", "battery-state.insufficient", "battery-state.ac-power"]
            let etaKeys = ["panel.power-flow.eta-full", "panel.power-flow.eta-empty", "panel.power-flow.direct-supply", "panel.power-flow.optimized-protection", "panel.power-flow.hold-limit", "panel.power-flow.fully-charged"]
            for statusKey in statusKeys {
                let status = try localized(statusKey, language)
                let leftWidth = width("100%", font: percentageFont)
                    + max(width(status, font: statusFont), width("999.9 W", font: detailFont))
                let etaWidth = barWidth - leftWidth - 2 * PowerFlowBatteryMetrics.horizontalPadding
                    - 3 * PowerFlowBatteryMetrics.contentSpacing - PowerFlowBatteryMetrics.spacerWidth
                #expect(etaWidth > 0)
                for etaKey in etaKeys {
                    let text = String(format: try localized(etaKey, language), duration)
                    let bounds = (text as NSString).boundingRect(with: CGSize(width: etaWidth, height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: detailFont])
                    #expect(bounds.height <= PowerFlowDiagram.barHeight - 4,
                        "[\(language)] \(status) + \(text) 在原电池条内无法完整显示")
                }
            }
        }
    }
    @Test func bluetoothComponentsFitMinimumPanelWithChargingAnd100Percent() throws {
        let value = width("100%", font: NSFont.monospacedDigitSystemFont(ofSize: BluetoothComponentSizing.valueSize, weight: .semibold))
            + BluetoothComponentSizing.chargingSize + BluetoothComponentSizing.chargingGap
        #expect(value <= BluetoothComponentSizing.contentWidth)
        for language in languages {
            for key in ["bluetooth.component.left", "bluetooth.component.right", "bluetooth.component.case"] {
                let label = try localized(key, language)
                let required = width(label, font: NSFont.systemFont(ofSize: AccessoryDetailSizing.statusSize, weight: .medium))
                    + BluetoothComponentSizing.symbolSize + BluetoothComponentSizing.symbolLabelGap
                #expect(required <= BluetoothComponentSizing.contentWidth, "部件标题超出三列预算: \(language) \(label)")
            }
        }
    }

    @Test func fanReadingsAndStatusFitMinimumTwoColumnBudget() throws {
        let value = width("99,999", font: NSFont.monospacedDigitSystemFont(ofSize: AccessoryDetailSizing.fanValueSize, weight: .semibold))
            + AccessoryDetailSizing.valueUnitSpacing + width("RPM", font: NSFont.systemFont(ofSize: AccessoryDetailSizing.statusSize, weight: .medium))
        #expect(value <= AccessoryDetailSizing.fanContentWidth)
        for language in languages {
            for key in ["fan.status.stopped", "fan.status.running", "fan.status.warning", "fan.status.fault", "fan.status.unknown"] {
                #expect(width(try localized(key, language), font: NSFont.systemFont(ofSize: AccessoryDetailSizing.statusSize, weight: .medium)) + 8 <= AccessoryDetailSizing.fanContentWidth)
            }
        }
    }

}
