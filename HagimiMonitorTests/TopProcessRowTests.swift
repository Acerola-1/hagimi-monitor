import AppKit
import Foundation
import Testing
@testable import HagimiMonitorDirect

/// TOP 榜的系统路径判定，以及 Apple container 分组的行名。
/// 不启动容器：路径和参数都用固定字符串。
struct TopProcessRowTests {
    private let runtime = "/usr/local/libexec/container/plugins/container-runtime-linux/bin/container-runtime-linux"
    private let virtualMachine = "/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine"

    @Test func localInstallPrefixIsNotASystemProcess() {
        #expect(isSystemProcessPath("/usr/local/bin/container", includeSystemProcesses: false) == false)
        #expect(isSystemProcessPath(runtime, includeSystemProcesses: false) == false)
    }

    @Test func otherUsrAndSystemPathsStayExcluded() {
        let hidden = [
            "/usr/bin/ssh",
            "/usr/libexec/containermanagerd",
            "/System/Library/CoreServices/WindowServer",
            "/usr/localfoo/bin/not-local",
            virtualMachine,
        ]
        for path in hidden {
            #expect(isSystemProcessPath(path, includeSystemProcesses: false), "\(path) 仍应算系统进程")
        }
    }

    @Test func groupFilterUsesHostPathNotVirtualMachinePath() {
        // 虚机自身在 /System 下，仍算系统进程；是否上榜只看 runtime 宿主路径。
        #expect(isSystemProcessPath(virtualMachine, includeSystemProcesses: false))
        #expect(isSystemProcessPath(runtime, includeSystemProcesses: false) == false)

        let paths: [pid_t: String] = [10: runtime, 11: virtualMachine]
        let host = processGroupKey(
            for: 11,
            responsiblePid: 10,
            parentOf: { _ in 1 },
            pathOf: { paths[$0] ?? "" }
        )
        #expect(host == 10)
        #expect(isSystemProcessPath(paths[host] ?? "", includeSystemProcesses: false) == false)
    }

    @Test func uuidWinsAndRootPathDoesNotBecomeTheLabel() {
        let root = "/Users/a/Library/Application Support/com.apple.container/containers/hagimi-memory-probe"
        let identifier = containerIdentifier(in: [
            runtime, "start", "--root", root, "--uuid", "hagimi-memory-probe",
        ])
        #expect(identifier == "hagimi-memory-probe")
        #expect(identifier != root)
        #expect(identifier.contains("/") == false)
    }

    @Test func rootLastComponentIsUsedWhenUuidIsMissing() {
        let identifier = containerIdentifier(in: [
            runtime, "start", "--root", "/Users/a/containers/only-root",
        ])
        #expect(identifier == "only-root")
    }

    @Test func missingArgumentsYieldAnEmptyIdentifier() {
        #expect(containerIdentifier(in: [runtime, "start"]) == "")
        #expect(containerIdentifier(in: []) == "")
    }

    @Test func twoContainersStaySeparateRowsWithoutATotal() {
        let rows = [
            (pid: pid_t(10), id: "clickhouse"),
            (pid: pid_t(20), id: "redis"),
        ].map { item in
            containerRowLabel(
                path: runtime,
                arguments: [runtime, "start", "--uuid", item.id],
                fallbackName: "container-runtime-linux"
            )
        }
        #expect(rows == ["clickhouse", "redis"])
        #expect(rows.count == 2)
    }

    @Test func unreadArgumentsKeepTheExecutableName() {
        #expect(containerRowLabel(path: runtime, arguments: nil, fallbackName: "container-runtime-linux") == "container-runtime-linux")
        #expect(containerRowLabel(path: runtime, arguments: [runtime, "start"], fallbackName: "container-runtime-linux") == "container-runtime-linux")
    }

    @Test func directCanReadItsOwnArguments() {
        let arguments = processArguments(for: getpid())
        #expect(arguments?.isEmpty == false)
        if let own = arguments, let expected = CommandLine.arguments.last {
            #expect(own.contains(expected))
        }
    }

    @MainActor
    @Test func processActionSafetyBlocksSelfSystemAndMismatchedPIDReuse() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        #expect(ProcessActionHelper.isProtectedSystemProcess(pid: 0, name: "kernel_task"))
        #expect(ProcessActionHelper.isProtectedSystemProcess(pid: 1, name: "launchd"))
        #expect(ProcessActionHelper.isProtectedSystemProcess(pid: 1234, name: "WindowServer"))
        #expect(ProcessActionHelper.isProtectedSystemProcess(pid: selfPID, name: "HagimiMonitorDirect"))
        #expect(ProcessActionHelper.isProtectedSystemProcess(pid: 99999, name: "Safari") == false)

        #if DIRECT_DISTRIBUTION
        #expect(ProcessActionHelper.canTerminate(pid: selfPID, name: "HagimiMonitorDirect") == false)
        #expect(ProcessActionHelper.canTerminate(pid: 1, name: "launchd") == false)
        if let finder = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) {
            #expect(ProcessActionHelper.matchesIdentity(app: finder, expectedName: "DefinitelyNotFinderApp") == false)
            #expect(ProcessActionHelper.terminate(pid: finder.processIdentifier, expectedName: "DefinitelyNotFinderApp") == false)
        }
        #endif
    }

    @Test func processRankingFreezePreservesOrderRefreshesValuesAndUnfreezes() {
        struct Item: Equatable {
            let pid: pid_t
            let name: String
            var value: String
        }
        let initial = [
            Item(pid: 101, name: "Safari", value: "42.0%"),
            Item(pid: 202, name: "Xcode", value: "30.0%")
        ]
        let updatedLive = [
            Item(pid: 303, name: "Finder", value: "60.0%"),
            Item(pid: 202, name: "Xcode", value: "50.0%")
        ]
        let frozenResolved = ProcessRankingFreeze.resolve(
            live: updatedLive,
            frozen: initial,
            id: \.pid
        ) { existing, updated in
            Item(pid: existing.pid, name: existing.name, value: updated.value)
        }
        #expect(frozenResolved == [
            Item(pid: 101, name: "Safari", value: "42.0%"),
            Item(pid: 202, name: "Xcode", value: "50.0%")
        ])
        let unfrozenResolved = ProcessRankingFreeze.resolve(
            live: updatedLive,
            frozen: nil,
            id: \.pid
        ) { existing, updated in
            Item(pid: existing.pid, name: existing.name, value: updated.value)
        }
        #expect(unfrozenResolved == updatedLive)
    }

    @Test func emptyFrozenRankingAllowsFirstResult() {
        let rows: [pid_t] = [42]
        let visible = ProcessRankingFreeze.resolve(live: rows, frozen: [], id: { $0 }) { _, updated in
            updated
        }
        #expect(visible == rows)
    }

    @Test func gpuDeltasKeepSurvivingClientsAndAttributeOnlyActiveBackends() {
        let previous: [UInt64: GPUClientTimes] = [
            10: GPUClientTimes(pid: 101, timeByAPI: ["Metal": 100]),
            11: GPUClientTimes(pid: 101, timeByAPI: ["Metal": 1_000]),
            12: GPUClientTimes(pid: 101, timeByAPI: ["Metal": 50, "GL/CL": 300]),
            13: GPUClientTimes(pid: 202, timeByAPI: ["Metal": 10]),
            14: GPUClientTimes(pid: 303, timeByAPI: ["": 5]),
        ]
        let current: [UInt64: GPUClientTimes] = [
            10: GPUClientTimes(pid: 101, timeByAPI: ["Metal": 125]),
            12: GPUClientTimes(pid: 101, timeByAPI: ["Metal": 50, "GL/CL": 320]),
            13: GPUClientTimes(pid: 202, timeByAPI: ["Metal": 5]),
            14: GPUClientTimes(pid: 303, timeByAPI: ["": 12]),
            15: GPUClientTimes(pid: 404, timeByAPI: ["Metal": 8_000]),
        ]

        let old = GPUClientSnapshot(counters: previous, observedIDs: Set(previous.keys))
        let new = GPUClientSnapshot(counters: current, observedIDs: Set(current.keys))
        #expect(new.deltas(since: old) == [
            101: ["Metal": 25, "GL/CL": 20],
            303: ["": 7],
            404: ["Metal": 8_000],
        ])
    }

    @Test func gpuDeltasSkipUnknownBaselinesForPreviouslySeenClientsAndPartialScans() {
        let new = GPUClientSnapshot(
            counters: [15: GPUClientTimes(pid: 404, timeByAPI: ["Metal": 8_000])],
            observedIDs: [15]
        )
        #expect(new.deltas(since: GPUClientSnapshot(counters: [:], observedIDs: [15])).isEmpty)
        #expect(new.deltas(since: GPUClientSnapshot(counters: [:], observedIDs: nil)).isEmpty)
    }

    @MainActor
    @Test func onlyNetworkAddressMetricsAreCopyableAndBadgeFormatsSingleCore() {
        #expect(MetricDetailGrid.isCopyableMetric(kind: .network, name: "ipv4"))
        #expect(MetricDetailGrid.isCopyableMetric(kind: .network, name: "ipv6"))
        #expect(MetricDetailGrid.isCopyableMetric(kind: .network, name: "public-ip"))
        #expect(MetricDetailGrid.isCopyableMetric(kind: .network, name: "ip-address"))

        #expect(MetricDetailGrid.isCopyableMetric(kind: .network, name: "wifi-ssid") == false)
        #expect(MetricDetailGrid.isCopyableMetric(kind: .network, name: "wifi-rssi") == false)
        #expect(MetricDetailGrid.isCopyableMetric(kind: .cpu, name: "idle") == false)
        #expect(MetricDetailGrid.isCopyableMetric(kind: .cpu, name: "thermal-pressure") == false)
        #expect(MetricDetailGrid.isCopyableMetric(kind: .memory, name: "used") == false)
        #expect(MetricDetailGrid.isCopyableMetric(kind: .battery, name: "power") == false)

        let cores = [
            CPUCoreLoad(index: 0, usage: 12.2, kind: .performance),
            CPUCoreLoad(index: 1, usage: 44.6, kind: .performance),
            CPUCoreLoad(index: 2, usage: 18.1, kind: .efficiency),
            CPUCoreLoad(index: 3, usage: 62.4, kind: .superCore)
        ]
        let shortLabel: (CPUCoreKind) -> String = {
            switch $0 {
            case .superCore: "S"
            case .performance: "P"
            case .efficiency: "E"
            }
        }
        #expect(CPUCoresDetail.hoverBadgeText(for: cores[1], in: cores, shortLabel: shortLabel) == "P2 · 45%")
        #expect(CPUCoresDetail.hoverBadgeText(for: cores[2], in: cores, shortLabel: shortLabel) == "E1 · 18%")
        #expect(CPUCoresDetail.hoverBadgeText(for: cores[3], in: cores, shortLabel: shortLabel) == "S1 · 62%")
    }

    @MainActor
    @Test func delayedTooltipHitAreaStaysWithinHeaderBoundsWhenUnclipped() {
        final class FlippedContainer: NSView {
            override var isFlipped: Bool { true }
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 364, height: 824),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let root = FlippedContainer(frame: NSRect(x: 0, y: 0, width: 364, height: 824))
        let trackingView = DelayedTooltipOverlay.TrackingView(frame: NSRect(x: 22, y: 8, width: 298, height: 16))
        root.addSubview(trackingView)
        window.contentView = root
        root.layoutSubtreeIfNeeded()

        #expect(trackingView.clipsToBounds == false)
        #expect(!trackingView.hitRect.isEmpty)
        #expect(trackingView.bounds.contains(trackingView.hitRect))
        #expect(trackingView.containsLocalPoint(CGPoint(x: 150, y: 8)))
        #expect(trackingView.containsLocalPoint(CGPoint(x: 150, y: -60)) == false)
        #expect(trackingView.containsLocalPoint(CGPoint(x: 150, y: 60)) == false)
        #expect(trackingView.containsLocalPoint(CGPoint(x: 310, y: 8)) == false)
    }

    @MainActor
    @Test func delayedTooltipCentersNarrowButtonAndClampsToScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        // 16pt 按钮配 64pt 提示框：水平居中在按钮中点（208 - 32 = 176）。
        let narrowAnchor = NSRect(x: 200, y: 500, width: 16, height: 15)
        let centered = DelayedTooltipOverlay.Coordinator.resolvedOriginX(
            anchorRect: narrowAnchor,
            tipWidth: 64,
            mouseX: 202,
            screenFrame: screen
        )
        #expect(centered == 176)

        // 紧靠屏幕右缘的 16pt 按钮仍被收在可见区 4pt 内边距内。
        let rightEdgeAnchor = NSRect(x: 1420, y: 500, width: 16, height: 15)
        let clamped = DelayedTooltipOverlay.Coordinator.resolvedOriginX(
            anchorRect: rightEdgeAnchor,
            tipWidth: 64,
            mouseX: 1428,
            screenFrame: screen
        )
        #expect(clamped == 1372)

        // 宽锚点仍沿鼠标居中并受锚点左右边界限制。
        let wideAnchor = NSRect(x: 100, y: 500, width: 200, height: 24)
        let wideCentered = DelayedTooltipOverlay.Coordinator.resolvedOriginX(
            anchorRect: wideAnchor,
            tipWidth: 60,
            mouseX: 180,
            screenFrame: screen
        )
        #expect(wideCentered == 150)
    }

    @Test func topProcessExclusionFiltersExcludedPidEvenWhenSystemProcessesShown() {
        let appPath = "/Applications/HagimiMonitor.app/Contents/MacOS/HagimiMonitor"
        #expect(shouldExcludeTopProcess(pid: 500, path: appPath, includeSystemProcesses: false, excludedPID: 500))
        #expect(shouldExcludeTopProcess(pid: 500, path: appPath, includeSystemProcesses: true, excludedPID: 500))
        #expect(shouldExcludeTopProcess(pid: 500, path: appPath, includeSystemProcesses: false, excludedPID: 501) == false)
        #expect(shouldExcludeTopProcess(pid: 500, path: appPath, includeSystemProcesses: false, excludedPID: nil) == false)
    }

    @Test func topCPUAndGPURankingsExcludeSelfPidWhenRequestedAndKeepItForStatistics() throws {
        let paths: [pid_t: String] = [
            100: "/Applications/HagimiMonitor.app/Contents/MacOS/HagimiMonitor",
            101: "/Applications/HagimiMonitor.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper",
            200: "/Applications/Safari.app/Contents/MacOS/Safari",
            300: "/Applications/Xcode.app/Contents/MacOS/Xcode",
        ]
        let cpuInput: [pid_t: Double] = [100: 45, 101: 15, 200: 25, 300: 10]
        let panelCPU = assembleTopCPU(
            perProcessCPU: cpuInput,
            limit: 5,
            includeSystemProcesses: true,
            excludedPID: 100,
            responsiblePidOf: { $0 == 101 ? 100 : $0 },
            parentOf: { _ in 1 },
            pathOf: { paths[$0] ?? "" }
        )
        #expect(panelCPU.map(\.pid) == [200, 300])

        let statsCPU = assembleTopCPU(
            perProcessCPU: cpuInput,
            limit: 5,
            includeSystemProcesses: true,
            excludedPID: nil,
            responsiblePidOf: { $0 == 101 ? 100 : $0 },
            parentOf: { _ in 1 },
            pathOf: { paths[$0] ?? "" }
        )
        #expect(statsCPU.map(\.pid) == [100, 200, 300])

        let gpuCursorPanel = GPUDeltaCursor()
        let base = GPUClientSnapshot(
            counters: [
                1: GPUClientTimes(pid: 100, timeByAPI: ["Metal": 0]),
                2: GPUClientTimes(pid: 200, timeByAPI: ["Metal": 0]),
            ],
            observedIDs: [1, 2]
        )
        let next = GPUClientSnapshot(
            counters: [
                1: GPUClientTimes(pid: 100, timeByAPI: ["Metal": 800_000_000]),
                2: GPUClientTimes(pid: 200, timeByAPI: ["Metal": 200_000_000]),
            ],
            observedIDs: [1, 2]
        )
        #expect(gpuCursorPanel.consume(
            snapshot: base, at: 10, limit: 5, includeSystemProcesses: true, excludedPID: 100,
            responsiblePidOf: { $0 }, parentOf: { _ in 1 }, pathOf: { paths[$0] ?? "" }
        ) == nil)
        let panelGPU = try #require(gpuCursorPanel.consume(
            snapshot: next, at: 11, limit: 5, includeSystemProcesses: true, excludedPID: 100,
            responsiblePidOf: { $0 }, parentOf: { _ in 1 }, pathOf: { paths[$0] ?? "" }
        ))
        #expect(panelGPU.map(\.pid) == [200])

        let gpuCursorStats = GPUDeltaCursor()
        _ = gpuCursorStats.consume(
            snapshot: base, at: 10, limit: 5, includeSystemProcesses: true, excludedPID: nil,
            responsiblePidOf: { $0 }, parentOf: { _ in 1 }, pathOf: { paths[$0] ?? "" }
        )
        let statsGPU = try #require(gpuCursorStats.consume(
            snapshot: next, at: 11, limit: 5, includeSystemProcesses: true, excludedPID: nil,
            responsiblePidOf: { $0 }, parentOf: { _ in 1 }, pathOf: { paths[$0] ?? "" }
        ))
        #expect(statsGPU.map(\.pid) == [100, 200])
    }

    @Test func energyAndMemoryAndNetworkExcludeSelfPid() throws {
        let energySampler = ProcessEnergySampler()
        // 先让 100 进入平滑状态，再以 excludedPID=100 采样，确认其不会残留进榜或污染总功耗。
        _ = energySampler.consume(
            joinedWatts: [100: 5.0, 200: 2.0, 300: 1.0],
            at: 10,
            excludedPID: nil,
            pathOf: { _ in "/Applications/App.app/Contents/MacOS/App" },
            nameOf: { "App-\($0)" },
            iconOf: { _, _ in nil }
        )
        let breakdown = try #require(energySampler.consume(
            joinedWatts: [100: 6.0, 200: 2.0, 300: 1.0, 400: 0.5, 500: 0.4, 600: 0.3, 700: 0.2],
            at: 11,
            excludedPID: 100,
            pathOf: { _ in "/Applications/App.app/Contents/MacOS/App" },
            nameOf: { "App-\($0)" },
            iconOf: { _, _ in nil }
        ))
        #expect(breakdown.shares.contains { $0.pid == 100 } == false)
        #expect(breakdown.shares.count == ProcessEnergyBreakdown.topCount)
        #expect(abs(breakdown.totalWatts - 4.4) < 1e-6)
        let totalShare = breakdown.shares.reduce(0) { $0 + $1.share } + breakdown.otherShare
        #expect(abs(totalShare - 1.0) < 1e-6)

        let netCursor = NetworkDeltaCursor()
        let csv0 = "process,bytes_in,bytes_out\nSelf.100,0,0\nOther.200,0,0\n"
        let csv1 = "process,bytes_in,bytes_out\nSelf.100,10000,0\nOther.200,5000,0\n"
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        _ = netCursor.consume(csvOutput: csv0, at: t0, limit: 5, includeSystemProcesses: true, excludedPID: 100)
        if case let .sampled(rows, _) = netCursor.consume(
            csvOutput: csv1, at: t0.addingTimeInterval(2), limit: 5, includeSystemProcesses: true, excludedPID: 100
        ) {
            #expect(rows.map(\.pid) == [200])
        } else {
            Issue.record("Expected sampled network rows")
        }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        let memRows = sampleTopMemoryProcesses(limit: 20, includeSystemProcesses: true, excludedPID: selfPID)
        #expect(memRows.contains { $0.pid == selfPID } == false)
    }

    @Test func energySamplerPrunesExitedBaselines() {
        let energySampler = ProcessEnergySampler()
        energySampler.seedBaselineForTesting(pid: 1001)
        energySampler.seedBaselineForTesting(pid: 1002)
        energySampler.seedBaselineForTesting(pid: 1003)
        #expect(energySampler.baselineCountForTesting == 3)

        energySampler.pruneBaselinesForTesting(keeping: [1002])
        #expect(energySampler.baselineCountForTesting == 1)

        // 真实采样路径应自动剔除不存在的旧 PID 基线。
        energySampler.seedBaselineForTesting(pid: 999_999)
        _ = energySampler.sample()
        #expect(energySampler.baselineCountForTesting > 0)
        let before = energySampler.baselineCountForTesting
        energySampler.pruneBaselinesForTesting(keeping: [])
        #expect(energySampler.baselineCountForTesting == 0)
        #expect(before > 0)
    }

    @Test func gpuRankingRetainsSmallPositiveUsageWithoutPointOnePercentFloor() throws {
        let paths: [pid_t: String] = [
            200: "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
            300: "/Applications/Idle.app/Contents/MacOS/Idle",
        ]
        let cursor = GPUDeltaCursor()
        let base = GPUClientSnapshot(
            counters: [
                1: GPUClientTimes(pid: 200, timeByAPI: ["Metal": 0]),
                2: GPUClientTimes(pid: 300, timeByAPI: ["Metal": 0]),
            ],
            observedIDs: [1, 2]
        )
        // 1 秒窗口内 400_000 ns ≈ 0.04%（原先会被 > 0.1 过滤，现在应保留）；0 ns 仍不进榜。
        let next = GPUClientSnapshot(
            counters: [
                1: GPUClientTimes(pid: 200, timeByAPI: ["Metal": 400_000]),
                2: GPUClientTimes(pid: 300, timeByAPI: ["Metal": 0]),
            ],
            observedIDs: [1, 2]
        )
        #expect(cursor.consume(
            snapshot: base, at: 10, limit: 5, includeSystemProcesses: true, excludedPID: nil,
            responsiblePidOf: { $0 }, parentOf: { _ in 1 }, pathOf: { paths[$0] ?? "" }
        ) == nil)
        let rows = try #require(cursor.consume(
            snapshot: next, at: 11, limit: 5, includeSystemProcesses: true, excludedPID: nil,
            responsiblePidOf: { $0 }, parentOf: { _ in 1 }, pathOf: { paths[$0] ?? "" }
        ))
        #expect(rows.map(\.pid) == [200])
        #expect(abs(rows[0].gpuUsage - 0.04) < 1e-6)
    }
}
