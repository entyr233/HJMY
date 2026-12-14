//
//  SQLiteReadingStatsRepository.swift
//  mtsk
//
//  阅读统计 PR2：reading_daily_stats 表的读写。主键是 (day_key, book_id, media_type)，
//  同一天同一本书同一媒介只有一行，心跳用 ON CONFLICT DO UPDATE 把秒数累加上去。
//

import Foundation

struct SQLiteReadingStatsRepository: ReadingStatsRepositoryProtocol {
    private let database: Database

    init(database: Database) {
        self.database = database
    }

    func addSeconds(_ seconds: Int, bookID: String, bookTitle: String, mediaType: ReadingMediaType, dayKey: String) async throws {
        guard seconds > 0 else { return }
        try await database.execute(
            """
            INSERT INTO reading_daily_stats (day_key, book_id, media_type, book_title, seconds, updated_at)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(day_key, book_id, media_type) DO UPDATE SET
                seconds = seconds + excluded.seconds,
                book_title = excluded.book_title,
                updated_at = excluded.updated_at;
            """,
            bindings: [
                .text(dayKey), .text(bookID), .text(mediaType.rawValue), .text(bookTitle),
                .integer(Int64(seconds)), .double(Date().timeIntervalSince1970)
            ]
        )
    }

    func fetchDailyTotals(dayKeys: [String]) async throws -> [String: Int] {
        guard !dayKeys.isEmpty else { return [:] }
        let placeholders = Array(repeating: "?", count: dayKeys.count).joined(separator: ",")
        let rows = try await database.query(
            "SELECT day_key, SUM(seconds) AS total FROM reading_daily_stats WHERE day_key IN (\(placeholders)) GROUP BY day_key;",
            bindings: dayKeys.map(SQLiteValue.text)
        )
        var totals: [String: Int] = [:]
        for row in rows {
            totals[row.string("day_key")] = Int(row.integer("total"))
        }
        return totals
    }

    func fetchBookTotals(dayKeys: [String], limit: Int) async throws -> [ReadingStatsBookTotal] {
        guard !dayKeys.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: dayKeys.count).joined(separator: ",")
        let rows = try await database.query(
            """
            SELECT book_id, media_type, book_title, SUM(seconds) AS total
            FROM reading_daily_stats
            WHERE day_key IN (\(placeholders))
            GROUP BY book_id, media_type
            ORDER BY total DESC
            LIMIT ?;
            """,
            bindings: dayKeys.map(SQLiteValue.text) + [.integer(Int64(max(limit, 0)))]
        )
        return rows.compactMap { row in
            guard let mediaType = ReadingMediaType(rawValue: row.string("media_type")) else { return nil }
            return ReadingStatsBookTotal(
                bookID: row.string("book_id"), bookTitle: row.string("book_title"),
                mediaType: mediaType, seconds: Int(row.integer("total"))
            )
        }
    }

    func fetchMediaTotals(dayKeys: [String]) async throws -> [ReadingMediaType: Int] {
        guard !dayKeys.isEmpty else { return [:] }
        let placeholders = Array(repeating: "?", count: dayKeys.count).joined(separator: ",")
        let rows = try await database.query(
            """
            SELECT media_type, SUM(seconds) AS total
            FROM reading_daily_stats
            WHERE day_key IN (\(placeholders))
            GROUP BY media_type;
            """,
            bindings: dayKeys.map(SQLiteValue.text)
        )
        var totals: [ReadingMediaType: Int] = [:]
        for row in rows {
            guard let mediaType = ReadingMediaType(rawValue: row.string("media_type")) else { continue }
            let seconds = Int(row.integer("total"))
            if seconds > 0 {
                totals[mediaType, default: 0] += seconds
            }
        }
        return totals
    }

    func fetchActiveDayKeys(sinceDayKey: String) async throws -> Set<String> {
        let rows = try await database.query(
            "SELECT DISTINCT day_key FROM reading_daily_stats WHERE day_key >= ? AND seconds > 0;",
            bindings: [.text(sinceDayKey)]
        )
        return Set(rows.map { $0.string("day_key") })
    }
}
