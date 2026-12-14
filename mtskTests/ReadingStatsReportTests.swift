//
//  ReadingStatsReportTests.swift
//  mtskTests
//
//  Unit tests for ReadingStatsViewModel (7-day / 30-day periods, method & book
//  time distribution, percentage allocation, trend insight) and
//  SQLiteReadingStatsRepository.fetchMediaTotals full-table aggregation.
//

import Foundation
import XCTest
@testable import mtsk

@MainActor
final class ReadingStatsReportTests: XCTestCase {
    private func makeTestCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }

    private func makeDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    func testSQLiteMediaTotalsAggregatesAllBooksBeyondTopFiveLimit() async throws {
        let filename = "reading-stats-report-\(UUID().uuidString).sqlite"
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mtsk", isDirectory: true)
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(filename + suffix))
            }
        }

        let database = Database(filename: filename)
        let repository = SQLiteReadingStatsRepository(database: database)
        let calendar = makeTestCalendar()
        let today = makeDate(year: 2026, month: 12, day: 14, calendar: calendar)
        let todayKey = ReadingSessionTiming.dayKey(for: today, calendar: calendar)
        let prevDayKey = ReadingSessionTiming.dayKey(
            for: calendar.date(byAdding: .day, value: -2, to: today)!,
            calendar: calendar
        )
        let oldDayKey = ReadingSessionTiming.dayKey(
            for: calendar.date(byAdding: .day, value: -15, to: today)!,
            calendar: calendar
        )

        // Seed 6 distinct books in the last 7 days + 1 older book outside 7-day window.
        try await repository.addSeconds(3600, bookID: "b1", bookTitle: "山海来信", mediaType: .text, dayKey: todayKey)
        try await repository.addSeconds(1800, bookID: "b2", bookTitle: "旧城新雨", mediaType: .local, dayKey: todayKey)
        try await repository.addSeconds(1500, bookID: "b3", bookTitle: "有声纪事", mediaType: .audiobook, dayKey: prevDayKey)
        try await repository.addSeconds(1200, bookID: "b4", bookTitle: "朗读合集", mediaType: .readAloud, dayKey: prevDayKey)
        try await repository.addSeconds(900, bookID: "b5", bookTitle: "漫游手记", mediaType: .text, dayKey: prevDayKey)
        try await repository.addSeconds(600, bookID: "b6", bookTitle: "画卷奇谈", mediaType: .comic, dayKey: todayKey)
        try await repository.addSeconds(7200, bookID: "b7", bookTitle: "半月前读物", mediaType: .text, dayKey: oldDayKey)

        // Direct repository media totals query for 7-day keys includes b6 (.comic) even though b6 is rank #6!
        let media7 = try await repository.fetchMediaTotals(dayKeys: [prevDayKey, todayKey])
        XCTAssertEqual(media7[.text], 4500)
        XCTAssertEqual(media7[.local], 1800)
        XCTAssertEqual(media7[.audiobook], 1500)
        XCTAssertEqual(media7[.readAloud], 1200)
        XCTAssertEqual(media7[.comic], 600)

        let viewModel = ReadingStatsViewModel(
            repository: repository,
            nowProvider: { today },
            calendar: calendar
        )
        await viewModel.load()

        // 7-day period checks
        XCTAssertEqual(viewModel.selectedPeriod, .sevenDays)
        XCTAssertEqual(viewModel.dailyBars.count, 7)
        XCTAssertEqual(viewModel.todaySeconds, 3600 + 1800 + 600)
        XCTAssertEqual(viewModel.periodTotalSeconds, 9600)
        XCTAssertEqual(viewModel.weekSeconds, 9600)
        XCTAssertEqual(viewModel.dailyAverageSeconds, Int((9600.0 / 7.0).rounded()))
        XCTAssertEqual(viewModel.dateRangeText, "12/8 – 12/14")
        XCTAssertTrue(viewModel.trendSummaryText.contains("近 7 天读了 2 天"))

        // Method distribution merges .text (4500) + .local (1800) = 6300 into 文字阅读,
        // includes 6th-rank comic (600), and percentages sum to 100.
        XCTAssertEqual(viewModel.methodDistribution.count, 4)
        XCTAssertEqual(viewModel.methodDistribution[0].title, "文字阅读")
        XCTAssertEqual(viewModel.methodDistribution[0].seconds, 6300)
        XCTAssertEqual(viewModel.methodDistribution.last?.title, "漫画")
        XCTAssertEqual(viewModel.methodDistribution.last?.seconds, 600)
        XCTAssertEqual(viewModel.methodDistribution.reduce(0) { $0 + $1.percentage }, 100)

        // Book distribution shows top 4 books + "其他书籍" remainder (b5 + b6 = 1500), summing to total & 100%.
        XCTAssertEqual(viewModel.bookDistribution.count, 5)
        XCTAssertEqual(viewModel.bookDistribution.last?.title, "其他书籍")
        XCTAssertEqual(viewModel.bookDistribution.last?.seconds, 1500)
        XCTAssertEqual(viewModel.bookDistribution.reduce(0) { $0 + $1.seconds }, 9600)
        XCTAssertEqual(viewModel.bookDistribution.reduce(0) { $0 + $1.percentage }, 100)

        // Switch to 30-day period: includes b7 (7200s from 15 days ago), preserves weekSeconds as trailing 7 days.
        await viewModel.selectPeriod(.thirtyDays)
        XCTAssertEqual(viewModel.selectedPeriod, .thirtyDays)
        XCTAssertEqual(viewModel.dailyBars.count, 30)
        XCTAssertEqual(viewModel.periodTotalSeconds, 9600 + 7200)
        XCTAssertEqual(viewModel.weekSeconds, 9600)
        XCTAssertEqual(viewModel.methodDistribution[0].seconds, 6300 + 7200)
        XCTAssertEqual(viewModel.methodDistribution.reduce(0) { $0 + $1.percentage }, 100)
    }

    func testPercentageAllocationGuaranteesSum100AndNonZeroTinySlice() {
        let equalThirds = ReadingStatsViewModel.allocatePercentages([100, 100, 100])
        XCTAssertEqual(equalThirds.reduce(0, +), 100)

        // Very small positive slice (1 second out of 10000) still receives at least 1%.
        let skewed = ReadingStatsViewModel.allocatePercentages([9999, 1])
        XCTAssertEqual(skewed, [99, 1])
        XCTAssertEqual(skewed.reduce(0, +), 100)

        XCTAssertEqual(ReadingStatsViewModel.allocatePercentages([]), [])
    }

    func testDurationFormattingAndHeroParts() {
        XCTAssertEqual(ReadingStatsViewModel.heroDurationParts(0), .init(hours: 0, minutes: 0))
        XCTAssertEqual(ReadingStatsViewModel.heroDurationParts(25), .init(hours: 0, minutes: 1))
        XCTAssertEqual(ReadingStatsViewModel.heroDurationParts(3600), .init(hours: 1, minutes: 0))
        XCTAssertEqual(ReadingStatsViewModel.heroDurationParts(6 * 3600 + 18 * 60), .init(hours: 6, minutes: 18))

        XCTAssertEqual(ReadingStatsViewModel.formattedCompactDuration(0), "0 分钟")
        XCTAssertEqual(ReadingStatsViewModel.formattedCompactDuration(30), "1 分钟")
        XCTAssertEqual(ReadingStatsViewModel.formattedCompactDuration(3600), "1 小时")
        XCTAssertEqual(ReadingStatsViewModel.formattedCompactDuration(4200), "1 时 10 分")
    }
}
