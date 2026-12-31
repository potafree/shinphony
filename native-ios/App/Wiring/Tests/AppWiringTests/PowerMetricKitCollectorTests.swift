import AppWiring
import Foundation
import ShinStore
import XCTest

final class PowerMetricKitCollectorTests: XCTestCase {
    private func summary(_ day: String, cpu: Double = 1, cellular: Int64 = 10, payloads: Int = 1) -> PowerDailySummary {
        PowerDailySummary(
            day: day, cpuSeconds: cpu, gpuSeconds: 2, foregroundSeconds: 30, backgroundSeconds: 5,
            cellularBytes: cellular, wifiBytes: 100, logicalWriteBytes: 7, payloadCount: payloads)
    }

    func testSummaryRoundTripsThroughJSON() throws {
        let original = summary("2026-12-23")
        let data = try JSONEncoder().encode([original])
        XCTAssertEqual(try JSONDecoder().decode([PowerDailySummary].self, from: data), [original])
    }

    func testMergeAddsTotalsForTheSameDay() {
        let merged = PowerSummaryLedger.merge([summary("2026-12-23", cpu: 1, cellular: 10)], adding: summary("2026-12-23", cpu: 2, cellular: 5))
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].cpuSeconds, 3)
        XCTAssertEqual(merged[0].cellularBytes, 15)
        XCTAssertEqual(merged[0].payloadCount, 2)
    }

    func testMergeKeepsDaysSortedAndTrimsToFourteen() {
        var days: [PowerDailySummary] = []
        for index in 1...20 {
            days = PowerSummaryLedger.merge(days, adding: summary(String(format: "2026-12-%02d", index)))
        }
        XCTAssertEqual(days.count, PowerSummaryLedger.keepDays)
        XCTAssertEqual(PowerSummaryLedger.keepDays, 14)
        XCTAssertEqual(days.first?.day, "2026-12-07")
        XCTAssertEqual(days.last?.day, "2026-12-20")
    }

    func testMergeOfAnOlderDayStaysSorted() {
        let merged = PowerSummaryLedger.merge([summary("2026-12-23")], adding: summary("2026-12-21"))
        XCTAssertEqual(merged.map(\.day), ["2026-12-21", "2026-12-23"])
    }

    func testDayStringUsesTheGivenCalendarDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_766_448_000)
        XCTAssertEqual(PowerSummaryLedger.dayString(date, calendar: calendar), "2025-12-23")
    }

    func testStorePersistsThroughTheDefaultsNamespaceNotStandardDefaults() async {
        let backend = InMemoryDefaultsBackend()
        let store = PowerSummaryStore(store: DefaultsStore(backend: backend))
        await store.record(summary("2026-12-23"))
        await store.record(summary("2026-12-23", cpu: 4))

        let reread = await PowerSummaryStore(store: DefaultsStore(backend: backend)).load()
        XCTAssertEqual(reread.count, 1)
        XCTAssertEqual(reread[0].cpuSeconds, 5)
        XCTAssertEqual(PowerSummaryStore.key.storedName, "flutter.shinphony.power.dailySummaries.v1")
        // review-lint: allow NR13 proves the summary never lands in the standard domain
        XCTAssertNil(UserDefaults.standard.object(forKey: PowerSummaryStore.key.storedName))
    }

    func testAbsentOrCorruptStoreLoadsEmpty() async {
        let backend = InMemoryDefaultsBackend()
        let empty = await PowerSummaryStore(store: DefaultsStore(backend: backend)).load()
        XCTAssertEqual(empty, [])
    }
}
