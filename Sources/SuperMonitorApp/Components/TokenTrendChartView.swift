import Charts
import SuperMonitorCore
import SwiftUI

/// Native Apple Swift Charts dual-line trend widget + 2×2 USD metric squares + codexbar CLI model pricing bar.
struct TokenTrendChartView: View {
    let provider: AgentProvider
    @Binding var selectedRange: TrendTimeRange
    let tokenSeries: TokenTrendSeries?
    let quotaSamples: [QuotaHistorySample]

    @State private var hoveredBucket: TokenTrendBucket?
    @State private var hoveredSample: QuotaHistorySample?

    private var cacheLineColor: Color {
        switch provider {
        case .codex:       return Color(hex: 0x38BDF8) // Sky cyan against Codex emerald
        case .claude:      return Color(hex: 0x2DD4BF) // Mint teal against Claude terracotta
        case .antigravity: return Color(hex: 0x34D399) // Vibrant emerald against Google Blue
        case .gemini:      return Color(hex: 0xC084FC) // Violet for Weekly %
        }
    }

    private var primaryLineColor: Color {
        switch provider {
        case .antigravity: return Color(hex: 0x4285F4) // Google Blue
        case .codex:       return Color(hex: 0x10B981) // Codex Emerald
        case .claude:      return Color(hex: 0xE07A5F) // Claude Terracotta
        case .gemini:      return Color(hex: 0x60A5FA) // Gemini Azure (5h %)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 1. Dual-line Swift Chart card
            AppleInnerTile(cornerRadius: 16, padding: 13) {
                VStack(alignment: .leading, spacing: 9) {
                    headerRow

                    if provider == .gemini {
                        geminiQuotaTrendSection
                    } else {
                        tokenDualLineSection
                    }
                }
            }

            // 2. 2×2 Apple Glass Metric Squares + codexbar CLI Model Pricing Reference (for token-based providers)
            if provider != .gemini {
                let series = tokenSeries ?? TokenTrendSeries(provider: provider, range: selectedRange, buckets: [])
                tokenMetricsGrid(series: series)
                codexBarPricingCard(rates: series.modelRates)
            }
        }
    }

    // MARK: - Header + 30m / 1h / 24h / 7d / 30d Range Switcher

    private var headerRow: some View {
        HStack(spacing: 6) {
            Text(provider == .gemini ? "额度消耗趋势" : "Token 消耗趋势")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(ShadcnTokens.foreground)

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                ForEach(TrendTimeRange.allCases) { range in
                    let isSelected = range == selectedRange
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                            selectedRange = range
                            hoveredBucket = nil
                            hoveredSample = nil
                        }
                    } label: {
                        Text(range.shortLabel)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium, design: .rounded))
                            .foregroundStyle(isSelected ? ShadcnTokens.foreground : ShadcnTokens.subtleForeground)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 3.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? Color.white.opacity(0.14) : .clear)
                            )
                    }
                    .buttonStyle(ShadcnPressableStyle(pressedScale: 0.92))
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(0.28))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
            )
        }
    }

    // MARK: - 口径 A: Total Tokens + Cache Hit Tokens Dual-Line Chart

    @ViewBuilder
    private var tokenDualLineSection: some View {
        let series = tokenSeries ?? TokenTrendSeries(provider: provider, range: selectedRange, buckets: [])

        // Compact legend + live hover timestamp strip
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Circle().fill(primaryLineColor).frame(width: 6.5, height: 6.5)
                Text("总消耗 Tokens")
                    .font(.system(size: 10.5))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
            }
            HStack(spacing: 5) {
                Circle().fill(cacheLineColor).frame(width: 6.5, height: 6.5)
                Text("命中缓存 Tokens")
                    .font(.system(size: 10.5))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
            }
            Spacer()
            if let hovered = hoveredBucket {
                Text(Self.formatHoverTimestamp(hovered.timestamp, for: selectedRange))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(ShadcnTokens.foreground)
            } else {
                Text("筛选：\(selectedRange.shortLabel)")
                    .font(.system(size: 10))
                    .foregroundStyle(ShadcnTokens.subtleForeground)
            }
        }

        if !series.hasData {
            emptyChartPlaceholder(
                text: "最近 \(selectedRange.shortLabel) 暂无本地 Token 消耗记录"
            )
        } else {
            Chart {
                ForEach(series.buckets) { bucket in
                    AreaMark(
                        x: .value("时间", bucket.timestamp),
                        y: .value("Token", bucket.totalTokens),
                        series: .value("指标", "总消耗")
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [primaryLineColor.opacity(0.22), primaryLineColor.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("时间", bucket.timestamp),
                        y: .value("Token", bucket.totalTokens),
                        series: .value("指标", "总消耗")
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(primaryLineColor)
                    .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))

                    LineMark(
                        x: .value("时间", bucket.timestamp),
                        y: .value("Token", bucket.cachedTokens),
                        series: .value("指标", "命中缓存")
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(cacheLineColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.85, lineCap: .round, lineJoin: .round))
                }

                if let hovered = hoveredBucket {
                    RuleMark(x: .value("时间", hovered.timestamp))
                        .foregroundStyle(Color.white.opacity(0.28))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                    PointMark(
                        x: .value("时间", hovered.timestamp),
                        y: .value("Token", hovered.totalTokens)
                    )
                    .symbolSize(34)
                    .foregroundStyle(primaryLineColor)

                    PointMark(
                        x: .value("时间", hovered.timestamp),
                        y: .value("Token", hovered.cachedTokens)
                    )
                    .symbolSize(30)
                    .foregroundStyle(cacheLineColor)
                }
            }
            .chartLegend(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [2, 3]))
                        .foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel {
                        if let intVal = value.as(Int.self) {
                            Text(Self.formatCompactTokens(intVal))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(ShadcnTokens.subtleForeground)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(Self.formatAxisDate(date, for: selectedRange))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(ShadcnTokens.subtleForeground)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let plotFrame = proxy.plotFrame else { return }
                                let origin = geo[plotFrame].origin
                                let relX = location.x - origin.x
                                if let date: Date = proxy.value(atX: relX) {
                                    hoveredBucket = nearestBucket(to: date, in: series.buckets)
                                }
                            case .ended:
                                hoveredBucket = nil
                            }
                        }
                }
            }
            .frame(height: 116)
        }
    }

    // MARK: - 2×2 Apple Glass Metric Squares (Tokens / Cache Hits / API Value USD / Cache Savings USD)

    @ViewBuilder
    private func tokenMetricsGrid(series: TokenTrendSeries) -> some View {
        let total = hoveredBucket?.totalTokens ?? series.sumTotalTokens
        let cached = hoveredBucket?.cachedTokens ?? series.sumCachedTokens
        let uncached = hoveredBucket?.uncachedTokens ?? series.sumUncachedTokens
        let hitRate = hoveredBucket?.cacheHitRate ?? series.cacheHitRate
        let costUSD = hoveredBucket?.estimatedCostUSD ?? series.sumCostUSD
        let savingsUSD = hoveredBucket?.cacheSavingsUSD ?? series.sumCacheSavingsUSD
        let scopeCaption = hoveredBucket != nil ? "当前悬停时段" : "近 \(selectedRange.shortLabel)"

        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)],
            spacing: 9
        ) {
            metricSquare(
                icon: "flame.fill",
                iconColor: primaryLineColor,
                title: "消耗 Tokens",
                value: Self.formatCompactTokens(total),
                footnote: "非缓存 \(Self.formatCompactTokens(uncached))",
                valueColor: ShadcnTokens.foreground
            )

            metricSquare(
                icon: "bolt.shield.fill",
                iconColor: cacheLineColor,
                title: "命中缓存",
                value: Self.formatCompactTokens(cached),
                footnote: String(format: "命中率 %.1f%%", hitRate * 100),
                valueColor: ShadcnTokens.foreground
            )

            metricSquare(
                icon: "dollarsign.circle.fill",
                iconColor: Color(hex: 0xFBBF24),
                title: "等效 API 价值",
                value: Self.formatUSD(costUSD),
                footnote: "\(scopeCaption) · USD",
                valueColor: Color(hex: 0xFEF08A)
            )

            metricSquare(
                icon: "leaf.fill",
                iconColor: Color(hex: 0x34D399),
                title: "缓存已省金额",
                value: Self.formatUSD(savingsUSD),
                footnote: "对比无缓存全价输入",
                valueColor: Color(hex: 0x6EE7B7)
            )
        }
    }

    private func metricSquare(
        icon: String,
        iconColor: Color,
        title: String,
        value: String,
        footnote: String,
        valueColor: Color
    ) -> some View {
        AppleInnerTile(cornerRadius: 14, padding: 11) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                    Text(title)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(ShadcnTokens.mutedForeground)
                        .lineLimit(1)
                }

                Text(value)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(footnote)
                    .font(.system(size: 9.5))
                    .foregroundStyle(ShadcnTokens.subtleForeground)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Dedicated codexbar CLI Model Pricing Reference Strip

    @ViewBuilder
    private func codexBarPricingCard(rates: [ModelPricingRate]) -> some View {
        let displayRates = rates.isEmpty ? [ModelPricingRate.defaultFallback(for: provider)] : Array(rates.prefix(2))
        let hasCalibrated = displayRates.contains(where: \.isCalibratedFromCodexBar)

        AppleInnerTile(cornerRadius: 13, padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "tag.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(ShadcnTokens.mutedForeground)
                    Text(hasCalibrated ? "codexbar CLI 模型单价" : "参考模型单价")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ShadcnTokens.mutedForeground)
                    Spacer()
                    Text("USD / 1M tokens")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(ShadcnTokens.subtleForeground)
                }

                ForEach(displayRates) { rate in
                    HStack(spacing: 6) {
                        Text(rate.modelName)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(ShadcnTokens.foreground)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer(minLength: 4)

                        Text("入 \(Self.formatRateUSD(rate.inputPerMillionUSD)) · 缓 \(Self.formatRateUSD(rate.cacheReadPerMillionUSD)) · 出 \(Self.formatRateUSD(rate.outputPerMillionUSD))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    // MARK: - Gemini App Quota % Dual-Line Chart (5-hour vs Weekly)

    @ViewBuilder
    private var geminiQuotaTrendSection: some View {
        let latest = hoveredSample ?? quotaSamples.last
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Circle().fill(primaryLineColor).frame(width: 6.5, height: 6.5)
                Text("5h 已用")
                    .font(.system(size: 10.5))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
                Text(latest.map { QuotaFormatters.percent($0.primaryUsedPercent) } ?? "—")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(ShadcnTokens.foreground)
            }
            HStack(spacing: 5) {
                Circle().fill(cacheLineColor).frame(width: 6.5, height: 6.5)
                Text("周已用")
                    .font(.system(size: 10.5))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
                Text(latest?.secondaryUsedPercent.map { QuotaFormatters.percent($0) } ?? "—")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(ShadcnTokens.foreground)
            }
            Spacer()
            if let hovered = hoveredSample {
                Text(Self.formatHoverTimestamp(hovered.timestamp, for: selectedRange))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
            } else {
                Text("\(quotaSamples.count) 点")
                    .font(.system(size: 10))
                    .foregroundStyle(ShadcnTokens.subtleForeground)
            }
        }

        if quotaSamples.count < 2 {
            emptyChartPlaceholder(
                text: "Gemini App 官方不暴露 Token 与定价，已自动记录额度 % 趋势（当前 \(quotaSamples.count) 个采样点）"
            )
        } else {
            Chart {
                ForEach(quotaSamples) { sample in
                    LineMark(
                        x: .value("时间", sample.timestamp),
                        y: .value("已用%", sample.primaryUsedPercent),
                        series: .value("窗口", "5h")
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(primaryLineColor)
                    .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round))

                    if let weekly = sample.secondaryUsedPercent {
                        LineMark(
                            x: .value("时间", sample.timestamp),
                            y: .value("已用%", weekly),
                            series: .value("窗口", "Weekly")
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(cacheLineColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    }
                }

                if let hovered = hoveredSample {
                    RuleMark(x: .value("时间", hovered.timestamp))
                        .foregroundStyle(Color.white.opacity(0.28))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    PointMark(x: .value("时间", hovered.timestamp), y: .value("已用%", hovered.primaryUsedPercent))
                        .symbolSize(32)
                        .foregroundStyle(primaryLineColor)
                    if let weekly = hovered.secondaryUsedPercent {
                        PointMark(x: .value("时间", hovered.timestamp), y: .value("已用%", weekly))
                            .symbolSize(28)
                            .foregroundStyle(cacheLineColor)
                    }
                }
            }
            .chartLegend(.hidden)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .trailing, values: [0, 50, 100]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [2, 3]))
                        .foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel {
                        if let v = value.as(Int.self) {
                            Text("\(v)%")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(ShadcnTokens.subtleForeground)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(Self.formatAxisDate(date, for: selectedRange))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(ShadcnTokens.subtleForeground)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let plotFrame = proxy.plotFrame else { return }
                                let origin = geo[plotFrame].origin
                                let relX = location.x - origin.x
                                if let date: Date = proxy.value(atX: relX) {
                                    hoveredSample = nearestSample(to: date, in: quotaSamples)
                                }
                            case .ended:
                                hoveredSample = nil
                            }
                        }
                }
            }
            .frame(height: 112)
        }

        Text("注：Gemini App 官方不暴露原始 Token 数，无法按 Token 估算美元价值。")
            .font(.system(size: 9.5))
            .foregroundStyle(ShadcnTokens.subtleForeground)
    }

    // MARK: - Helpers & Formatters

    private func emptyChartPlaceholder(text: String) -> some View {
        HStack {
            Spacer()
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(ShadcnTokens.subtleForeground)
                .multilineTextAlignment(.center)
                .padding(.vertical, 24)
                .padding(.horizontal, 12)
            Spacer()
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.18))
        )
    }

    private func nearestBucket(to date: Date, in buckets: [TokenTrendBucket]) -> TokenTrendBucket? {
        buckets.min { abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date)) }
    }

    private func nearestSample(to date: Date, in samples: [QuotaHistorySample]) -> QuotaHistorySample? {
        samples.min { abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date)) }
    }

    static func formatCompactTokens(_ count: Int) -> String {
        if count >= 1_000_000_000 {
            return String(format: "%.2fB", Double(count) / 1_000_000_000)
        }
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000)
        }
        return "\(count)"
    }

    static func formatUSD(_ value: Double) -> String {
        if value >= 1000 {
            return String(format: "$%.0f", value)
        }
        if value >= 100 {
            return String(format: "$%.1f", value)
        }
        if value >= 0.01 || value == 0 {
            return String(format: "$%.2f", value)
        }
        return String(format: "$%.3f", value)
    }

    static func formatRateUSD(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.005 {
            return String(format: "$%.0f", value)
        }
        return String(format: "$%.2f", value)
    }

    private static func formatAxisDate(_ date: Date, for range: TrendTimeRange) -> String {
        switch range {
        case .m30, .h1, .h24:
            return hourMinFormatter.string(from: date)
        case .d7, .d30:
            return monthDayFormatter.string(from: date)
        }
    }

    private static func formatHoverTimestamp(_ date: Date, for range: TrendTimeRange) -> String {
        switch range {
        case .m30, .h1, .h24:
            return hourMinFormatter.string(from: date)
        case .d7:
            return monthDayHourFormatter.string(from: date)
        case .d30:
            return monthDayFormatter.string(from: date)
        }
    }

    private static let hourMinFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f
    }()

    private static let monthDayHourFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()
}
