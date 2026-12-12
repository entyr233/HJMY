//
//  ReadingStatsPage.swift
//  mtsk
//
//  阅读统计 PR2：今日/本周时长、连续阅读天数、近 7 天柱状图、本周常读书籍排行。
//  和「阅读足迹」「设置」同一套系统分组列表语言，不是独立的仪表盘卡片页。
//

import SwiftUI

enum ReadingStatsHomePreference {
    static let key = "home.showReadingStatsTab"
    static let defaultValue = true
}

struct ReadingStatsPage: View {
    @StateObject var viewModel: ReadingStatsViewModel
    var embedsInHome: Bool = false
    var bottomSafeAreaInset: CGFloat = 0

    var body: some View {
        List {
            Section {
                row(title: String(localized: "今日阅读"), value: ReadingStatsViewModel.formattedDuration(viewModel.todaySeconds))
                row(title: String(localized: "本周阅读"), value: ReadingStatsViewModel.formattedDuration(viewModel.weekSeconds))
                row(
                    title: String(localized: "连续阅读"),
                    value: viewModel.streakDays > 0 ? String(localized: "\(viewModel.streakDays) 天") : String(localized: "今天还没开始")
                )
            } header: {
                Text("本周概览")
            }

            if !viewModel.dailyBars.isEmpty {
                Section {
                    WeeklyBarsRow(bars: viewModel.dailyBars)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                } header: {
                    Text("近 7 天时长")
                }
            }

            if viewModel.topBooks.isEmpty {
                if !viewModel.isLoading {
                    Section {
                        Text("本周还没有阅读记录，打开一本书读一读就会出现在这里。")
                            .appFont(size: 13)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    ForEach(Array(viewModel.topBooks.enumerated()), id: \.element.id) { index, book in
                        HStack(spacing: 10) {
                            Text("\(index + 1)")
                                .appFont(size: 12, weight: .semibold)
                                .foregroundStyle(.tertiary)
                                .frame(width: 16, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(book.title)
                                    .appFont(size: 14)
                                    .lineLimit(1)
                                Text(book.mediaType.displayLabel)
                                    .appFont(size: 11)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Text(ReadingStatsViewModel.formattedDuration(book.seconds))
                                .appFont(size: 12)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("本周常读")
                }
            }
        }
        .appReadableListWidth()
        .inkScrollBackground()
        .safeAreaInset(edge: .bottom) {
            if bottomSafeAreaInset > 0 {
                Color.clear.frame(height: bottomSafeAreaInset)
            }
        }
        .modifier(ReadingStatsNavigationChrome(embedsInHome: embedsInHome))
        .task {
            await viewModel.load()
        }
    }

    private func row(title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
        }
    }
}

private struct ReadingStatsNavigationChrome: ViewModifier {
    let embedsInHome: Bool

    func body(content: Content) -> some View {
        if embedsInHome {
            content
        } else {
            content
                .navigationTitle("阅读统计")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// 近 7 天的小柱状图：一行放在 List 的一个 Section 里，不是独立的卡片。
private struct WeeklyBarsRow: View {
    let bars: [ReadingStatsViewModel.DayBar]

    private static let weekdaySymbols = ["一", "二", "三", "四", "五", "六", "日"]

    private var maxSeconds: Int {
        max(bars.map(\.seconds).max() ?? 0, 1)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(bars) { bar in
                VStack(spacing: 4) {
                    GeometryReader { proxy in
                        let fraction = min(max(Double(bar.seconds) / Double(maxSeconds), 0), 1)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(bar.isToday ? InkPaper.accent : InkPaper.fill)
                            .frame(height: max(proxy.size.height * fraction, bar.seconds > 0 ? 3 : 1))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    Text(weekdayLabel(for: bar.date))
                        .appFont(size: 10)
                        .foregroundStyle(bar.isToday ? InkPaper.accent : .secondary)
                }
            }
        }
        .frame(height: 76)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private func weekdayLabel(for date: Date) -> String {
        let weekday = Calendar.current.component(.weekday, from: date)
        // Calendar.weekday: 1=周日…7=周六；换成「一二三四五六日」的下标。
        return Self.weekdaySymbols[(weekday + 5) % 7]
    }

    private var accessibilitySummary: String {
        bars.map { "\(weekdayLabel(for: $0.date)) \(ReadingStatsViewModel.formattedDuration($0.seconds))" }
            .joined(separator: "，")
    }
}
