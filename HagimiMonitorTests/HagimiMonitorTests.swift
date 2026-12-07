import Foundation
import Testing
@testable import HagimiMonitorDirect

struct HagimiMonitorTests {

    @Test func monitorSeverityCalculation() {
        #expect(MonitorSeverity.calm != .warning)
        #expect(MonitorSeverity.warning != .critical)
        #expect(MonitorSeverity.critical != .calm)
    }

    @Test func monitorKindIdentification() {
        #expect(MonitorKind.cpu.id == "cpu")
        #expect(MonitorKind.gpu.id == "gpu")
        #expect(MonitorKind.memory.id == "memory")
    }

    @Test func memoryPressureIdentifiersMatchTheirLevels() {
        #expect(MemoryPressureLevel.normal.identifier == "normal")
        #expect(MemoryPressureLevel.warning.identifier == "warning")
        #expect(MemoryPressureLevel.critical.identifier == "critical")
        #expect(MemoryPressureLevel.unknown.identifier == "--")
    }

    @Test func monitorModuleSeverityForCPU() {
        let module = MonitorModule(
            kind: .cpu,
            value: 90,
            summary: "90%",
            metrics: [],
            samples: []
        )
        #expect(module.severity == .critical)
    }

    @Test func batterySeverityUsesRawPowerTypeKey() {
        let module = MonitorModule(
            kind: .battery,
            value: 100,
            summary: "ac-power",
            metrics: [
                MonitorMetric(name: "type", value: "ac-power")
            ],
            samples: []
        )

        #expect(module.severity == .calm)
    }

    @Test func unavailableBatteryModuleStaysCalmRegardlessOfCarriedValue() {
        // 缺失帧的 value 仅用于曲线延续,不得参与阈值/电源状态判定:
        // 低电量值(5 ≤ critical 阈值)也不得把缺失帧报成 critical。
        let module = MonitorModule(
            kind: .battery,
            value: 5,
            summary: "--",
            metrics: [
                MonitorMetric(name: MonitorMetricKey.type, value: MonitorMetricKey.batteryUnavailable)
            ],
            samples: [],
            isPlaceholder: true
        )

        #expect(module.severity == .calm)
    }

    @Test func placeholderMetricNamesAreStableKeys() {
        let module = MonitorModule.placeholder(kind: .cpu)

        #expect(module.metrics.map(\.name) == ["current", "average", "peak"])
    }

    @Test func computeLoadCombinesCPUAndGPU() {
        // softmax 聚合(k=0.08)：落在 [mean, max] 之间，偏向瓶颈
        #expect(abs(ComputeLoadModel.combined(cpuValue: 50, gpuValue: 25) - 38.053992) < 1e-4)
        #expect(abs(ComputeLoadModel.combined(cpuValue: 140, gpuValue: -20) - 86.275730) < 1e-4)
    }

    @Test func computeLoadIncludesMemoryPressure() {
        #expect(ComputeLoadModel.memoryPressureScore(.normal) == 0)
        #expect(ComputeLoadModel.memoryPressureScore(.warning) == 50)
        #expect(ComputeLoadModel.memoryPressureScore(.critical) == 85)
        #expect(ComputeLoadModel.memoryPressureScore(.unknown) == 0)
        #expect(abs(ComputeLoadModel.combined(cpuValue: 50, gpuValue: 25, memoryPressure: .warning) - 45.750142) < 1e-4)
        #expect(abs(ComputeLoadModel.combined(cpuValue: 50, gpuValue: 25, memoryPressure: .critical) - 72.101857) < 1e-4)
    }

    @Test func computeLoadSoftmaxSurfacesSingleBottleneck() {
        // 内存 critical 但 CPU/GPU 空闲：聚合值应进入 busy 区(≥50)，不被均值掩盖
        let load = ComputeLoadModel.combined(cpuValue: 5, gpuValue: 5, memoryPressure: .critical)
        #expect(load >= 50)
        #expect(ComputeLoadModel.loadLevel(for: load) == .busy)
        #expect(ComputeLoadModel.combined(cpuValue: 5, gpuValue: 5, memoryPressure: .normal) < 10)
    }

    @Test func loadLevelThresholdsCalibratedForSoftmax() {
        #expect(ComputeLoadModel.loadLevel(for: 24) == .idle)
        #expect(ComputeLoadModel.loadLevel(for: 25) == .working)
        #expect(ComputeLoadModel.loadLevel(for: 49) == .working)
        #expect(ComputeLoadModel.loadLevel(for: 50) == .busy)
        #expect(ComputeLoadModel.loadLevel(for: 77) == .busy)
        #expect(ComputeLoadModel.loadLevel(for: 78) == .stressed)
        #expect(ComputeLoadModel.loadLevel(for: ComputeLoadModel.combined(cpuValue: 100, gpuValue: 0)) == .stressed)
        #expect(ComputeLoadModel.loadLevel(for: ComputeLoadModel.combined(cpuValue: 70, gpuValue: 0)) == .busy)
    }

    @Test func menuBarTargetIgnoresSmallComputeLoadChanges() {
        #expect(!ComputeLoadModel.shouldUpdateMenuBarTarget(currentTarget: 30, nextTarget: 34.9))
        #expect(ComputeLoadModel.shouldUpdateMenuBarTarget(currentTarget: 30, nextTarget: 35))
        #expect(ComputeLoadModel.shouldUpdateMenuBarTarget(currentTarget: 35, nextTarget: 30))
    }

    @Test func monitorRefreshScheduleTickInterval() {
        let schedule = MonitorRefreshSchedule()
        #expect(schedule.tickInterval == 1.0)
    }

    @Test func networkAddressSummaryFormatsAddresses() {
        #expect(networkAddressSummary(["192.168.1.8"]) == "192.168.1.8")
        #expect(networkAddressSummary(["192.168.1.8", "2001:db8::8"]) == "192.168.1.8, 2001:db8::8")
        #expect(networkAddressSummary([]) == "--")
    }

    @Test func monitorColorSchemeDefaultsToVibrant() {
        let defaults = UserDefaults(suiteName: "HagimiMonitorTests.colorScheme.default")!
        defaults.removePersistentDomain(forName: "HagimiMonitorTests.colorScheme.default")

        let settings = MonitorSettings(defaults: defaults)

        #expect(settings.colorSchemePreference == .vibrant)
    }

    @Test func monitorColorSchemeLoadsPersistedValue() {
        let defaults = UserDefaults(suiteName: "HagimiMonitorTests.colorScheme.persisted")!
        defaults.removePersistentDomain(forName: "HagimiMonitorTests.colorScheme.persisted")
        defaults.set(MonitorColorSchemePreference.balanced.rawValue, forKey: "settings.colorSchemePreference")

        let settings = MonitorSettings(defaults: defaults)

        #expect(settings.colorSchemePreference == .balanced)
    }

    @Test func monitorColorSchemeFallsBackForUnknownValue() {
        let defaults = UserDefaults(suiteName: "HagimiMonitorTests.colorScheme.unknown")!
        defaults.removePersistentDomain(forName: "HagimiMonitorTests.colorScheme.unknown")
        defaults.set("unknown", forKey: "settings.colorSchemePreference")

        let settings = MonitorSettings(defaults: defaults)

        #expect(settings.colorSchemePreference == .vibrant)
    }

    @Test func batteryAvailableMetricsExcludePowerFlowChain() {
        let ids = MonitorKind.battery.availableMetrics.map(\.id)
        // 转换损耗已从可开关指标中移除:功率流图承载功率数据,指标网格只留健康度/循环/温度。
        #expect(!ids.contains("loss"))
        // 功率流数据链(power-in/battery-flow/time-remaining)不是可开关的明细项,
        // 不应出现在指标网格的可选列表里。
        #expect(!ids.contains("power-in"))
        #expect(!ids.contains("battery-flow"))
        #expect(!ids.contains("time-remaining"))
    }

    @Test func mainRowValueToneFollowsComputeStorageMemoryBatteryAndFanRules() {
        let cpuCalm = MonitorModule(kind: .cpu, value: 71, summary: "71%", metrics: [], samples: [])
        let cpuWarn = MonitorModule(kind: .cpu, value: 72, summary: "72%", metrics: [], samples: [])
        let cpuCrit = MonitorModule(kind: .cpu, value: 88, summary: "88%", metrics: [], samples: [])
        #expect(cpuCalm.mainRowValueTone() == .neutral)
        #expect(cpuWarn.mainRowValueTone() == .severity(.warning))
        #expect(cpuCrit.mainRowValueTone() == .severity(.critical))

        let gpuWarn = MonitorModule(kind: .gpu, value: 75, summary: "75%", metrics: [], samples: [])
        #expect(gpuWarn.mainRowValueTone() == .severity(.warning))

        // 存储采用 85% / 95% 阈值，74% 保持中性。
        let storage74 = MonitorModule(kind: .storage, value: 74, summary: "74%", metrics: [], samples: [])
        let storage85 = MonitorModule(kind: .storage, value: 85, summary: "85%", metrics: [], samples: [])
        let storage95 = MonitorModule(kind: .storage, value: 95, summary: "95%", metrics: [], samples: [])
        #expect(storage74.mainRowValueTone() == .neutral)
        #expect(storage85.mainRowValueTone() == .severity(.warning))
        #expect(storage95.mainRowValueTone() == .severity(.critical))

        // 内存压力模式「正常」为 calm 绿；占用率模式跟随压力等级。
        let memNormal = MonitorModule(kind: .memory, value: 80, summary: "80%", metrics: [], samples: [], pressure: .normal)
        let memWarn = MonitorModule(kind: .memory, value: 64, summary: "64%", metrics: [], samples: [], pressure: .warning)
        let memCrit = MonitorModule(kind: .memory, value: 90, summary: "90%", metrics: [], samples: [], pressure: .critical)
        #expect(memNormal.mainRowValueTone(memoryPressureMode: true) == .severity(.calm))
        #expect(memNormal.mainRowValueTone(memoryPressureMode: false) == .neutral)
        #expect(memWarn.mainRowValueTone(memoryPressureMode: true) == .severity(.warning))
        #expect(memWarn.mainRowValueTone(memoryPressureMode: false) == .severity(.warning))
        #expect(memCrit.mainRowValueTone(memoryPressureMode: false) == .severity(.critical))

        // 电池：仅放电时按 20% / 10% 着色，插电充电恢复中性。
        func battery(_ level: Double, status: String) -> MonitorModule {
            MonitorModule(kind: .battery, value: level, summary: "\(Int(level))%", metrics: [
                MonitorMetric(name: MonitorMetricKey.type, value: "battery"),
                MonitorMetric(name: "status", value: status)
            ], samples: [])
        }
        #expect(battery(21, status: "on-battery").mainRowValueTone() == .neutral)
        #expect(battery(20, status: "on-battery").mainRowValueTone() == .severity(.warning))
        #expect(battery(10, status: "on-battery").mainRowValueTone() == .severity(.critical))
        #expect(battery(8, status: "charging").mainRowValueTone() == .neutral)

        // 风扇：停转和常规转速中性，85% maxRPM 进 warning，95% maxRPM 进 critical。
        let fansNormal = [FanInfo(id: 0, name: "Fan #0", currentRPM: 3000, minRPM: 1000, maxRPM: 6000)]
        let fansWarn = [
            FanInfo(id: 0, name: "Left Fan", currentRPM: 1200, minRPM: 1000, maxRPM: 6000),
            FanInfo(id: 1, name: "Right Fan", currentRPM: 5100, minRPM: 1000, maxRPM: 6000)
        ]
        let fansCrit = [FanInfo(id: 0, name: "Fan #0", currentRPM: 5700, minRPM: 1000, maxRPM: 6000)]
        #expect(MonitorModule(kind: .fan, value: 3000, summary: "3000 RPM", metrics: [], samples: [], fans: fansNormal).mainRowValueTone() == .neutral)
        #expect(MonitorModule(kind: .fan, value: 5100, summary: "5100 RPM", metrics: [], samples: [], fans: fansWarn).mainRowValueTone() == .severity(.warning))
        #expect(MonitorModule(kind: .fan, value: 5700, summary: "5700 RPM", metrics: [], samples: [], fans: fansCrit).mainRowValueTone() == .severity(.critical))
    }
}
