import AppKit
import Carbon
import Foundation
import SuperMonitorCore
import UserNotifications

struct LocalIMessageAccountInfo: Equatable, Sendable {
    let primaryAlias: String?
    let allAliases: [String]
    let isOnline: Bool

    var displayText: String {
        if let primaryAlias, !primaryAlias.isEmpty {
            return primaryAlias
        }
        return isOnline ? "已登录（未读到别名）" : "未登录 iMessage"
    }

    func matches(recipient: String) -> Bool {
        let normalized = recipient.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        return allAliases.contains { $0.lowercased() == normalized }
    }
}

enum IMessagePermissionStatus: Equatable, Sendable {
    case authorized
    case notDetermined
    case denied
    case messagesNotRunning
    case unknown(Int32)

    var label: String {
        switch self {
        case .authorized:         return "已授权"
        case .notDetermined:      return "未申请"
        case .denied:             return "已拒绝"
        case .messagesNotRunning: return "信息未启动"
        case .unknown:            return "未知"
        }
    }
}

struct DispatchReport: Equatable, Sendable {
    var macOSSent: Bool = false
    var macOSError: String?
    var iMessageSent: Bool = false
    var iMessageError: String?
}

/// Native notification & in-process iMessage dispatcher bound directly inside SuperMonitor.app.
/// - Zero LaunchAgents, zero external daemons or shell scripts.
/// - Uses Apple's official `AEDeterminePermissionToAutomateTarget` to check/prompt Automation permission
///   for `com.apple.MobileSMS` (`Messages.app`), and in-process `NSAppleScript` to send iMessages.
actor NotificationDispatcher {
    private static let messagesBundleID = "com.apple.MobileSMS"

    // MARK: - Dispatch Quota Alert or Test Message

    func dispatch(event: QuotaAlertEvent, settings: AlertSettings) async -> DispatchReport {
        await dispatchRaw(
            id: event.id,
            title: event.title,
            body: event.body,
            isCritical: event.kind == .critical,
            settings: settings
        )
    }

    func sendTestAlert(settings: AlertSettings) async -> DispatchReport {
        let nowStr = Self.timeFormatter.string(from: Date())
        return await dispatchRaw(
            id: "supermonitor-test-\(Int(Date().timeIntervalSince1970))",
            title: "SuperMonitor 测试提醒",
            body: "额度提醒通道已连通（\(nowStr)）。当任意 AI 平台剩余额度偏低或满血重置时，将在此推送提醒。",
            isCritical: false,
            settings: settings
        )
    }

    private func dispatchRaw(
        id: String,
        title: String,
        body: String,
        isCritical: Bool,
        settings: AlertSettings
    ) async -> DispatchReport {
        var report = DispatchReport()

        if settings.enableMacOSNotification {
            let macResult = await sendMacOSNotification(id: id, title: title, body: body, isCritical: isCritical)
            switch macResult {
            case .success:
                report.macOSSent = true
            case .failure(let err):
                report.macOSError = err.localizedDescription
            }
        }

        if settings.enableIMessage {
            let recipient = settings.iMessageRecipient.trimmingCharacters(in: .whitespacesAndNewlines)
            if recipient.isEmpty {
                report.iMessageError = "请先填写接收 iMessage 的 Apple ID 邮箱或手机号"
            } else {
                let messageText = "[\(title)] \(body)"
                let imResult = await sendIMessage(to: recipient, text: messageText)
                switch imResult {
                case .success:
                    report.iMessageSent = true
                case .failure(let err):
                    report.iMessageError = err.localizedDescription
                }
            }
        }

        return report
    }

    // MARK: - macOS Native UNUserNotificationCenter

    private func sendMacOSNotification(
        id: String,
        title: String,
        body: String,
        isCritical: Bool
    ) async -> Result<Void, Error> {
        // UNUserNotificationCenter requires running from a valid .app bundle with CFBundleIdentifier.
        guard Bundle.main.bundleIdentifier != nil else {
            return .failure(DispatcherError.missingBundleIdentifier)
        }

        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            guard granted else {
                return .failure(DispatcherError.macOSNotificationDenied)
            }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.interruptionLevel = isCritical ? .timeSensitive : .active

            let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
            try await center.add(request)
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Read-Only Detection of Mac's Currently Signed-In iMessage Sender Account

    /// Reads the currently signed-in iMessage Apple ID via:
    /// 1. `cfprefsd` (`UserDefaults(suiteName: "com.apple.madrid")`) — works even without Full Disk Access
    /// 2. Direct plist fallback (`~/Library/Preferences/com.apple.madrid.plist`)
    /// 3. Live `Messages.app` AppleScript (`description` of iMessage account) when Automation is authorized.
    func detectLocalIMessageAccount(allowAppleScriptFallback: Bool = true) async -> LocalIMessageAccountInfo {
        var selectedAliases: [String] = []
        var allAliases: [String] = []
        var isOnline = false

        // Source 1: cfprefsd (works cleanly even in independent .app without Full Disk Access)
        if let imServiceDefaults = UserDefaults(suiteName: "com.apple.imservice.ids.iMessage") {
            if let online = imServiceDefaults.array(forKey: "OnlineAccounts"), !online.isEmpty {
                isOnline = true
            } else if let active = imServiceDefaults.array(forKey: "ActiveAccounts"), !active.isEmpty {
                isOnline = true
            }
        }
        if let madridDefaults = UserDefaults(suiteName: "com.apple.madrid"),
           let aliasDict = madridDefaults.dictionary(forKey: "IMD-IDS-Aliases") {
            selectedAliases = aliasDict["selectedAliases"] as? [String] ?? []
            allAliases = aliasDict["allAliases"] as? [String] ?? []
        }

        // Source 2: direct plist fallback
        if selectedAliases.isEmpty && allAliases.isEmpty {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let madridPath = "\(home)/Library/Preferences/com.apple.madrid.plist"
            let imServicePath = "\(home)/Library/Preferences/com.apple.imservice.ids.iMessage.plist"

            if let data = FileManager.default.contents(atPath: imServicePath),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                if let online = plist["OnlineAccounts"] as? [Any], !online.isEmpty {
                    isOnline = true
                } else if let active = plist["ActiveAccounts"] as? [Any], !active.isEmpty {
                    isOnline = true
                }
            }

            if let data = FileManager.default.contents(atPath: madridPath),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let aliasDict = plist["IMD-IDS-Aliases"] as? [String: Any] {
                selectedAliases = aliasDict["selectedAliases"] as? [String] ?? []
                allAliases = aliasDict["allAliases"] as? [String] ?? []
            }
        }

        // Source 3: live Messages.app AppleScript query (only if already authorized — never pops an unexpected prompt)
        if selectedAliases.isEmpty && allAliases.isEmpty && allowAppleScriptFallback {
            let perm = await checkIMessagePermission(promptUser: false)
            if perm == .authorized, let liveAccount = await queryMessagesSignedInAccountViaAppleScript() {
                selectedAliases = [liveAccount]
                allAliases = [liveAccount]
                isOnline = true
            }
        }

        let cleanedSelected = selectedAliases.map(Self.cleanAlias)
        let cleanedAll = allAliases.map(Self.cleanAlias)
        let orderedAliases = cleanedSelected + cleanedAll.filter { !cleanedSelected.contains($0) }
        let primary = orderedAliases.first(where: { !$0.isEmpty })
        if primary != nil && !isOnline {
            isOnline = true
        }

        return LocalIMessageAccountInfo(
            primaryAlias: primary,
            allAliases: orderedAliases.filter { !$0.isEmpty },
            isOnline: isOnline
        )
    }

    private func queryMessagesSignedInAccountViaAppleScript() async -> String? {
        let scriptSource = """
        tell application id "com.apple.MobileSMS"
            set targetService to 1st account whose service type = iMessage
            return description of targetService
        end tell
        """
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                guard let script = NSAppleScript(source: scriptSource) else {
                    continuation.resume(returning: nil)
                    return
                }
                var err: NSDictionary?
                let result = script.executeAndReturnError(&err)
                guard err == nil, let raw = result.stringValue, !raw.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: Self.cleanAlias(raw))
            }
        }
    }

    private nonisolated static func cleanAlias(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["E:", "P:", "mailto:", "tel:"] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Native In-Process iMessage Permission & Sending (Zero LaunchAgent!)

    /// Checks (or actively prompts via macOS Automation dialog when `promptUser == true`)
    /// whether SuperMonitor is allowed to automate `Messages.app` (`com.apple.MobileSMS`).
    /// Runs off the main thread as required by Apple's `AEDeterminePermissionToAutomateTarget` contract.
    func checkIMessagePermission(promptUser: Bool) async -> IMessagePermissionStatus {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                // Ensure Messages.app is running if we are actively requesting permission so TCC can bind cleanly.
                if promptUser {
                    Self.ensureMessagesAppLaunchedInBackground()
                }

                var targetDesc = AEDesc()
                let bundleBytes = Array(Self.messagesBundleID.utf8)
                let createStatus = bundleBytes.withUnsafeBytes { rawBuf -> OSErr in
                    AECreateDesc(
                        DescType(typeApplicationBundleID),
                        rawBuf.baseAddress,
                        bundleBytes.count,
                        &targetDesc
                    )
                }

                guard createStatus == noErr else {
                    continuation.resume(returning: .unknown(Int32(createStatus)))
                    return
                }
                defer { AEDisposeDesc(&targetDesc) }

                let status = AEDeterminePermissionToAutomateTarget(
                    &targetDesc,
                    AEEventClass(typeWildCard),
                    AEEventID(typeWildCard),
                    promptUser
                )

                switch status {
                case noErr:
                    continuation.resume(returning: .authorized)
                case OSStatus(errAEEventWouldRequireUserConsent):
                    continuation.resume(returning: .notDetermined)
                case OSStatus(errAEEventNotPermitted):
                    continuation.resume(returning: .denied)
                case OSStatus(procNotFound):
                    continuation.resume(returning: .messagesNotRunning)
                default:
                    continuation.resume(returning: .unknown(status))
                }
            }
        }
    }

    /// Sends an iMessage directly from SuperMonitor's own process via `NSAppleScript` (no LaunchAgent / osascript).
    func sendIMessage(to recipient: String, text: String) async -> Result<Void, Error> {
        let perm = await checkIMessagePermission(promptUser: true)
        switch perm {
        case .denied:
            return .failure(DispatcherError.iMessagePermissionDenied)
        case .authorized, .messagesNotRunning, .notDetermined, .unknown:
            break
        }

        let escapedRecipient = Self.escapeAppleScriptString(recipient)
        let escapedText = Self.escapeAppleScriptString(text)

        let scriptSource = """
        tell application id "com.apple.MobileSMS"
            set targetService to 1st account whose service type = iMessage
            set targetParticipant to participant "\(escapedRecipient)" of targetService
            send "\(escapedText)" to targetParticipant
        end tell
        """

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let appleScript = NSAppleScript(source: scriptSource) else {
                    continuation.resume(returning: .failure(DispatcherError.iMessageScriptBuildFailed))
                    return
                }

                var errorDict: NSDictionary?
                appleScript.executeAndReturnError(&errorDict)

                if let errorDict {
                    let errNum = (errorDict[NSAppleScript.errorNumber] as? Int) ?? 0
                    let errMsg = (errorDict[NSAppleScript.errorMessage] as? String) ?? "发送失败"
                    if errNum == -1743 {
                        continuation.resume(returning: .failure(DispatcherError.iMessagePermissionDenied))
                    } else if errNum == -1728 {
                        continuation.resume(returning: .failure(DispatcherError.iMessageBuddyNotFound(recipient)))
                    } else {
                        continuation.resume(returning: .failure(DispatcherError.iMessageFailed("\(errMsg) (\(errNum))")))
                    }
                } else {
                    continuation.resume(returning: .success(()))
                }
            }
        }
    }

    @MainActor
    static func openAutomationPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    private nonisolated static func ensureMessagesAppLaunchedInBackground() {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: messagesBundleID)
        guard running.isEmpty else { return }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: messagesBundleID) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.hides = true
            let sem = DispatchSemaphore(value: 0)
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 2.5)
        }
    }

    private nonisolated static func escapeAppleScriptString(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

enum DispatcherError: LocalizedError {
    case missingBundleIdentifier
    case macOSNotificationDenied
    case iMessagePermissionDenied
    case iMessageScriptBuildFailed
    case iMessageBuddyNotFound(String)
    case iMessageFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingBundleIdentifier:
            return "当前非标准 .app 包环境，无法触发 macOS 系统通知"
        case .macOSNotificationDenied:
            return "macOS 系统通知未授权，请在「系统设置 → 通知」中允许 SuperMonitor"
        case .iMessagePermissionDenied:
            return "未获准控制「信息」App，请点击「前往系统设置」在「隐私与安全性 → 自动化」中勾选允许"
        case .iMessageScriptBuildFailed:
            return "初始化 AppleScript 失败"
        case .iMessageBuddyNotFound(let recipient):
            return "未在「信息」中找到联系人 \(recipient)。请先在 Mac「信息」里手动给该账号发过至少一条消息建立会话后再试"
        case .iMessageFailed(let detail):
            return "iMessage 发送失败：\(detail)"
        }
    }
}
