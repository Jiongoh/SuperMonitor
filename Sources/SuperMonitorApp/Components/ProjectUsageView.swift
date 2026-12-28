import AppKit
import SuperMonitorCore
import SwiftUI

/// In-place Apple-glass per-project token & USD cost ranking view.
/// Aggregates Antigravity, Codex, and Claude local logs into unified projects with stacked multi-agent bars
/// and expandable cache hit rate & cache savings details.
struct ProjectUsageView: View {
    @ObservedObject var store: MonitorStore
    var onBack: () -> Void

    @State private var expandedProjectIDs: Set<String> = []
    @State private var showUnattributedDetail = false

    private var report: ProjectUsageReport {
        store.projectUsageReport
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerRow
            filterCard
            summaryCard

            if store.isLoadingProjectUsage && !report.hasData {
                loadingPlaceholder
            } else if !report.hasData {
                emptyStateCard
            } else {
                VStack(spacing: 8) {
                    ForEach(report.projects) { entry in
                        projectRowCard(entry)
                    }

                    if let unattributed = report.unattributed {
                        unattributedCard(unattributed)
                    }
                }
            }

            Text("数据来自本地日志只读汇总，覆盖 Antigravity / Codex / Claude（不含 Gemini App）。")
                .font(.system(size: 9.5))
                .foregroundStyle(ShadcnTokens.subtleForeground)
                .padding(.horizontal, 4)
        }
        .onAppear {
            Task { await store.refreshProjectUsage() }
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("返回")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(ShadcnTokens.foreground)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
            }
            .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))

            Text("项目消耗统计")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(ShadcnTokens.foreground)

            Spacer()

            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                    store.projectUsageSortMode = store.projectUsageSortMode.toggled
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(store.projectUsageSortMode.displayName)
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(ShadcnTokens.foreground)
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                )
            }
            .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))
            .help("切换排序依据：按总 Token 或按等效 USD 费用")
        }
    }

    // MARK: - Time Range & Provider Filters

    private var filterCard: some View {
        AppleInnerTile(cornerRadius: 14, padding: 10) {
            VStack(spacing: 8) {
                // Row 1: 24h / 7d / 30d / 全部
                HStack(spacing: 3) {
                    ForEach(ProjectUsageTimeRange.allCases) { range in
                        let selected = store.projectUsageRange == range
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                store.projectUsageRange = range
                            }
                        } label: {
                            Text(range.shortLabel)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? ShadcnTokens.foreground : ShadcnTokens.mutedForeground)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(selected ? Color.white.opacity(0.14) : .clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2.5)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.black.opacity(0.28))
                )

                // Row 2: 汇总 / Antigravity / Codex / Claude
                HStack(spacing: 4) {
                    ForEach(ProjectUsageProviderFilter.allCases) { filter in
                        let selected = store.projectUsageFilter == filter
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                store.projectUsageFilter = filter
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if let provider = filter.targetProvider {
                                    Circle()
                                        .fill(providerBarColor(provider))
                                        .frame(width: 5.5, height: 5.5)
                                }
                                Text(filter.displayName)
                                    .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .foregroundStyle(selected ? ShadcnTokens.foreground : ShadcnTokens.mutedForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? Color.white.opacity(0.12) : Color.white.opacity(0.03))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(
                                        selected ? Color.white.opacity(0.18) : Color.white.opacity(0.06),
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .buttonStyle(ShadcnPressableStyle(pressedScale: 0.96))
                    }
                }
            }
        }
    }

    // MARK: - Grand Total Summary Strip

    private var summaryCard: some View {
        HStack(spacing: 8) {
            AppleInnerTile(cornerRadius: 13, padding: 11) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4.5) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(hex: 0xFB923C))
                        Text("总消耗 Tokens")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                    }
                    Text(Self.formatCompactTokens(report.grandTotalTokens))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(ShadcnTokens.foreground)
                    Text("\(report.projects.count) 个项目 · \(store.projectUsageRange.shortLabel)")
                        .font(.system(size: 9.5))
                        .foregroundStyle(ShadcnTokens.subtleForeground)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            AppleInnerTile(cornerRadius: 13, padding: 11) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4.5) {
                        Image(systemName: "dollarsign.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(hex: 0xFACC15))
                        Text("等效 API 价值")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                    }
                    Text(Self.formatUSD(report.grandTotalCostUSD))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color(hex: 0xFDE047))
                    Text("缓存省 \(Self.formatUSD(report.grandTotalCacheSavingsUSD))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color(hex: 0x4ADE80).opacity(0.9))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Ranked Project Row Card

    private func projectRowCard(_ entry: ProjectUsageEntry) -> some View {
        let isExpanded = expandedProjectIDs.contains(entry.id)
        let relativeFill = relativeBarRatio(for: entry)

        return AppleInnerTile(cornerRadius: 13, padding: 11) {
            VStack(alignment: .leading, spacing: 7) {
                // Clickable top summary region
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        if isExpanded {
                            expandedProjectIDs.remove(entry.id)
                        } else {
                            expandedProjectIDs.insert(entry.id)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color(hex: 0x60A5FA).opacity(0.85))

                            Text(entry.displayName)
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(ShadcnTokens.foreground)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Spacer(minLength: 4)

                            VStack(alignment: .trailing, spacing: 1) {
                                Text(Self.formatCompactTokens(entry.totalTokens))
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(ShadcnTokens.foreground)
                                Text(Self.formatUSD(entry.estimatedCostUSD))
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color(hex: 0xFDE047))
                            }

                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(ShadcnTokens.subtleForeground)
                                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                                .padding(.leading, 2)
                        }

                        // Stacked multi-agent proportional bar
                        stackedAgentBar(breakdowns: entry.providerBreakdowns, totalFillRatio: relativeFill)

                        // Agent share tags (with primary model hint when single-agent) + last active time
                        HStack(spacing: 6) {
                            if entry.providerBreakdowns.count == 1, let only = entry.providerBreakdowns.first {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(providerBarColor(only.provider))
                                        .frame(width: 5, height: 5)
                                    Text(only.provider.displayName)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(ShadcnTokens.mutedForeground)
                                    if let primaryModel = only.primaryModelName {
                                        Text("·")
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(ShadcnTokens.subtleForeground)
                                        Text(primaryModel)
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(ShadcnTokens.mutedForeground.opacity(0.9))
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        if only.models.count > 1 {
                                            Text("+\(only.models.count - 1)")
                                                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                                .foregroundStyle(ShadcnTokens.subtleForeground)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(
                                                    Capsule().fill(Color.white.opacity(0.07))
                                                )
                                        }
                                    }
                                }
                            } else {
                                HStack(spacing: 6) {
                                    ForEach(entry.providerBreakdowns) { item in
                                        HStack(spacing: 3) {
                                            Circle()
                                                .fill(providerBarColor(item.provider))
                                                .frame(width: 5, height: 5)
                                            Text("\(item.provider.displayName) \(Int(round(item.shareOfProjectTokens * 100)))%")
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(ShadcnTokens.mutedForeground)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                            Spacer(minLength: 4)
                            Text(Self.formatRelativeTime(entry.lastActiveAt))
                                .font(.system(size: 9.5))
                                .foregroundStyle(ShadcnTokens.subtleForeground)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    expandedDetailSection(for: entry)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    // MARK: - Stacked Multi-Agent Blended Bar (exact total length, guaranteed visible multi-color segments)

    private func stackedAgentBar(breakdowns: [ProjectProviderBreakdown], totalFillRatio: Double) -> some View {
        GeometryReader { geo in
            let clampedFill = min(1.0, max(0.06, totalFillRatio))
            let barWidth = max(12, geo.size.width * CGFloat(clampedFill))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.08))

                Capsule()
                    .fill(multiAgentBarGradient(for: breakdowns, barWidth: barWidth))
                    .frame(width: barWidth)
            }
        }
        .frame(height: 6)
    }

    /// Builds a smooth multi-color LinearGradient spanning the exact `barWidth` capsule.
    /// Guarantees every contributing agent has a clearly visible color zone (minimum ~5pt visual floor)
    /// while preserving exact proportional ordering and never overflowing the bar's length.
    private func multiAgentBarGradient(for breakdowns: [ProjectProviderBreakdown], barWidth: CGFloat) -> LinearGradient {
        guard !breakdowns.isEmpty else {
            return LinearGradient(colors: [Color.white.opacity(0.25)], startPoint: .leading, endPoint: .trailing)
        }
        if breakdowns.count == 1, let only = breakdowns.first {
            return providerBarGradient(only.provider)
        }

        // Guarantee tiny contributors (e.g. 3% on a short 38pt bar) remain visibly rendered as a distinct color tail
        // by applying a subtle visual floor (~5pt) and trimming the excess proportionally from larger segments.
        let minVisibleFraction = min(0.20, Double(5.5 / max(barWidth, 12)))
        var weights = breakdowns.map { max($0.shareOfProjectTokens, minVisibleFraction) }
        let sumW = weights.reduce(0, +)
        if sumW > 0 {
            weights = weights.map { $0 / sumW }
        }

        var stops: [Gradient.Stop] = []
        var cursor = 0.0
        for (idx, item) in breakdowns.enumerated() {
            let w = weights[idx]
            let start = cursor
            let end = (idx == breakdowns.count - 1) ? 1.0 : min(1.0, cursor + w)
            let colors = providerBarStopColors(item.provider)

            if idx == 0 {
                stops.append(.init(color: colors.lead, location: 0.0))
            } else {
                // Soft blend transition right across the boundary between consecutive agents.
                let blendIn = min(end, start + min(0.035, w * 0.25))
                stops.append(.init(color: colors.lead, location: blendIn))
            }

            if idx == breakdowns.count - 1 {
                stops.append(.init(color: colors.trail, location: 1.0))
            } else {
                let blendOut = max(start, end - min(0.035, w * 0.25))
                stops.append(.init(color: colors.trail, location: blendOut))
            }

            cursor = end
        }

        return LinearGradient(
            gradient: Gradient(stops: stops),
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    // MARK: - Expanded Project Details (Cache Hit Rate + Cache Savings + Per-Agent Split)

    private func expandedDetailSection(for entry: ProjectUsageEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().background(Color.white.opacity(0.08))

            // Cache Hit Rate + Cache Savings 2-column strip
            HStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.shield.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color(hex: 0x34D399))
                        Text("缓存命中率")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                    }
                    Text(String(format: "%.1f%%", entry.cacheHitRate * 100))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(ShadcnTokens.foreground)
                    Text("命中 \(Self.formatCompactTokens(entry.cachedTokens)) · 非缓 \(Self.formatCompactTokens(entry.uncachedTokens))")
                        .font(.system(size: 9))
                        .foregroundStyle(ShadcnTokens.subtleForeground)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.045))
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "leaf.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color(hex: 0x4ADE80))
                        Text("缓存已省金额")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                    }
                    Text(Self.formatUSD(entry.cacheSavingsUSD))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color(hex: 0x4ADE80))
                    Text("对比无缓存全价输入")
                        .font(.system(size: 9))
                        .foregroundStyle(ShadcnTokens.subtleForeground)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.045))
                )
            }

            // Per-Agent & Per-Model breakdown rows
            VStack(spacing: 6) {
                ForEach(entry.providerBreakdowns) { item in
                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(providerBarColor(item.provider))
                                .frame(width: 6, height: 6)

                            Text(item.provider.displayName)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(ShadcnTokens.foreground)

                            Text("\(item.sessionCount) 会话")
                                .font(.system(size: 9.5))
                                .foregroundStyle(ShadcnTokens.subtleForeground)

                            Spacer()

                            Text(Self.formatCompactTokens(item.totalTokens))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(ShadcnTokens.foreground)

                            Text("·")
                                .font(.system(size: 10))
                                .foregroundStyle(ShadcnTokens.subtleForeground)

                            Text(Self.formatUSD(item.estimatedCostUSD))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(hex: 0xFDE047))
                        }

                        if !item.models.isEmpty {
                            VStack(spacing: 2.5) {
                                ForEach(item.models.prefix(4)) { model in
                                    HStack(spacing: 5) {
                                        Text(model.modelName)
                                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(ShadcnTokens.mutedForeground)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1.5)
                                            .background(
                                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                                    .fill(Color.white.opacity(0.055))
                                            )

                                        Spacer(minLength: 4)

                                        Text(Self.formatSharePercent(model.shareOfProviderTokens, totalModels: item.models.count))
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(ShadcnTokens.subtleForeground)

                                        Text(Self.formatCompactTokens(model.totalTokens))
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(ShadcnTokens.mutedForeground)
                                            .frame(minWidth: 44, alignment: .trailing)
                                    }
                                    .padding(.leading, 12)
                                }
                                if item.models.count > 4 {
                                    Text("另有 \(item.models.count - 4) 个模型")
                                        .font(.system(size: 9))
                                        .foregroundStyle(ShadcnTokens.subtleForeground)
                                        .padding(.leading, 12)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 2)

            // Canonical path & Finder reveal shortcut (for real projects only)
            if let path = entry.canonicalPath {
                HStack(spacing: 6) {
                    Text(Self.abbreviatePath(path))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(ShadcnTokens.subtleForeground)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    if FileManager.default.fileExists(atPath: path) {
                        Button {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "folder")
                                    .font(.system(size: 9))
                                Text("Finder")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.07))
                            )
                        }
                        .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))
                    }
                }
            }
        }
    }

    // MARK: - Collapsible Unattributed / Temporary Chats Section

    private func unattributedCard(_ entry: ProjectUsageEntry) -> some View {
        AppleInnerTile(cornerRadius: 13, padding: 10) {
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        showUnattributedDetail.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 10.5))
                            .foregroundStyle(ShadcnTokens.subtleForeground)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.displayName)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(ShadcnTokens.mutedForeground)
                            Text("\(entry.sessionCount) 个临时或非项目会话")
                                .font(.system(size: 9.5))
                                .foregroundStyle(ShadcnTokens.subtleForeground)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 1) {
                            Text(Self.formatCompactTokens(entry.totalTokens))
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(ShadcnTokens.mutedForeground)
                            Text(Self.formatUSD(entry.estimatedCostUSD))
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color(hex: 0xFDE047).opacity(0.8))
                        }

                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(ShadcnTokens.subtleForeground)
                            .rotationEffect(.degrees(showUnattributedDetail ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showUnattributedDetail {
                    stackedAgentBar(breakdowns: entry.providerBreakdowns, totalFillRatio: 1.0)
                    expandedDetailSection(for: entry)
                        .transition(.opacity)
                }
            }
        }
    }

    // MARK: - Empty & Loading States

    private var loadingPlaceholder: some View {
        AppleInnerTile(cornerRadius: 14, padding: 14) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("正在汇总本地项目消耗记录…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
                Spacer()
            }
        }
    }

    private var emptyStateCard: some View {
        AppleInnerTile(cornerRadius: 14, padding: 16) {
            VStack(spacing: 6) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.system(size: 20))
                    .foregroundStyle(ShadcnTokens.subtleForeground)
                Text("当前筛选范围内暂无项目 Token 记录")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
                Text("可尝试切换至「全部」时间段或「汇总」平台查看。")
                    .font(.system(size: 10))
                    .foregroundStyle(ShadcnTokens.subtleForeground)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Visual Helpers

    private func relativeBarRatio(for entry: ProjectUsageEntry) -> Double {
        switch report.sortMode {
        case .tokens:
            guard report.maxProjectTokens > 0 else { return 0 }
            return Double(entry.totalTokens) / Double(report.maxProjectTokens)
        case .cost:
            guard report.maxProjectCostUSD > 0 else { return 0 }
            return entry.estimatedCostUSD / report.maxProjectCostUSD
        }
    }

    private func providerBarColor(_ provider: AgentProvider) -> Color {
        switch provider {
        case .antigravity: return Color(hex: 0x4285F4)
        case .codex:       return Color(hex: 0x10B981)
        case .claude:      return Color(hex: 0xD97757)
        case .gemini:      return Color(hex: 0x8B5CF6)
        }
    }

    private func providerBarStopColors(_ provider: AgentProvider) -> (lead: Color, trail: Color) {
        switch provider {
        case .antigravity: return (Color(hex: 0x3B82F6), Color(hex: 0x60A5FA))
        case .codex:       return (Color(hex: 0x10B981), Color(hex: 0x34D399))
        case .claude:      return (Color(hex: 0xD97757), Color(hex: 0xF59E0B))
        case .gemini:      return (Color(hex: 0x6366F1), Color(hex: 0xA855F7))
        }
    }

    private func providerBarGradient(_ provider: AgentProvider) -> LinearGradient {
        let pair = providerBarStopColors(provider)
        return LinearGradient(
            colors: [pair.lead, pair.trail],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private static func formatSharePercent(_ share: Double, totalModels: Int) -> String {
        if share < 0.005 {
            return "<1%"
        }
        let rounded = Int(round(share * 100))
        if totalModels > 1 && rounded >= 100 {
            return "99%"
        }
        return "\(rounded)%"
    }

    private static func abbreviatePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private static func formatCompactTokens(_ count: Int) -> String {
        let v = Double(max(0, count))
        if v >= 1_000_000_000 {
            return String(format: "%.2fB", v / 1_000_000_000)
        } else if v >= 1_000_000 {
            return String(format: "%.2fM", v / 1_000_000)
        } else if v >= 1_000 {
            return String(format: "%.1fK", v / 1_000)
        }
        return "\(max(0, count))"
    }

    private static func formatUSD(_ amount: Double) -> String {
        let v = max(0, amount)
        if v >= 100 {
            return String(format: "$%.1f", v)
        } else if v >= 0.01 || v == 0 {
            return String(format: "$%.2f", v)
        } else {
            return String(format: "$%.3f", v)
        }
    }

    private static func formatRelativeTime(_ date: Date) -> String {
        guard date > .distantPast else { return "" }
        let dt = Date().timeIntervalSince(date)
        if dt < 60 { return "刚刚" }
        if dt < 3600 { return "\(Int(dt / 60)) 分钟前" }
        if dt < 86400 { return "\(Int(dt / 3600)) 小时前" }
        let days = Int(dt / 86400)
        if days < 30 { return "\(days) 天前" }
        return shortDateFormatter.string(from: date)
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f
    }()
}
