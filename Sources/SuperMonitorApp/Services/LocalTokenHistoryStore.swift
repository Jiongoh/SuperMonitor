import Foundation
import SQLite3
import SuperMonitorCore

/// Incrementally scans local session logs for Antigravity, Codex, and Claude (zero external network calls),
/// calibrates exact per-model USD pricing from `codexbar cost --json`, attributes events to canonical local projects,
/// and persists Gemini App quota % snapshots.
actor LocalTokenHistoryStore {
    private struct FileCacheEntry {
        let mtime: Date
        let size: UInt64
        let contextTag: String
        let events: [TokenUsageEvent]
    }

    private struct PricingCacheEntry {
        let fetchedAt: Date
        let rates: [ModelPricingRate]
    }

    private struct AntigravityProjectMapCache {
        let dbMtime: Date?
        let walMtime: Date?
        let map: [String: String]
    }

    private var fileCache: [String: FileCacheEntry] = [:]
    private var pricingCache: [AgentProvider: PricingCacheEntry] = [:]
    private var antigravityProjectCache: AntigravityProjectMapCache?
    private var gitRootCache: [String: String] = [:]
    private var quotaSamples: [QuotaHistorySample] = []
    private var hasLoadedQuotaSamples = false

    private let quotaHistoryURL: URL = {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("SuperMonitor", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("quota-history-v1.json")
    }()

    // MARK: - Token & Cache-Hit Trend Series with USD Valuation

    func tokenSeries(for provider: AgentProvider, range: TrendTimeRange, now: Date = Date()) async -> TokenTrendSeries {
        let rates = await calibratedPricingRates(for: provider)
        let events = loadEvents(for: provider, includeAllHistory: false)
        return TokenTrendAggregator.aggregate(
            events: events,
            provider: provider,
            range: range,
            modelRates: rates,
            now: now
        )
    }

    // MARK: - Cross-Agent Per-Project Token & USD Report

    func projectUsageReport(
        range: ProjectUsageTimeRange,
        filter: ProjectUsageProviderFilter,
        sortMode: ProjectUsageSortMode,
        now: Date = Date()
    ) async -> ProjectUsageReport {
        let includeAllHistory = (range == .all)
        let providers = filter.activeProviders

        var eventsByProvider: [AgentProvider: [TokenUsageEvent]] = [:]
        var ratesByProvider: [AgentProvider: [ModelPricingRate]] = [:]

        for provider in providers {
            ratesByProvider[provider] = await calibratedPricingRates(for: provider)
            eventsByProvider[provider] = loadEvents(for: provider, includeAllHistory: includeAllHistory)
        }

        return ProjectUsageAggregator.aggregate(
            eventsByProvider: eventsByProvider,
            ratesByProvider: ratesByProvider,
            range: range,
            filter: filter,
            sortMode: sortMode,
            now: now
        )
    }

    private func loadEvents(for provider: AgentProvider, includeAllHistory: Bool) -> [TokenUsageEvent] {
        switch provider {
        case .antigravity:
            return loadAntigravityEvents()
        case .codex:
            return loadCodexEvents(includeAllHistory: includeAllHistory)
        case .claude:
            return loadClaudeEvents(includeAllHistory: includeAllHistory)
        case .gemini:
            return []
        }
    }

    // MARK: - Dynamic Pricing Calibration via `codexbar cost --json`

    private func calibratedPricingRates(for provider: AgentProvider) async -> [ModelPricingRate] {
        guard provider != .gemini else { return [] }

        // Reuse calibrated codexbar cost pricing for 10 minutes to keep UI instantaneous.
        if let cached = pricingCache[provider], Date().timeIntervalSince(cached.fetchedAt) < 600 {
            return cached.rates
        }

        guard let binaryURL = resolveCodexBarBinary() else {
            return [ModelPricingRate.defaultFallback(for: provider)]
        }

        let output = await runCodexBarCost(executableURL: binaryURL, provider: provider)
        guard !output.isEmpty,
              let jsonStart = output.firstIndex(of: UInt8(ascii: "[")),
              let jsonEnd = output.lastIndex(of: UInt8(ascii: "]")),
              jsonStart <= jsonEnd else {
            let fallback = [ModelPricingRate.defaultFallback(for: provider)]
            pricingCache[provider] = PricingCacheEntry(fetchedAt: Date(), rates: fallback)
            return fallback
        }

        let slice = output[jsonStart...jsonEnd]
        guard let payloads = try? JSONDecoder().decode([RawCodexBarCostPayload].self, from: Data(slice)),
              let first = payloads.first,
              let daily = first.daily, !daily.isEmpty else {
            let fallback = [ModelPricingRate.defaultFallback(for: provider)]
            pricingCache[provider] = PricingCacheEntry(fetchedAt: Date(), rates: fallback)
            return fallback
        }

        let rows: [CodexBarDailyCostRow] = daily.map { day in
            CodexBarDailyCostRow(
                date: day.date ?? "",
                modelsUsed: day.modelsUsed ?? [],
                inputTokens: day.inputTokens ?? 0,
                cacheReadTokens: day.cacheReadTokens ?? 0,
                outputTokens: day.outputTokens ?? 0,
                reasoningTokens: day.reasoningTokens ?? 0,
                totalCostUSD: day.totalCost ?? 0
            )
        }

        let calibrated = CodexBarPricingCalibrator.calibrate(
            rows: rows,
            provider: provider,
            inputIncludesCache: (provider == .codex)
        )
        pricingCache[provider] = PricingCacheEntry(fetchedAt: Date(), rates: calibrated)
        return calibrated
    }

    private func resolveCodexBarBinary() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/codexbar",
            "\(home)/.local/opt/codexbar/CodexBarCLI",
            "/opt/homebrew/bin/codexbar",
            "/usr/local/bin/codexbar"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private func runCodexBarCost(executableURL: URL, provider: AgentProvider) async -> Data {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executableURL
            process.arguments = ["cost", "--provider", provider.cliProviderName, "--days", "30", "--json"]

            var env = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            env["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", env["PATH"] ?? ""]
                .filter { !$0.isEmpty }
                .joined(separator: ":")
            process.environment = env

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice

            final class DataBox: @unchecked Sendable { var data = Data() }
            let box = DataBox()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                box.data = pipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }

            process.terminationHandler = { _ in
                group.notify(queue: DispatchQueue.global(qos: .utility)) {
                    continuation.resume(returning: box.data)
                }
            }

            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.closeFile()
                continuation.resume(returning: Data())
            }
        }
    }

    // MARK: - Quota % History Persistence (Gemini App & Optional Fallback)

    func recordQuotaReport(_ report: ProviderQuotaReport) {
        loadQuotaSamplesIfNeeded()
        guard let primary = report.windows.first else { return }
        let secondary = report.windows.count > 1 ? report.windows[1] : nil

        let sample = QuotaHistorySample(
            timestamp: report.updatedAt,
            provider: report.provider,
            primaryUsedPercent: primary.clampedUsedPercent,
            secondaryUsedPercent: secondary?.clampedUsedPercent
        )

        if let lastForProvider = quotaSamples.last(where: { $0.provider == report.provider }) {
            let dt = abs(sample.timestamp.timeIntervalSince(lastForProvider.timestamp))
            let samePrimary = abs(sample.primaryUsedPercent - lastForProvider.primaryUsedPercent) < 0.01
            let sameSecondary = abs((sample.secondaryUsedPercent ?? -1) - (lastForProvider.secondaryUsedPercent ?? -1)) < 0.01
            if dt < 45 && samePrimary && sameSecondary {
                return
            }
        }

        quotaSamples.append(sample)
        pruneAndSaveQuotaSamples()
    }

    func quotaHistory(for provider: AgentProvider, range: TrendTimeRange, now: Date = Date()) -> [QuotaHistorySample] {
        loadQuotaSamplesIfNeeded()
        let cutoff = now.addingTimeInterval(-range.totalDuration)
        return quotaSamples
            .filter { $0.provider == provider && $0.timestamp >= cutoff }
            .sorted { $0.timestamp < $1.timestamp }
    }

    private func loadQuotaSamplesIfNeeded() {
        guard !hasLoadedQuotaSamples else { return }
        hasLoadedQuotaSamples = true
        guard let data = try? Data(contentsOf: quotaHistoryURL),
              let decoded = try? JSONDecoder().decode([QuotaHistorySample].self, from: data) else {
            return
        }
        quotaSamples = decoded
    }

    private func pruneAndSaveQuotaSamples() {
        let cutoff = Date().addingTimeInterval(-31 * 24 * 60 * 60)
        quotaSamples.removeAll { $0.timestamp < cutoff }
        if quotaSamples.count > 12_000 {
            quotaSamples.removeFirst(quotaSamples.count - 12_000)
        }
        if let encoded = try? JSONEncoder().encode(quotaSamples) {
            try? encoded.write(to: quotaHistoryURL, options: .atomic)
        }
    }

    // MARK: - Antigravity Local Transcript & SQLite Workspace Mapper

    private func loadAntigravityEvents() -> [TokenUsageEvent] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let brainRoot = "\(home)/.gemini/antigravity/brain"
        let fm = FileManager.default
        guard let subdirs = try? fm.contentsOfDirectory(atPath: brainRoot) else { return [] }

        let projectMap = loadAntigravityProjectMap()
        var allEvents: [TokenUsageEvent] = []
        for convID in subdirs where !convID.hasPrefix(".") {
            let path = "\(brainRoot)/\(convID)/.system_generated/logs/transcript.jsonl"
            if fm.fileExists(atPath: path) {
                let projectPath = projectMap[convID]
                let contextTag = projectPath ?? ""
                allEvents.append(
                    contentsOf: cachedEvents(at: path, contextTag: contextTag) { filePath in
                        parseAntigravityFile(at: filePath, projectPath: projectPath, sessionID: convID)
                    }
                )
            }
        }
        return allEvents
    }

    /// Read-only SQLite query against `~/.gemini/antigravity/conversation_summaries.db`
    /// mapping each `conversation_id` to its canonical Git/workspace root path.
    /// Uses a 3-tier resilient pipeline:
    /// 1. Direct read-only SQLite open with 1s busy timeout
    /// 2. Private temp snapshot copy of `.db` + `-wal` (100% immune to WAL `-shm` locking / permissions)
    /// 3. Fallback inference from `transcript.jsonl` workspace paths if the DB is unavailable
    private func loadAntigravityProjectMap() -> [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dbPath = "\(home)/.gemini/antigravity/conversation_summaries.db"
        let walPath = "\(dbPath)-wal"
        let fm = FileManager.default
        guard fm.fileExists(atPath: dbPath) else {
            return inferAntigravityProjectsFromTranscripts(home: home)
        }

        let dbMtime = (try? fm.attributesOfItem(atPath: dbPath))?[.modificationDate] as? Date
        let walMtime = (try? fm.attributesOfItem(atPath: walPath))?[.modificationDate] as? Date
        if let cached = antigravityProjectCache,
           !cached.map.isEmpty,
           cached.dbMtime == dbMtime && cached.walMtime == walMtime {
            return cached.map
        }

        // Tier 1: Direct read-only SQLite query with busy timeout.
        var resolved = readAntigravityProjectMapSQLite(at: dbPath, readOnly: true)

        // Tier 2: Copy `.db` + `-wal` into an isolated temp directory and query read-write
        // (avoids WAL `-shm` mmap / concurrent writer lock failures on standalone `.app` bundles).
        if resolved.isEmpty {
            resolved = readAntigravityProjectMapViaSnapshotCopy(dbPath: dbPath, walPath: walPath)
        }

        // Tier 3: Fallback scan of transcript paths if SQLite could not be read at all.
        if resolved.isEmpty {
            resolved = inferAntigravityProjectsFromTranscripts(home: home)
        }

        if !resolved.isEmpty {
            antigravityProjectCache = AntigravityProjectMapCache(
                dbMtime: dbMtime,
                walMtime: walMtime,
                map: resolved
            )
            return resolved
        }

        return antigravityProjectCache?.map ?? [:]
    }

    private func readAntigravityProjectMapSQLite(at path: String, readOnly: Bool) -> [String: String] {
        var db: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_NOMUTEX
        let openRC = sqlite3_open_v2(path, &db, flags, nil)
        guard openRC == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return [:]
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1000)

        var rawWorkspaceByConv: [String: String] = [:]
        var parentByConv: [String: String] = [:]

        let sql = "SELECT conversation_id, workspace_uris, project_id, parent_conversation_id FROM conversation_summaries;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return [:]
        }
        defer { sqlite3_finalize(stmt) }

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let convID = sqliteString(stmt, 0), !convID.isEmpty else { continue }
            let workspaceURIs = sqliteString(stmt, 1)
            let projectID = sqliteString(stmt, 2) ?? ""
            let parentID = sqliteString(stmt, 3) ?? ""

            if !parentID.isEmpty {
                parentByConv[convID] = parentID
            }

            if projectID.lowercased() != "outside-of-project",
               let parsedPath = ProjectPathNormalizer.parseWorkspaceURIsJSON(workspaceURIs) {
                rawWorkspaceByConv[convID] = canonicalProjectRoot(for: parsedPath)
            }
        }

        // Propagate parent conversation's project path down to subagent conversations when needed.
        var resolved = rawWorkspaceByConv
        for (convID, initialParent) in parentByConv where resolved[convID] == nil {
            var current = initialParent
            var hops = 0
            while !current.isEmpty && hops < 4 {
                if let found = resolved[current] {
                    resolved[convID] = found
                    break
                }
                current = parentByConv[current] ?? ""
                hops += 1
            }
        }
        return resolved
    }

    private func readAntigravityProjectMapViaSnapshotCopy(dbPath: String, walPath: String) -> [String: String] {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("SuperMonitor-AGDB-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let dstDB = tempDir.appendingPathComponent("conversation_summaries.db")
            try fm.copyItem(atPath: dbPath, toPath: dstDB.path)
            if fm.fileExists(atPath: walPath) {
                let dstWAL = tempDir.appendingPathComponent("conversation_summaries.db-wal")
                try? fm.copyItem(atPath: walPath, toPath: dstWAL.path)
            }
            return readAntigravityProjectMapSQLite(at: dstDB.path, readOnly: false)
        } catch {
            return [:]
        }
    }

    /// Last-resort fallback if `conversation_summaries.db` is unreadable: infers dominant workspace path
    /// directly from file paths referenced in each conversation's `transcript.jsonl`.
    private func inferAntigravityProjectsFromTranscripts(home: String) -> [String: String] {
        let brainRoot = "\(home)/.gemini/antigravity/brain"
        let fm = FileManager.default
        guard let subdirs = try? fm.contentsOfDirectory(atPath: brainRoot) else { return [:] }

        let escapedHome = NSRegularExpression.escapedPattern(for: home)
        guard let regex = try? NSRegularExpression(
            pattern: "\(escapedHome)/Projects/([A-Za-z0-9._ %+-]+)",
            options: []
        ) else {
            return [:]
        }

        var map: [String: String] = [:]
        for convID in subdirs where !convID.hasPrefix(".") {
            let path = "\(brainRoot)/\(convID)/.system_generated/logs/transcript.jsonl"
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: min(ns.length, 400_000)))
            var counts: [String: Int] = [:]
            for m in matches where m.numberOfRanges >= 2 {
                let rawName = ns.substring(with: m.range(at: 1))
                let trimmed = rawName.split(separator: "/").first.map(String.init) ?? rawName
                let cleaned = (trimmed.removingPercentEncoding ?? trimmed)
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \"'\\,;:)]}"))
                guard !cleaned.isEmpty else { continue }
                counts[cleaned, default: 0] += 1
            }
            if let top = counts.max(by: { $0.value < $1.value })?.key {
                let fullPath = "\(home)/Projects/\(top)"
                if fm.fileExists(atPath: fullPath) {
                    map[convID] = canonicalProjectRoot(for: fullPath)
                }
            }
        }
        return map
    }

    private func sqliteString(_ stmt: OpaquePointer, _ col: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, col) else { return nil }
        return String(cString: cStr)
    }

    private func parseAntigravityFile(
        at path: String,
        projectPath: String?,
        sessionID: String
    ) -> [TokenUsageEvent] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        var events: [TokenUsageEvent] = []

        for line in text.split(whereSeparator: \.isNewline) {
            guard line.contains("input_tokens") || line.contains("cache_read_tokens") else { continue }
            guard let data = String(line).data(using: .utf8),
                  let row = try? decoder.decode(AntigravityUsageRow.self, from: data),
                  let ts = parseISO8601(row.createdAt) else {
                continue
            }
            let input = row.inputTokens ?? 0
            let output = row.outputTokens ?? 0
            let cacheRead = row.cacheReadTokens ?? 0
            let cacheWrite = row.cacheCreationTokens ?? 0
            guard input + output + cacheRead + cacheWrite > 0 else { continue }
            events.append(
                TokenUsageEvent(
                    timestamp: ts,
                    model: row.model,
                    uncachedInputTokens: input,
                    outputTokens: output,
                    cacheReadTokens: cacheRead,
                    cacheWriteTokens: cacheWrite,
                    projectPath: projectPath,
                    sessionID: sessionID
                )
            )
        }
        return events
    }

    // MARK: - Codex Local Session Parser

    private func loadCodexEvents(includeAllHistory: Bool) -> [TokenUsageEvent] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let root = URL(fileURLWithPath: "\(home)/.codex/sessions")
        let cutoff: Date? = includeAllHistory ? nil : Date().addingTimeInterval(-32 * 24 * 60 * 60)
        let files = collectJSONLFiles(under: root, modifiedAfter: cutoff)

        var allEvents: [TokenUsageEvent] = []
        for path in files {
            allEvents.append(contentsOf: cachedEvents(at: path, contextTag: "v2-proj", parser: parseCodexFile))
        }
        return allEvents
    }

    private func parseCodexFile(at path: String) -> [TokenUsageEvent] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        var events: [TokenUsageEvent] = []
        var lastCumulativeTotal = -1
        var currentModel: String?
        var sessionProjectPath: String?
        var sessionID: String = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent

        for line in text.split(whereSeparator: \.isNewline) {
            if sessionProjectPath == nil && line.contains("\"session_meta\""),
               let data = String(line).data(using: .utf8),
               let meta = try? decoder.decode(CodexSessionMetaRow.self, from: data),
               let payload = meta.payload {
                if let sid = payload.sessionID ?? payload.id, !sid.isEmpty {
                    sessionID = sid
                }
                let rawCwd = payload.cwd ?? payload.runtimeWorkspaceRoots?.first
                if let normalized = ProjectPathNormalizer.normalizeRawPath(rawCwd) {
                    sessionProjectPath = canonicalProjectRoot(for: normalized)
                }
            }

            if line.contains("\"model\""),
               let data = String(line).data(using: .utf8),
               let row = try? decoder.decode(CodexModelHintRow.self, from: data),
               let m = row.payload?.model, !m.isEmpty {
                currentModel = m
            }

            guard line.contains("token_usage") || line.contains("last_token_usage") else { continue }
            guard let data = String(line).data(using: .utf8),
                  let row = try? decoder.decode(CodexUsageRow.self, from: data),
                  let ts = parseISO8601(row.timestamp) else {
                continue
            }

            if let info = row.payload?.info, let last = info.lastTokenUsage {
                let cumulative = info.totalTokenUsage?.totalTokens ?? -1
                if cumulative > 0 && cumulative == lastCumulativeTotal {
                    continue
                }
                if cumulative > 0 {
                    lastCumulativeTotal = cumulative
                }

                let rawInput = last.inputTokens ?? 0
                let cached = last.cachedInputTokens ?? 0
                let uncachedInput = max(0, rawInput - cached)
                let output = last.outputTokens ?? 0
                let cacheWrite = last.cacheWriteInputTokens ?? 0
                guard uncachedInput + output + cached + cacheWrite > 0 else { continue }

                events.append(
                    TokenUsageEvent(
                        timestamp: ts,
                        model: currentModel,
                        uncachedInputTokens: uncachedInput,
                        outputTokens: output,
                        cacheReadTokens: cached,
                        cacheWriteTokens: cacheWrite,
                        projectPath: sessionProjectPath,
                        sessionID: sessionID
                    )
                )
            }
        }
        return events
    }

    // MARK: - Claude Local Session Parser

    private func loadClaudeEvents(includeAllHistory: Bool) -> [TokenUsageEvent] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let root = URL(fileURLWithPath: "\(home)/.claude/projects")
        let cutoff: Date? = includeAllHistory ? nil : Date().addingTimeInterval(-32 * 24 * 60 * 60)
        let files = collectJSONLFiles(under: root, modifiedAfter: cutoff)

        var allEvents: [TokenUsageEvent] = []
        for path in files {
            allEvents.append(contentsOf: cachedEvents(at: path, contextTag: "v2-proj", parser: parseClaudeFile))
        }
        return allEvents
    }

    private func parseClaudeFile(at path: String) -> [TokenUsageEvent] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        var byMessageID: [String: TokenUsageEvent] = [:]
        var anonymousEvents: [TokenUsageEvent] = []
        var detectedProjectPath: String?
        let fallbackSessionID = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        var detectedSessionID: String = fallbackSessionID

        for line in text.split(whereSeparator: \.isNewline) {
            if detectedProjectPath == nil && line.contains("\"cwd\""),
               let data = String(line).data(using: .utf8),
               let meta = try? decoder.decode(ClaudeMetaRow.self, from: data) {
                if let sid = meta.sessionId, !sid.isEmpty {
                    detectedSessionID = sid
                }
                if let normalized = ProjectPathNormalizer.normalizeRawPath(meta.cwd) {
                    detectedProjectPath = canonicalProjectRoot(for: normalized)
                }
            }

            guard line.contains("\"usage\"") else { continue }
            guard let data = String(line).data(using: .utf8),
                  let row = try? decoder.decode(ClaudeUsageRow.self, from: data),
                  let usage = row.message?.usage,
                  let ts = parseISO8601(row.timestamp) else {
                continue
            }

            if let sid = row.sessionId, !sid.isEmpty {
                detectedSessionID = sid
            }
            if detectedProjectPath == nil,
               let normalized = ProjectPathNormalizer.normalizeRawPath(row.cwd) {
                detectedProjectPath = canonicalProjectRoot(for: normalized)
            }

            let input = usage.inputTokens ?? 0
            let output = usage.outputTokens ?? 0
            let cacheRead = usage.cacheReadInputTokens ?? 0
            let cacheWrite = usage.cacheCreationInputTokens ?? 0
            guard input + output + cacheRead + cacheWrite > 0 else { continue }

            let event = TokenUsageEvent(
                timestamp: ts,
                model: row.message?.model,
                uncachedInputTokens: input,
                outputTokens: output,
                cacheReadTokens: cacheRead,
                cacheWriteTokens: cacheWrite,
                projectPath: detectedProjectPath,
                sessionID: detectedSessionID
            )

            if let msgID = row.message?.id, !msgID.isEmpty {
                if let existing = byMessageID[msgID] {
                    if event.totalTokens >= existing.totalTokens {
                        byMessageID[msgID] = event
                    }
                } else {
                    byMessageID[msgID] = event
                }
            } else {
                anonymousEvents.append(event)
            }
        }

        // Backfill projectPath if `cwd` appeared on a later row in the same JSONL file.
        let combined = Array(byMessageID.values) + anonymousEvents
        guard let finalPath = detectedProjectPath else { return combined }
        return combined.map { ev in
            guard ev.projectPath == nil else { return ev }
            return TokenUsageEvent(
                timestamp: ev.timestamp,
                model: ev.model,
                uncachedInputTokens: ev.uncachedInputTokens,
                outputTokens: ev.outputTokens,
                cacheReadTokens: ev.cacheReadTokens,
                cacheWriteTokens: ev.cacheWriteTokens,
                projectPath: finalPath,
                sessionID: ev.sessionID ?? detectedSessionID
            )
        }
    }

    // MARK: - Canonical Git Root Normalization & File Cache

    /// Resolves a subdirectory inside a Git repository up to its `.git` root so sub-folder CLI runs
    /// merge cleanly into the same project entry. Cached per normalized path.
    private func canonicalProjectRoot(for normalizedPath: String) -> String {
        if let cached = gitRootCache[normalizedPath] {
            return cached
        }
        if ProjectPathNormalizer.isTemporaryChatPath(normalizedPath) {
            gitRootCache[normalizedPath] = normalizedPath
            return normalizedPath
        }

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var current = URL(fileURLWithPath: normalizedPath)
        var resolved = normalizedPath

        // Walk upward at most 6 levels while staying strictly beneath `$HOME` (or `/`).
        for _ in 0..<6 {
            let path = current.path
            if path == "/" || path == home || path == "/Users" {
                break
            }
            let gitMarker = current.appendingPathComponent(".git").path
            if fm.fileExists(atPath: gitMarker) {
                resolved = path
                break
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == path { break }
            current = parent
        }

        gitRootCache[normalizedPath] = resolved
        return resolved
    }

    private func cachedEvents(
        at path: String,
        contextTag: String,
        parser: (String) -> [TokenUsageEvent]
    ) -> [TokenUsageEvent] {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attrs[.modificationDate] as? Date,
              let size = attrs[.size] as? UInt64 else {
            return []
        }

        if let cached = fileCache[path],
           cached.mtime == mtime && cached.size == size && cached.contextTag == contextTag {
            return cached.events
        }

        let parsed = parser(path)
        fileCache[path] = FileCacheEntry(mtime: mtime, size: size, contextTag: contextTag, events: parsed)
        return parsed
    }

    private func collectJSONLFiles(under root: URL, modifiedAfter cutoff: Date?) -> [String] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var result: [String] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
               values.isRegularFile == true {
                if let cutoff {
                    if let mdate = values.contentModificationDate, mdate >= cutoff {
                        result.append(url.path)
                    }
                } else {
                    result.append(url.path)
                }
            }
        }
        return result
    }

    private func parseISO8601(_ str: String?) -> Date? {
        guard let str, !str.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: str) { return d }
        let std = ISO8601DateFormatter()
        std.formatOptions = [.withInternetDateTime]
        return std.date(from: str)
    }
}

// MARK: - Local JSONL & codexbar cost DTOs

private struct RawCodexBarCostPayload: Decodable {
    let daily: [RawCodexBarCostDay]?
}

private struct RawCodexBarCostDay: Decodable {
    let date: String?
    let modelsUsed: [String]?
    let inputTokens: Int?
    let cacheReadTokens: Int?
    let outputTokens: Int?
    let reasoningTokens: Int?
    let totalCost: Double?
}

private struct AntigravityUsageRow: Decodable {
    let createdAt: String?
    let model: String?
    let inputTokens: Int?
    let outputTokens: Int?
    let cacheReadTokens: Int?
    let cacheCreationTokens: Int?

    enum CodingKeys: String, CodingKey {
        case createdAt = "created_at"
        case model
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case cacheCreationTokens = "cache_creation_tokens"
    }
}

private struct CodexSessionMetaRow: Decodable {
    let payload: CodexSessionMetaPayload?
}

private struct CodexSessionMetaPayload: Decodable {
    let id: String?
    let sessionID: String?
    let cwd: String?
    let runtimeWorkspaceRoots: [String]?

    enum CodingKeys: String, CodingKey {
        case id
        case sessionID = "session_id"
        case cwd
        case runtimeWorkspaceRoots = "runtime_workspace_roots"
    }
}

private struct CodexModelHintRow: Decodable {
    let payload: CodexModelPayload?
}

private struct CodexModelPayload: Decodable {
    let model: String?
}

private struct CodexUsageRow: Decodable {
    let timestamp: String?
    let payload: CodexUsagePayload?
}

private struct CodexUsagePayload: Decodable {
    let info: CodexUsageInfo?
}

private struct CodexUsageInfo: Decodable {
    let lastTokenUsage: CodexTokenStats?
    let totalTokenUsage: CodexTokenStats?

    enum CodingKeys: String, CodingKey {
        case lastTokenUsage = "last_token_usage"
        case totalTokenUsage = "total_token_usage"
    }
}

private struct CodexTokenStats: Decodable {
    let inputTokens: Int?
    let cachedInputTokens: Int?
    let cacheWriteInputTokens: Int?
    let outputTokens: Int?
    let totalTokens: Int?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case cachedInputTokens = "cached_input_tokens"
        case cacheWriteInputTokens = "cache_write_input_tokens"
        case outputTokens = "output_tokens"
        case totalTokens = "total_tokens"
    }
}

private struct ClaudeMetaRow: Decodable {
    let cwd: String?
    let sessionId: String?
}

private struct ClaudeUsageRow: Decodable {
    let timestamp: String?
    let cwd: String?
    let sessionId: String?
    let message: ClaudeUsageMessage?
}

private struct ClaudeUsageMessage: Decodable {
    let id: String?
    let model: String?
    let usage: ClaudeUsageStats?
}

private struct ClaudeUsageStats: Decodable {
    let inputTokens: Int?
    let outputTokens: Int?
    let cacheReadInputTokens: Int?
    let cacheCreationInputTokens: Int?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadInputTokens = "cache_read_input_tokens"
        case cacheCreationInputTokens = "cache_creation_input_tokens"
    }
}
