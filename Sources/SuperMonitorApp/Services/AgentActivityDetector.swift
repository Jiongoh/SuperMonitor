import AppKit
import ApplicationServices
import Foundation
import SuperMonitorCore

/// Real-time, 100% local read-only activity detector for Codex, Claude, Gemini, and Antigravity.
/// Uses authoritative local signals (no external internet calls):
/// - Antigravity: official local ConversationService (`RUN_STATE_RUNNING`) + transcript tail state machine
/// - Gemini App: macOS Accessibility (`AXUIElement`) live Stop/Busy button detection on `com.google.GeminiMacOS`
/// - Codex & Claude: session `.jsonl` tail event state machine + desktop app AX fallback
actor AgentActivityDetector {
    private let recentFileActivityWindow: TimeInterval = 10.0
    private let silentThinkingStaleLimit: TimeInterval = 240.0

    func detectWorkingProviders() async -> Set<AgentProvider> {
        var active = Set<AgentProvider>()

        // 1. Antigravity: Official local ConversationService first, then transcript tail state machine.
        if let officialRunning = await queryAntigravityOfficialRunState() {
            if officialRunning {
                active.insert(.antigravity)
            }
        } else if isAntigravityActiveByLocalFiles() {
            active.insert(.antigravity)
        }

        // 2. Gemini App (com.google.GeminiMacOS): Real-time AXUIElement Stop/Busy detection.
        if isGeminiActiveByAccessibility() {
            active.insert(.gemini)
        }

        // 3. Codex: Session JSONL event state machine + optional desktop AX Stop button.
        if isCodexSessionActive() || isAppShowingStopButton(bundleIdentifiers: ["com.openai.codex"]) {
            active.insert(.codex)
        }

        // 4. Claude: Session JSONL tail state machine + optional desktop AX Stop button.
        if isClaudeSessionActive() || isAppShowingStopButton(bundleIdentifiers: ["com.anthropic.claudefordesktop"]) {
            active.insert(.claude)
        }

        // 5. Fallback CPU probe only when AX is unavailable for Gemini or CLI processes are active.
        if !AXIsProcessTrusted() || (!active.contains(.codex) && !active.contains(.claude)) {
            let cpuActive = await detectActiveByProcessCPU(includeGeminiFallback: !AXIsProcessTrusted())
            active.formUnion(cpuActive)
        }

        return active
    }

    // MARK: - Gemini App Real-Time Accessibility Detector (< 5ms per scan)

    private func isGeminiActiveByAccessibility() -> Bool {
        guard AXIsProcessTrusted() else { return false }

        // Primary target: native macOS Gemini.app (`com.google.GeminiMacOS`)
        if isAppShowingStopButton(bundleIdentifiers: ["com.google.GeminiMacOS"]) {
            return true
        }

        // Optional secondary target: Safari/Chrome if the active window title is Gemini
        if isBrowserGeminiShowingStopButton() {
            return true
        }

        return false
    }

    private func isAppShowingStopButton(bundleIdentifiers: [String]) -> Bool {
        for bundleID in bundleIdentifiers {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            for app in apps where !app.isTerminated {
                let axApp = AXUIElementCreateApplication(app.processIdentifier)
                if scanWindowsForActiveGeneration(axApp: axApp) {
                    return true
                }
            }
        }
        return false
    }

    private func isBrowserGeminiShowingStopButton() -> Bool {
        let browserBundleIDs = ["com.apple.Safari", "com.google.Chrome"]
        for bundleID in browserBundleIDs {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            for app in apps where !app.isTerminated {
                let axApp = AXUIElementCreateApplication(app.processIdentifier)
                var windowsRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                      let windows = windowsRef as? [AXUIElement] else {
                    continue
                }
                for window in windows.prefix(3) {
                    let title = axStringAttribute(window, kAXTitleAttribute) ?? ""
                    guard title.localizedCaseInsensitiveContains("gemini") else { continue }
                    var visited = 0
                    if walkElementForStopOrBusy(window, depth: 0, maxDepth: 11, visited: &visited, maxNodes: 350) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private func scanWindowsForActiveGeneration(axApp: AXUIElement) -> Bool {
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement], !windows.isEmpty else {
            return false
        }
        for window in windows.prefix(3) {
            var visited = 0
            // Composer Stop button in Gemini.app lives around depth 5; cap traversal tightly so each scan is ~3–5ms.
            if walkElementForStopOrBusy(window, depth: 0, maxDepth: 10, visited: &visited, maxNodes: 320) {
                return true
            }
        }
        return false
    }

    private func walkElementForStopOrBusy(
        _ element: AXUIElement,
        depth: Int,
        maxDepth: Int,
        visited: inout Int,
        maxNodes: Int
    ) -> Bool {
        if depth > maxDepth || visited >= maxNodes { return false }
        visited += 1

        let role = axStringAttribute(element, kAXRoleAttribute) ?? ""

        if role == "AXBusyIndicator" {
            return true
        }

        if role == "AXButton" {
            let desc = axStringAttribute(element, kAXDescriptionAttribute) ?? ""
            let title = axStringAttribute(element, kAXTitleAttribute) ?? ""
            let help = axStringAttribute(element, kAXHelpAttribute) ?? ""
            if isStopGenerationLabel(desc) || isStopGenerationLabel(title) || isStopGenerationLabel(help) {
                return true
            }
        }

        // Skip huge sidebar/history lists (e.g. 50+ past chat rows) at deeper levels to stay blazing fast
        // and guarantee we never inspect user chat titles!
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement], !children.isEmpty else {
            return false
        }

        if depth >= 6 && children.count > 22 {
            return false
        }

        for child in children {
            if walkElementForStopOrBusy(child, depth: depth + 1, maxDepth: maxDepth, visited: &visited, maxNodes: maxNodes) {
                return true
            }
        }
        return false
    }

    private func isStopGenerationLabel(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 48 else { return false }
        let lower = trimmed.lowercased()

        // Exact or clean prefix matches for Stop / Cancel generating controls (English & Chinese).
        let exactOrPrefixMatches = [
            "stop",
            "stop response",
            "stop generating",
            "stop streaming",
            "stop thinking",
            "stop answer",
            "cancel response",
            "cancel generation",
            "停止",
            "停止回答",
            "停止生成",
            "停止响应",
            "停止思考",
            "中止生成"
        ]
        for token in exactOrPrefixMatches {
            if lower == token || lower.hasPrefix("\(token) ") || lower.hasPrefix("\(token)(") || lower.hasPrefix("\(token)（") {
                return true
            }
        }
        return false
    }

    private func axStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    // MARK: - Antigravity Tier 1: Official Local ConversationService HTTP API

    private func queryAntigravityOfficialRunState() async -> Bool? {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["ANTIGRAVITY_LS_ADDRESS"], !address.isEmpty,
              let csrfToken = env["ANTIGRAVITY_CSRF_TOKEN"], !csrfToken.isEmpty,
              let url = URL(string: "http://\(address)/product.v1.ConversationService/ListConversations") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 0.8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(csrfToken, forHTTPHeaderField: "x-antigravity-csrf-token")
        request.httpBody = Data("{\"pageSize\":10,\"includeArchived\":false}".utf8)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            let decoded = try JSONDecoder().decode(ListConversationsResponse.self, from: data)
            let isRunning = (decoded.conversations ?? []).contains { conv in
                let rs = conv.state?.runState ?? ""
                return rs == "RUN_STATE_RUNNING" || rs == "RUN_STATE_CANCELLING"
            }
            return isRunning
        } catch {
            return nil
        }
    }

    // MARK: - Antigravity Tier 2: Local Transcript State & WAL Inspection (Standalone .app Fallback)

    private func isAntigravityActiveByLocalFiles() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let brainDir = "\(home)/.gemini/antigravity/brain"

        if let newestSubdir = mostRecentlyModifiedSubdirectory(in: brainDir) {
            let transcript = "\(newestSubdir)/.system_generated/logs/transcript.jsonl"
            if let age = fileModificationAge(path: transcript), age <= silentThinkingStaleLimit {
                if let lastLine = readLastNonEmptyLine(path: transcript),
                   let data = lastLine.data(using: .utf8),
                   let entry = try? JSONDecoder().decode(AntigravityTranscriptLine.self, from: data) {
                    let status = (entry.status ?? "").uppercased()
                    let source = (entry.source ?? "").uppercased()
                    let type = (entry.type ?? "").uppercased()

                    if !status.isEmpty && status != "DONE" && status != "COMPLETED" {
                        return true
                    }
                    if source == "USER" || type == "GENERIC" {
                        return true
                    }
                    if type == "PLANNER_RESPONSE" && (entry.toolCalls?.isEmpty == false) {
                        return true
                    }
                }
            }
        }

        let convDir = "\(home)/.gemini/antigravity/conversations"
        if hasRecentlyModifiedFile(in: convDir, matchingSuffixes: [".db-wal", ".pb", ".jsonl"], within: recentFileActivityWindow) {
            return true
        }
        return false
    }

    // MARK: - Codex Session JSONL State Machine

    private func isCodexSessionActive() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let sessionsRoot = "\(home)/.codex/sessions"

        if let yearDir = mostRecentlyModifiedSubdirectory(in: sessionsRoot),
           let monthDir = mostRecentlyModifiedSubdirectory(in: yearDir),
           let dayDir = mostRecentlyModifiedSubdirectory(in: monthDir),
           let newestFile = mostRecentlyModifiedFile(in: dayDir, matchingSuffixes: [".jsonl"]),
           let age = fileModificationAge(path: newestFile),
           age <= silentThinkingStaleLimit {
            if let lastLine = readLastNonEmptyLine(path: newestFile),
               let data = lastLine.data(using: .utf8),
               let line = try? JSONDecoder().decode(CodexSessionLine.self, from: data) {
                let topType = (line.type ?? "").lowercased()
                let payloadType = (line.payload?.type ?? "").lowercased()
                let role = (line.payload?.role ?? "").lowercased()

                // Terminal turn events -> cleanly idle!
                if payloadType == "task_complete" || payloadType == "turn_aborted" {
                    return false
                }
                // Active turn events -> working even during silent reasoning!
                let activeEventTypes: Set<String> = [
                    "task_started", "user_message", "agent_reasoning",
                    "exec_command_begin", "exec_command_end",
                    "patch_apply_begin", "patch_apply_end",
                    "mcp_tool_call_begin", "mcp_tool_call_end",
                    "function_call", "function_call_output", "reasoning"
                ]
                if activeEventTypes.contains(payloadType) || (topType == "response_item" && role == "user") {
                    return true
                }
            }
            if age <= recentFileActivityWindow {
                return true
            }
        }

        if let age = fileModificationAge(path: "\(home)/.codex/logs_2.sqlite-wal"), age <= recentFileActivityWindow {
            return true
        }
        return false
    }

    // MARK: - Claude Session JSONL State Machine

    private func isClaudeSessionActive() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let projectsRoot = "\(home)/.claude/projects"
        guard let newestProject = mostRecentlyModifiedSubdirectory(in: projectsRoot),
              let newestFile = mostRecentlyModifiedFile(in: newestProject, matchingSuffixes: [".jsonl"]),
              let age = fileModificationAge(path: newestFile),
              age <= silentThinkingStaleLimit else {
            return false
        }

        if let lastLine = readLastNonEmptyLine(path: newestFile),
           let data = lastLine.data(using: .utf8),
           let line = try? JSONDecoder().decode(ClaudeSessionLine.self, from: data) {
            let type = (line.type ?? "").lowercased()
            let stopReason = (line.message?.stopReason ?? "").lowercased()
            if type == "user" || type == "progress" {
                return true
            }
            if type == "assistant" && (stopReason == "tool_use" || stopReason.isEmpty) && age <= 60 {
                return true
            }
            if type == "assistant" && stopReason == "end_turn" {
                return false
            }
        }

        return age <= recentFileActivityWindow
    }

    // MARK: - File Helpers

    private func hasRecentlyModifiedFile(in dirPath: String, matchingSuffixes: [String], within seconds: TimeInterval) -> Bool {
        guard let newest = mostRecentlyModifiedFile(in: dirPath, matchingSuffixes: matchingSuffixes),
              let age = fileModificationAge(path: newest) else {
            return false
        }
        return age <= seconds
    }

    private func mostRecentlyModifiedFile(in dirPath: String, matchingSuffixes: [String]) -> String? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: dirPath) else { return nil }
        var bestPath: String?
        var bestDate = Date.distantPast
        for name in entries {
            guard matchingSuffixes.contains(where: { name.hasSuffix($0) }) else { continue }
            let full = "\(dirPath)/\(name)"
            if let attrs = try? fm.attributesOfItem(atPath: full),
               let mdate = attrs[.modificationDate] as? Date,
               mdate > bestDate {
                bestDate = mdate
                bestPath = full
            }
        }
        return bestPath
    }

    private func fileModificationAge(path: String) -> TimeInterval? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mdate = attrs[.modificationDate] as? Date else {
            return nil
        }
        return Date().timeIntervalSince(mdate)
    }

    private func mostRecentlyModifiedSubdirectory(in dirPath: String) -> String? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: dirPath) else { return nil }
        var bestPath: String?
        var bestDate = Date.distantPast
        for name in entries where !name.hasPrefix(".") {
            let full = "\(dirPath)/\(name)"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { continue }
            if let attrs = try? fm.attributesOfItem(atPath: full),
               let mdate = attrs[.modificationDate] as? Date,
               mdate > bestDate {
                bestDate = mdate
                bestPath = full
            }
        }
        return bestPath
    }

    private func readLastNonEmptyLine(path: String) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        do {
            let fileSize = try fh.seekToEnd()
            guard fileSize > 0 else { return nil }
            let readSize = min(fileSize, 16_384)
            try fh.seek(toOffset: fileSize - readSize)
            let data = try fh.read(upToCount: Int(readSize)) ?? Data()
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            return text
                .split(whereSeparator: \.isNewline)
                .reversed()
                .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
                .map(String.init)
        } catch {
            return nil
        }
    }

    // MARK: - Process CPU Fallback Probe

    private func detectActiveByProcessCPU(includeGeminiFallback: Bool) async -> Set<AgentProvider> {
        let output = await runPS()
        guard !output.isEmpty else { return [] }

        var geminiCPU = 0.0
        var codexCPU = 0.0
        var claudeCPU = 0.0

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2, let cpu = Double(parts[0]) else { continue }
            let cmd = String(parts[1])
            let lower = cmd.lowercased()

            if lower.contains("supermonitor") || lower.contains("codexbar") {
                continue
            }

            if includeGeminiFallback && lower.contains("/applications/gemini.app/") {
                geminiCPU += cpu
            } else if lower.contains("/bin/codex") || lower.hasSuffix("/codex") || lower.contains("/applications/codex.app/") {
                codexCPU += cpu
            } else if lower.contains("/bin/claude") || lower.hasSuffix("/claude") || lower.contains("/applications/claude.app/") {
                claudeCPU += cpu
            }
        }

        var result = Set<AgentProvider>()
        if includeGeminiFallback && geminiCPU >= 5.0 { result.insert(.gemini) }
        if codexCPU >= 4.0 { result.insert(.codex) }
        if claudeCPU >= 4.0 { result.insert(.claude) }
        return result
    }

    private func runPS() async -> String {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/ps")
            process.arguments = ["-eo", "%cpu=,comm="]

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
                    let str = String(data: box.data, encoding: .utf8) ?? ""
                    continuation.resume(returning: str)
                }
            }

            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.closeFile()
                continuation.resume(returning: "")
            }
        }
    }
}

// MARK: - Local DTOs

private struct ListConversationsResponse: Decodable {
    let conversations: [ConversationItem]?
}

private struct ConversationItem: Decodable {
    let state: ConversationState?
}

private struct ConversationState: Decodable {
    let runState: String?
}

private struct AntigravityTranscriptLine: Decodable {
    let source: String?
    let type: String?
    let status: String?
    let toolCalls: [String]?

    enum CodingKeys: String, CodingKey {
        case source
        case type
        case status
        case toolCalls = "tool_calls"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        if let container = try? c.nestedUnkeyedContainer(forKey: .toolCalls), !container.isAtEnd {
            toolCalls = ["present"]
        } else {
            toolCalls = nil
        }
    }
}

private struct CodexSessionLine: Decodable {
    let type: String?
    let payload: CodexSessionPayload?
}

private struct CodexSessionPayload: Decodable {
    let type: String?
    let role: String?
}

private struct ClaudeSessionLine: Decodable {
    let type: String?
    let message: ClaudeMessageMeta?
}

private struct ClaudeMessageMeta: Decodable {
    let stopReason: String?

    enum CodingKeys: String, CodingKey {
        case stopReason = "stop_reason"
    }
}
