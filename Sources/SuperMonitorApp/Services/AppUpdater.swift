import AppKit
import CryptoKit
import Foundation
import SuperMonitorCore

/// Lightweight native macOS GitHub Releases updater (Scheme A — zero third-party frameworks).
/// Checks GitHub Releases API, downloads `.zip` via URLSession (zero browser Quarantine xattr),
/// verifies SHA-256 via CryptoKit, unpacks via `ditto`, and atomically swaps + relaunches the `.app`.
actor AppUpdater {
    static let defaultGitHubRepo = "Jiongoh/SuperMonitor"

    let githubRepo: String
    let currentVersionString: String
    let currentVersion: SemanticVersion
    let currentBundleURL: URL
    let currentBundleIdentifier: String

    init(
        githubRepo: String? = nil,
        bundle: Bundle = .main
    ) {
        let plistRepo = (bundle.object(forInfoDictionaryKey: "SuperMonitorGitHubRepo") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.githubRepo = githubRepo ?? ((plistRepo?.isEmpty == false) ? plistRepo! : Self.defaultGitHubRepo)
        let rawVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.currentVersionString = (rawVersion?.isEmpty == false) ? rawVersion! : "0.1.0"
        self.currentVersion = SemanticVersion(parsing: self.currentVersionString)
            ?? SemanticVersion(major: 0, minor: 1, patch: 0)
        self.currentBundleURL = bundle.bundleURL
        self.currentBundleIdentifier = bundle.bundleIdentifier ?? "com.jiong.SuperMonitor"
    }

    var isRunningDevBuild: Bool {
        currentBundleURL.path.contains("/.dev-build/")
    }

    /// Checks GitHub's latest release endpoint and compares semantic version against current app.
    func checkForUpdates() async -> AppUpdateState {
        guard let url = URL(string: "https://api.github.com/repos/\(githubRepo)/releases/latest") else {
            return .error("无效的 GitHub 仓库配置：\(githubRepo)")
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("SuperMonitor/\(currentVersionString)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .error("GitHub 返回了无效响应")
            }

            switch http.statusCode {
            case 200:
                let release = try GitHubReleaseParser.parseLatestRelease(
                    data: data,
                    preferredArch: Self.currentArchitecture
                )
                if release.version > currentVersion {
                    return .available(release)
                } else {
                    return .upToDate(checkedAt: Date(), latestVersion: release.tagName)
                }
            case 404:
                return .upToDate(checkedAt: Date(), latestVersion: "v\(currentVersionString)（暂无 Release）")
            case 403:
                return .error("GitHub API 达到匿名频率限制，请稍后再试")
            default:
                return .error("检查更新失败（HTTP \(http.statusCode)）")
            }
        } catch {
            return .error("网络请求失败：\(error.localizedDescription)")
        }
    }

    /// Downloads, verifies SHA-256, unpacks, validates bundle, and schedules atomic replacement + relaunch.
    func downloadAndInstall(
        release: GitHubReleaseInfo,
        onState: @escaping @Sendable (AppUpdateState) -> Void
    ) async -> Result<Void, UpdateInstallError> {
        guard let zipAsset = release.zipAsset else {
            return .failure(.missingZipAsset)
        }
        guard GitHubReleaseParser.isTrustedGitHubDownloadURL(zipAsset.downloadURL) else {
            return .failure(.untrustedDownloadURL(zipAsset.downloadURL.absoluteString))
        }

        // Determine target .app installation destination safely.
        let targetAppURL: URL
        if isRunningDevBuild {
            let installedApp = URL(fileURLWithPath: "/Applications/SuperMonitor.app")
            guard FileManager.default.fileExists(atPath: installedApp.path) else {
                return .failure(.devBuildNotInstalled)
            }
            targetAppURL = installedApp
        } else if currentBundleURL.pathExtension.lowercased() == "app" {
            targetAppURL = currentBundleURL
        } else {
            return .failure(.unsupportedBundlePath(currentBundleURL.path))
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SuperMonitor-Update-\(UUID().uuidString)", isDirectory: true)
        let zipDest = workDir.appendingPathComponent(zipAsset.name)
        let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        } catch {
            return .failure(.ioError("创建临时目录失败：\(error.localizedDescription)"))
        }

        // 1. Download `.zip` with streaming progress
        onState(.downloading(release: release, progress: 0, receivedBytes: 0, totalBytes: zipAsset.size))
        let downloader = ProgressFileDownloader()
        do {
            try await downloader.download(from: zipAsset.downloadURL, to: zipDest, expectedSize: zipAsset.size) { received, total in
                let progress = total > 0 ? min(max(Double(received) / Double(total), 0), 1) : 0
                onState(.downloading(release: release, progress: progress, receivedBytes: received, totalBytes: total))
            }
        } catch {
            try? FileManager.default.removeItem(at: workDir)
            return .failure(.downloadFailed(error.localizedDescription))
        }

        // 2. Verify SHA-256 checksum via CryptoKit
        onState(.verifying(release: release))
        if let shaAsset = release.sha256Asset {
            guard GitHubReleaseParser.isTrustedGitHubDownloadURL(shaAsset.downloadURL) else {
                try? FileManager.default.removeItem(at: workDir)
                return .failure(.untrustedDownloadURL(shaAsset.downloadURL.absoluteString))
            }
            do {
                var shaReq = URLRequest(url: shaAsset.downloadURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                shaReq.setValue("SuperMonitor/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
                let (shaData, shaResp) = try await URLSession.shared.data(for: shaReq)
                guard let http = shaResp as? HTTPURLResponse, http.statusCode == 200,
                      let shaText = String(data: shaData, encoding: .utf8),
                      let expectedHash = GitHubReleaseParser.parseSHA256Text(shaText, expectedFileName: zipAsset.name) else {
                    try? FileManager.default.removeItem(at: workDir)
                    return .failure(.checksumUnavailable)
                }

                let actualHash = try Self.computeSHA256(fileURL: zipDest)
                guard actualHash == expectedHash else {
                    try? FileManager.default.removeItem(at: workDir)
                    return .failure(.checksumMismatch(expected: expectedHash, actual: actualHash))
                }
            } catch let err as UpdateInstallError {
                try? FileManager.default.removeItem(at: workDir)
                return .failure(err)
            } catch {
                try? FileManager.default.removeItem(at: workDir)
                return .failure(.ioError("校验文件下载失败：\(error.localizedDescription)"))
            }
        } else {
            try? FileManager.default.removeItem(at: workDir)
            return .failure(.checksumUnavailable)
        }

        // 3. Unpack via `/usr/bin/ditto` (preserves symlinks, permissions, and code signatures cleanly)
        onState(.installing(release: release))
        do {
            try Self.runProcess(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", zipDest.path, extractDir.path]
            )
        } catch {
            try? FileManager.default.removeItem(at: workDir)
            return .failure(.extractFailed(error.localizedDescription))
        }

        // 4. Validate extracted SuperMonitor.app structure & bundle identifier
        guard let stagedApp = Self.locateAppBundle(in: extractDir) else {
            try? FileManager.default.removeItem(at: workDir)
            return .failure(.invalidAppBundle("解压产物中未找到 SuperMonitor.app"))
        }

        let stagedPlistURL = stagedApp.appendingPathComponent("Contents/Info.plist")
        guard let plistDict = NSDictionary(contentsOf: stagedPlistURL),
              let stagedBundleID = plistDict["CFBundleIdentifier"] as? String,
              stagedBundleID.hasPrefix("com.jiong.SuperMonitor") else {
            try? FileManager.default.removeItem(at: workDir)
            return .failure(.invalidAppBundle("新版应用的 Bundle ID 校验不匹配"))
        }

        let stagedExec = stagedApp.appendingPathComponent("Contents/MacOS/SuperMonitorApp")
        guard FileManager.default.isExecutableFile(atPath: stagedExec.path) else {
            try? FileManager.default.removeItem(at: workDir)
            return .failure(.invalidAppBundle("新版应用缺少可执行文件"))
        }

        // 5. Launch detached atomic swap & relaunch helper script
        let targetParent = targetAppURL.deletingLastPathComponent()
        let needsElevation = !FileManager.default.isWritableFile(atPath: targetParent.path)
            || (FileManager.default.fileExists(atPath: targetAppURL.path)
                && !FileManager.default.isWritableFile(atPath: targetAppURL.path))

        do {
            try Self.launchDetachedSwapScript(
                stagedApp: stagedApp,
                targetApp: targetAppURL,
                workDir: workDir,
                waitForPID: isRunningDevBuild ? 0 : ProcessInfo.processInfo.processIdentifier,
                needsElevation: needsElevation
            )
        } catch {
            try? FileManager.default.removeItem(at: workDir)
            return .failure(.installFailed(error.localizedDescription))
        }

        return .success(())
    }

    // MARK: - Helpers

    private static var currentArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "arm64"
        #endif
    }

    private static func computeSHA256(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func locateAppBundle(in dir: URL) -> URL? {
        let direct = dir.appendingPathComponent("SuperMonitor.app")
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        if let items = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            if let found = items.first(where: { $0.pathExtension.lowercased() == "app" }) {
                return found
            }
        }
        return nil
    }

    private static func runProcess(executable: String, arguments: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let stderr = Pipe()
        proc.standardError = stderr
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errText = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw UpdateInstallError.extractFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func launchDetachedSwapScript(
        stagedApp: URL,
        targetApp: URL,
        workDir: URL,
        waitForPID: Int32,
        needsElevation: Bool
    ) throws {
        let scriptURL = workDir.appendingPathComponent("swap-and-relaunch.sh")
        let backupApp = workDir.appendingPathComponent("SuperMonitor.app.backup")

        let qStaged = shellQuote(stagedApp.path)
        let qTarget = shellQuote(targetApp.path)
        let qBackup = shellQuote(backupApp.path)
        let qWorkDir = shellQuote(workDir.path)

        let swapBlock: String
        if needsElevation {
            let escapedCmd = "rm -rf \(qBackup) && ( [ ! -e \(qTarget) ] || mv \(qTarget) \(qBackup) ) && mv \(qStaged) \(qTarget) && xattr -dr com.apple.quarantine \(qTarget) 2>/dev/null || true"
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            swapBlock = """
            /usr/bin/osascript -e "do shell script \\"\(escapedCmd)\\" with administrator privileges"
            """
        } else {
            swapBlock = """
            rm -rf \(qBackup)
            if [ -e \(qTarget) ]; then
              mv \(qTarget) \(qBackup)
            fi
            if mv \(qStaged) \(qTarget); then
              xattr -dr com.apple.quarantine \(qTarget) 2>/dev/null || true
            else
              if [ -e \(qBackup) ]; then
                mv \(qBackup) \(qTarget)
              fi
              exit 1
            fi
            """
        }

        let waitBlock: String
        if waitForPID > 0 {
            waitBlock = """
            PID=\(waitForPID)
            for _ in $(seq 1 150); do
              if ! kill -0 "$PID" 2>/dev/null; then
                break
              fi
              sleep 0.1
            done
            """
        } else {
            waitBlock = "sleep 0.3"
        }

        let script = """
        #!/bin/sh
        set -eu
        \(waitBlock)
        \(swapBlock)
        /usr/bin/open \(qTarget)
        sleep 1
        rm -rf \(qWorkDir)
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [scriptURL.path]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }
}

enum UpdateInstallError: Error, LocalizedError {
    case missingZipAsset
    case untrustedDownloadURL(String)
    case devBuildNotInstalled
    case unsupportedBundlePath(String)
    case downloadFailed(String)
    case checksumUnavailable
    case checksumMismatch(expected: String, actual: String)
    case extractFailed(String)
    case invalidAppBundle(String)
    case installFailed(String)
    case ioError(String)

    var errorDescription: String? {
        switch self {
        case .missingZipAsset:
            return "该 GitHub Release 未包含可自动更新的 .zip 安装包"
        case .untrustedDownloadURL(let url):
            return "拒绝不受信任的下载地址：\(url)"
        case .devBuildNotInstalled:
            return "当前为本地开发构建 (.dev-build)，请先安装一次正式 .dmg 到 /Applications 后再测试自动更新"
        case .unsupportedBundlePath(let path):
            return "不支持从当前路径自动替换：\(path)"
        case .downloadFailed(let msg):
            return "下载更新包失败：\(msg)"
        case .checksumUnavailable:
            return "该 Release 缺少 .sha256 校验文件，已中止更新以保障安全"
        case .checksumMismatch:
            return "更新包 SHA-256 完整性校验失败，已自动丢弃下载文件"
        case .extractFailed(let msg):
            return "解压更新包失败：\(msg)"
        case .invalidAppBundle(let msg):
            return "更新包校验失败：\(msg)"
        case .installFailed(let msg):
            return "替换安装失败：\(msg)"
        case .ioError(let msg):
            return msg
        }
    }
}

/// Streaming URLSession download helper with real-time progress callback (zero browser Quarantine xattr).
private final class ProgressFileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<Void, Error>?
    private var destinationURL: URL?
    private var expectedSize: Int64 = 0
    private var onProgress: (@Sendable (Int64, Int64) -> Void)?
    private var session: URLSession?

    func download(
        from url: URL,
        to destination: URL,
        expectedSize: Int64,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        self.destinationURL = destination
        self.expectedSize = expectedSize
        self.onProgress = onProgress

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 300
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            self.session = session
            var request = URLRequest(url: url)
            request.setValue("SuperMonitor-Updater", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)
            task.resume()
        }
        session?.finishTasksAndInvalidate()
        session = nil
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
        onProgress?(totalBytesWritten, total)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let dest = destinationURL else {
            resumeOnce(with: .failure(UpdateInstallError.ioError("缺少下载目标路径")))
            return
        }
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            resumeOnce(with: .failure(UpdateInstallError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            resumeOnce(with: .success(()))
        } catch {
            resumeOnce(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            resumeOnce(with: .failure(error))
        }
    }

    private func resumeOnce(with result: Result<Void, Error>) {
        guard let cont = continuation else { return }
        continuation = nil
        cont.resume(with: result)
    }
}
