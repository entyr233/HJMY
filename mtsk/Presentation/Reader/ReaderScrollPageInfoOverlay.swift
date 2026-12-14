//
//  ReaderScrollPageInfoOverlay.swift
//  mtsk
//
//  连续滚动模式与排版实时预览共用的 SwiftUI 页眉/页脚覆盖层。
//  与 UIKit 分页内核（MTSKReadPageViewController）共用同一套 ReaderViewportLayout、
//  ReaderPageHeaderStyle、ReaderPageFooterStyle 与 ReaderPageFooterLayoutMetrics，
//  确保分页、滚动和预览 1:1 一致。
//

import SwiftUI
import UIKit

struct ReaderScrollPageInfoOverlay: View {
    let chapterTitle: String
    let progressText: String
    let visibility: ReaderPageInfoVisibility
    let widgetInsets: ReaderPageWidgetInsets
    let snapshot: ReaderPageInfoSnapshot
    let safeAreaInsets: UIEdgeInsets
    let fontSize: CGFloat
    let textColor: Color
    let viewportLayout: ReaderViewportLayout?
    let ignoresSafeArea: Bool
    let showsAccessibilityIdentifiers: Bool

    init(
        chapterTitle: String,
        progressText: String,
        visibility: ReaderPageInfoVisibility,
        widgetInsets: ReaderPageWidgetInsets,
        snapshot: ReaderPageInfoSnapshot,
        safeAreaInsets: UIEdgeInsets,
        fontSize: CGFloat = 20,
        textColor: Color,
        viewportLayout: ReaderViewportLayout? = nil,
        ignoresSafeArea: Bool = true,
        showsAccessibilityIdentifiers: Bool = true
    ) {
        self.chapterTitle = chapterTitle
        self.progressText = progressText
        self.visibility = visibility
        self.widgetInsets = widgetInsets
        self.snapshot = snapshot
        self.safeAreaInsets = safeAreaInsets
        self.fontSize = fontSize
        self.textColor = textColor
        self.viewportLayout = viewportLayout
        self.ignoresSafeArea = ignoresSafeArea
        self.showsAccessibilityIdentifiers = showsAccessibilityIdentifiers
    }

    init(
        chapterTitle: String,
        chapterPageText: String,
        bookProgressText: String,
        visibility: ReaderPageInfoVisibility,
        widgetInsets: ReaderPageWidgetInsets,
        snapshot: ReaderPageInfoSnapshot,
        safeAreaInsets: UIEdgeInsets,
        fontSize: CGFloat = 20,
        textColor: Color,
        viewportLayout: ReaderViewportLayout? = nil,
        ignoresSafeArea: Bool = true,
        showsAccessibilityIdentifiers: Bool = true
    ) {
        let formattedProgress = ReaderPageInfoText.progress(
            chapterPageText: chapterPageText,
            bookProgressText: bookProgressText,
            visibility: visibility
        )
        self.init(
            chapterTitle: chapterTitle,
            progressText: formattedProgress,
            visibility: visibility,
            widgetInsets: widgetInsets,
            snapshot: snapshot,
            safeAreaInsets: safeAreaInsets,
            fontSize: fontSize,
            textColor: textColor,
            viewportLayout: viewportLayout,
            ignoresSafeArea: ignoresSafeArea,
            showsAccessibilityIdentifiers: showsAccessibilityIdentifiers
        )
    }

    var body: some View {
        Group {
            if ignoresSafeArea {
                overlayContent.ignoresSafeArea()
            } else {
                overlayContent
            }
        }
        .allowsHitTesting(false)
    }

    private var overlayContent: some View {
        GeometryReader { geometry in
            let layout = viewportLayout ?? ReaderViewportLayout(
                bounds: CGRect(origin: .zero, size: geometry.size),
                safeAreaInsets: safeAreaInsets,
                horizontalPadding: 0,
                topMargin: 0,
                bottomMargin: 0,
                widgetInsets: widgetInsets,
                visibility: visibility,
                allowsDoubleColumn: false,
                fontSize: fontSize,
                isScroll: true
            )
            ZStack(alignment: .topLeading) {
                if visibility.showChapterTitle, !chapterTitle.isEmpty, layout.title.width > 0 {
                    headerView(layout: layout)
                }
                if visibility.showsFooter, layout.footer.width > 0, layout.footer.height > 0 {
                    footerView(layout: layout)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private func headerView(layout: ReaderViewportLayout) -> some View {
        let base = Text(chapterTitle)
            .font(Font(visibility.headerStyle.font))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: layout.title.width, height: layout.title.height, alignment: .leading)
            .position(x: layout.title.midX, y: layout.title.midY)
        if showsAccessibilityIdentifiers {
            base.accessibilityIdentifier("reader.page.title")
        } else {
            base
        }
    }

    @ViewBuilder
    private func footerView(layout: ReaderViewportLayout) -> some View {
        let visibleTime: String? = (visibility.showTime && !snapshot.clockText.isEmpty) ? snapshot.clockText : nil
        let validBattery = snapshot.batteryLevel
        let showsBatteryIcon = visibility.showBattery && validBattery != nil
        let visibleBatteryText: String? = (visibility.showBatteryLevel && validBattery != nil)
            ? validBattery.map(ReaderPageInfoText.batteryLevel)
            : nil
        let visibleProgress: String? = (visibility.showsFooterProgress && !progressText.isEmpty) ? progressText : nil

        let metrics = ReaderPageFooterLayoutMetrics.solve(
            availableWidth: layout.footer.width,
            timeText: visibleTime,
            showsBattery: showsBatteryIcon,
            batteryLevelText: visibleBatteryText,
            progressText: visibleProgress,
            style: visibility.footerStyle,
            maximumHeight: layout.footer.height
        )

        if metrics.lineCount > 0 {
            Group {
                if metrics.lineCount == 1 {
                    HStack(alignment: .center, spacing: 0) {
                        if metrics.hasLeading {
                            leadingGroup(
                                timeText: visibleTime,
                                showsBatteryIcon: showsBatteryIcon,
                                batteryLevel: validBattery,
                                batteryLevelText: visibleBatteryText,
                                metrics: metrics
                            )
                        }
                        if metrics.hasLeading && metrics.hasTrailing {
                            Spacer(minLength: metrics.minGroupGap)
                        } else if !metrics.hasLeading && metrics.hasTrailing {
                            Spacer(minLength: 0)
                        }
                        if let visibleProgress {
                            trailingText(visibleProgress, metrics: metrics)
                        }
                    }
                    .frame(width: layout.footer.width, height: layout.footer.height, alignment: .center)
                    .clipped()
                } else {
                    let clampedRowHeight = min(metrics.rowHeight, max(0, (layout.footer.height - metrics.rowSpacing) / 2))
                    VStack(alignment: .leading, spacing: metrics.rowSpacing) {
                        leadingGroup(
                            timeText: visibleTime,
                            showsBatteryIcon: showsBatteryIcon,
                            batteryLevel: validBattery,
                            batteryLevelText: visibleBatteryText,
                            metrics: metrics
                        )
                        .frame(width: layout.footer.width, height: clampedRowHeight, alignment: .leading)

                        if let visibleProgress {
                            trailingText(visibleProgress, metrics: metrics)
                                .frame(width: layout.footer.width, height: clampedRowHeight, alignment: .trailing)
                        }
                    }
                    .frame(width: layout.footer.width, height: layout.footer.height, alignment: .center)
                    .clipped()
                }
            }
            .position(x: layout.footer.midX, y: layout.footer.midY)
        }
    }

    private func leadingGroup(
        timeText: String?,
        showsBatteryIcon: Bool,
        batteryLevel: Float?,
        batteryLevelText: String?,
        metrics: ReaderPageFooterLayoutMetrics
    ) -> some View {
        HStack(alignment: .center, spacing: metrics.itemSpacing) {
            if let timeText {
                Text(timeText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if showsBatteryIcon, let batteryLevel {
                WKJBatteryView(
                    level: Double(max(0, min(1, batteryLevel))),
                    tintColor: textColor,
                    scale: metrics.batteryScale
                )
            }
            if let batteryLevelText {
                Text(batteryLevelText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .font(Font(metrics.leadingFont))
        .foregroundStyle(textColor)
    }

    @ViewBuilder
    private func trailingText(_ text: String, metrics: ReaderPageFooterLayoutMetrics) -> some View {
        let base = Text(text)
            .font(Font(metrics.trailingFont))
            .foregroundStyle(textColor)
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
        if showsAccessibilityIdentifiers {
            base.accessibilityIdentifier("reader.progress")
        } else {
            base
        }
    }
}
