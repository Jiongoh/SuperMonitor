import Foundation
import SuperMonitorCore

/// Concurrently executes `codexbar` CLI per enabled provider with isolated error handling,
/// explicit PATH injection (so Finder-launched .app bundles find ~/.local/bin and /opt/homebrew/bin),
/// and a safe opt-in placeholder for Claude.
actor CodexBarCollector {
    private let claudeConfig: FutureFeaturePlaceholders.ClaudeAdapterConfig
    private var rateLimitBackoffUntil: [AgentProvider: Date] = [:]

    init(claudeConfig: FutureFeaturePlaceholders.ClaudeAdapterConfig = .placeholderDefault) {
        self.claudeConfig = claudeConfig
    }

    func fetchProvider(_ provider: AgentProvider, force: Bool = false) async -> ProviderFetchState {
        // Claude strictly uses official Claude Code CLI (`--source cli`) — never scrapes browser cookies.
        if provider == .claude && resolveClaudeCLIBinary() == nil {
            return .disconnected(
                title: "未连接 Claude CLI，暂无数据",
                detail: "本机尚未检测到 Claude CLI。安装并登录 Claude Code CLI 后将自动接入监测（仅使用官方 CLI 模式，不读取浏览器 Cookie）。"
            )
        }

        // Anti-abuse backoff guard when a provider recently returned 429 / rate limit.
        if !force, let backoffUntil = rateLimitBackoffUntil[provider], backoffUntil > Date() {
            let remaining = max(1, Int(backoffUntil.timeIntervalSinceNow / 60))
            return .error(
                message: "触发限流保护，已自动暂停轮询（约 \(remaining) 分钟后恢复，可手动重试）",
                isRateLimited: true
            )
        }

        guard let binaryURL = resolveCodexBarBinary() else {
            return .error(
                message: "未找到 codexbar CLI（预期路径：~/.local/bin/codexbar）。请先安装 CodexBarCLI。",
                isRateLimited: false
            )
        }

        var arguments = [
            "usage",
            "--provider", provider.cliProviderName,
            "--json"
        ]

        // Explicit safe source selection per provider:
        // - Gemini App: web cookie source in CodexBar
        // - Claude: strictly `--source cli` (never fall back to browser cookie scraping)
        if provider == .gemini {
            arguments.append(contentsOf: ["--source", "web"])
        } else if provider == .claude {
            arguments.append(contentsOf: ["--source", "cli"])
        }

        let result = await runProcess(executableURL: binaryURL, arguments: arguments)

        // CodexBar exits with code 1 even when returning a structured JSON error payload on stdout.
        if !result.stdout.isEmpty {
            do {
                let parsed = try CodexBarParser.parse(data: result.stdout, expectedProvider: provider)
                if let state = parsed[provider] {
                    if case .error(let msg, let isRateLimited) = state {
                        if isRateLimited {
                            rateLimitBackoffUntil[provider] = Date().addingTimeInterval(15 * 60)
                            return state
                        }
                        if provider == .claude {
                            return .disconnected(
                                title: "未连接 Claude CLI，暂无数据",
                                detail: "已检测到 Claude CLI，但尚未完成账号登录或订阅授权（\(msg)）。请在终端运行 `claude` 登录后重新检测。"
                            )
                        }
                        return state
                    } else if case .ready = state {
                        rateLimitBackoffUntil[provider] = nil
                    }
                    return state
                }
            } catch {
                // Fall through to stderr reporting below.
            }
        }

        let stderrText = String(data: result.stderr, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let message = stderrText.isEmpty
            ? "codexbar 执行失败（退出码 \(result.exitCode)）"
            : stderrText
        let isRateLimited = message.localizedCaseInsensitiveContains("429")
            || message.localizedCaseInsensitiveContains("rate limit")
        if isRateLimited {
            rateLimitBackoffUntil[provider] = Date().addingTimeInterval(15 * 60)
        }
        return .error(message: message, isRateLimited: isRateLimited)
    }

    func fetchAll(force: Bool = false) async -> [AgentProvider: ProviderFetchState] {
        await withTaskGroup(of: (AgentProvider, ProviderFetchState).self) { group in
            for provider in AgentProvider.allCases {
                group.addTask {
                    let state = await self.fetchProvider(provider, force: force)
                    return (provider, state)
                }
            }

            var collected: [AgentProvider: ProviderFetchState] = [:]
            for await (provider, state) in group {
                collected[provider] = state
            }
            return collected
        }
    }

    nonisolated func resolveCodexBarBinary() -> URL? {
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

    nonisolated func resolveClaudeCLIBinary() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "\(home)/.npm-global/bin/claude",
            "\(home)/.claude/local/claude"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private func runProcess(executableURL: URL, arguments: [String]) async -> ProcessOutput {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments

            // Ensure Finder-launched .app bundles can resolve ~/.local/bin (agy, claude) and Homebrew tools.
            var env = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let extraPaths = [
                "\(home)/.local/bin",
                "/opt/homebrew/bin",
                "/usr/local/bin",
                "/usr/bin",
                "/bin"
            ]
            let existingPath = env["PATH"] ?? ""
            env["PATH"] = (extraPaths + [existingPath]).filter { !$0.isEmpty }.joined(separator: ":")
            process.environment = env

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let stdoutQueue = DispatchQueue(label: "com.jiong.SuperMonitor.stdout")
            let stderrQueue = DispatchQueue(label: "com.jiong.SuperMonitor.stderr")
            final class DataBox: @unchecked Sendable {
                var data = Data()
            }
            let stdoutBox = DataBox()
            let stderrBox = DataBox()
            let readGroup = DispatchGroup()

            readGroup.enter()
            stdoutQueue.async {
                stdoutBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                readGroup.leave()
            }

            readGroup.enter()
            stderrQueue.async {
                stderrBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                readGroup.leave()
            }

            process.terminationHandler = { terminated in
                readGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                    continuation.resume(
                        returning: ProcessOutput(
                            stdout: stdoutBox.data,
                            stderr: stderrBox.data,
                            exitCode: terminated.terminationStatus
                        )
                    )
                }
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.closeFile()
                stderrPipe.fileHandleForReading.closeFile()
                let errData = error.localizedDescription.data(using: .utf8) ?? Data()
                continuation.resume(returning: ProcessOutput(stdout: Data(), stderr: errData, exitCode: -1))
            }
        }
    }
}

private struct ProcessOutput: Sendable {
    let stdout: Data
    let stderr: Data
    let exitCode: Int32
}
