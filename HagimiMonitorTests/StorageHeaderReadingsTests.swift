import AppKit
import Testing
@testable import HagimiMonitorDirect

struct StorageHeaderReadingsTests {
    @Test func diskReadsRawModuleMetricsAndKeepsUnknownDifferentFromZero() {
        var module = MonitorModule(kind: .storage, value: 90, summary: "90%", metrics: [
            MonitorMetric(name: "disk-read-rate", value: "", numericValue: 0),
            MonitorMetric(name: "disk-write-rate", value: "", numericValue: 1_048_576)
        ], samples: [])
        #expect(StorageHeaderReadings.rate(module, key: "disk-read-rate") == "0 B/s")
        #expect(StorageHeaderReadings.rate(module, key: "disk-write-rate") == "1.0 MB/s")
        #expect(StorageHeaderReadings.rate(module, key: "missing") == "—")
        module.isPlaceholder = true
        #expect(StorageHeaderReadings.rate(module, key: "disk-read-rate") == "—")
        #expect(StorageHeaderReadings.rate(module, key: "disk-write-rate") == "—")
    }

    @Test func firstSampleKeepsBothRatesEvenWhenFreeCapacityIsKnown() {
        let module = MonitorModule(kind: .storage, value: 90, summary: "90%", metrics: [
            MonitorMetric(name: "free", value: "128 GB", numericValue: 128_000_000_000),
            MonitorMetric(name: "cumulativeBytesRead", value: "1234"),
            MonitorMetric(name: "cumulativeBytesWritten", value: "5678")
        ], samples: [])
        let read = String(localized: "panel.storage.read")
        let write = String(localized: "panel.storage.write")
        let value = StorageHeaderReadings.accessibilityValue(module, summary: module.summary)
        #expect(value == "90%, \(read) —, \(write) —")
    }

    @Test func invalidReadRateDoesNotHideValidWriteRate() {
        for invalid in [Double.nan, .infinity, -1] {
            let module = MonitorModule(kind: .storage, value: 90, summary: "90%", metrics: [
                MonitorMetric(name: "disk-read-rate", value: "", numericValue: invalid),
                MonitorMetric(name: "disk-write-rate", value: "", numericValue: 1024)
            ], samples: [])
            #expect(StorageHeaderReadings.rate(module, key: "disk-read-rate") == "—")
            #expect(StorageHeaderReadings.rate(module, key: "disk-write-rate") == "1.0 KB/s")
        }
    }

    @MainActor @Test func storageSamplesAgainOnFirstTickThenResumesNormalInterval() {
        let schedule = MonitorRefreshSchedule()
        let start = Date(timeIntervalSince1970: 100)
        schedule.markInitialSample(at: start)
        let firstTick = start.addingTimeInterval(schedule.tickInterval)
        #expect(Set(schedule.dueKinds(at: firstTick)) == [.cpu, .network, .storage])
        #expect(!schedule.dueKinds(at: firstTick.addingTimeInterval(9)).contains(.storage))
        #expect(schedule.dueKinds(at: firstTick.addingTimeInterval(10)).contains(.storage))
    }

    @MainActor @Test func storageHeaderWorstRatesFitSharedPill() {
        let budget = RowHeaderPillMetrics.width - 2 * RowHeaderPillMetrics.horizontalPadding
        for style in [PanelStyle.jetBrains, .enamel] {
            let font = RowHeaderPillMetrics.valueFont(for: style)
            for value in ["1023 B/s", "1024 KB/s", "1024 MB/s", "999 GB/s", "9.9 GB/s", "0 B/s", "—"] {
                let width = (value as NSString).size(withAttributes: [.font: font]).width
                #expect(width <= budget, "\(style.rawValue) \(value) needs \(width)pt, budget \(budget)pt")
            }
        }
    }
}
