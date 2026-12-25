import Foundation

/// Semantic version parser & comparator supporting tags like `v0.2.0`, `0.1.0-dev`, `1.2.3-beta.1`.
public struct SemanticVersion: Comparable, Codable, Sendable, Equatable, Hashable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        if let pre = prerelease?.trimmingCharacters(in: .whitespacesAndNewlines), !pre.isEmpty {
            self.prerelease = pre
        } else {
            self.prerelease = nil
        }
    }

    public init?(parsing raw: String) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        // Strip build metadata (+...)
        if let plusIdx = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIdx])
        }
        var pre: String?
        if let dashIdx = cleaned.firstIndex(of: "-") {
            pre = String(cleaned[cleaned.index(after: dashIdx)...])
            cleaned = String(cleaned[..<dashIdx])
        }

        let parts = cleaned.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil }) else {
            return nil
        }

        self.init(
            major: parts[0] ?? 0,
            minor: parts.count > 1 ? (parts[1] ?? 0) : 0,
            patch: parts.count > 2 ? (parts[2] ?? 0) : 0,
            prerelease: pre
        )
    }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        if let prerelease {
            return "\(core)-\(prerelease)"
        }
        return core
    }

    public var tagFormatted: String {
        "v\(description)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        // Stable release is always newer than a prerelease of the same core version (e.g. 0.1.0-dev < 0.1.0).
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (let lPre?, let rPre?):
            return lPre.localizedStandardCompare(rPre) == .orderedAscending
        }
    }
}

public struct GitHubReleaseAsset: Codable, Sendable, Equatable {
    public let name: String
    public let downloadURL: URL
    public let size: Int64
    public let contentType: String?

    public init(name: String, downloadURL: URL, size: Int64, contentType: String? = nil) {
        self.name = name
        self.downloadURL = downloadURL
        self.size = size
        self.contentType = contentType
    }
}

public struct GitHubReleaseInfo: Codable, Sendable, Equatable {
    public let tagName: String
    public let version: SemanticVersion
    public let title: String
    public let releaseNotes: String
    public let htmlURL: URL
    public let publishedAt: Date?
    public let zipAsset: GitHubReleaseAsset?
    public let sha256Asset: GitHubReleaseAsset?
    public let dmgAsset: GitHubReleaseAsset?

    public init(
        tagName: String,
        version: SemanticVersion,
        title: String,
        releaseNotes: String,
        htmlURL: URL,
        publishedAt: Date?,
        zipAsset: GitHubReleaseAsset?,
        sha256Asset: GitHubReleaseAsset?,
        dmgAsset: GitHubReleaseAsset?
    ) {
        self.tagName = tagName
        self.version = version
        self.title = title
        self.releaseNotes = releaseNotes
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.zipAsset = zipAsset
        self.sha256Asset = sha256Asset
        self.dmgAsset = dmgAsset
    }
}

public enum AppUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(checkedAt: Date, latestVersion: String)
    case available(GitHubReleaseInfo)
    case downloading(release: GitHubReleaseInfo, progress: Double, receivedBytes: Int64, totalBytes: Int64)
    case verifying(release: GitHubReleaseInfo)
    case installing(release: GitHubReleaseInfo)
    case error(String)

    public var availableRelease: GitHubReleaseInfo? {
        switch self {
        case .available(let release),
             .downloading(let release, _, _, _),
             .verifying(let release),
             .installing(let release):
            return release
        default:
            return nil
        }
    }

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }
}

public enum GitHubReleaseParserError: Error, LocalizedError, Equatable {
    case invalidJSON
    case missingOrInvalidVersion(String)
    case invalidReleaseURL

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "无法解析 GitHub Release 接口返回数据"
        case .missingOrInvalidVersion(let tag):
            return "无效的发布版本号标签：\(tag)"
        case .invalidReleaseURL:
            return "GitHub Release 链接格式无效"
        }
    }
}

/// Pure, cross-platform parser for GitHub Releases REST API responses and `.sha256` checksum files.
public enum GitHubReleaseParser {
    private struct RawRelease: Decodable {
        let tagName: String
        let name: String?
        let body: String?
        let htmlUrl: String
        let publishedAt: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [RawAsset]?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case htmlUrl = "html_url"
            case publishedAt = "published_at"
            case draft
            case prerelease
            case assets
        }
    }

    private struct RawAsset: Decodable {
        let name: String
        let browserDownloadUrl: String
        let size: Int64?
        let contentType: String?

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadUrl = "browser_download_url"
            case size
            case contentType = "content_type"
        }
    }

    public static func parseLatestRelease(data: Data, preferredArch: String = "arm64") throws -> GitHubReleaseInfo {
        let decoder = JSONDecoder()
        guard let raw = try? decoder.decode(RawRelease.self, from: data) else {
            throw GitHubReleaseParserError.invalidJSON
        }
        guard let version = SemanticVersion(parsing: raw.tagName) else {
            throw GitHubReleaseParserError.missingOrInvalidVersion(raw.tagName)
        }
        guard let htmlURL = URL(string: raw.htmlUrl), htmlURL.scheme?.lowercased() == "https" else {
            throw GitHubReleaseParserError.invalidReleaseURL
        }

        let assets: [GitHubReleaseAsset] = (raw.assets ?? []).compactMap { item in
            guard let url = URL(string: item.browserDownloadUrl) else { return nil }
            return GitHubReleaseAsset(
                name: item.name,
                downloadURL: url,
                size: item.size ?? 0,
                contentType: item.contentType
            )
        }

        let archLower = preferredArch.lowercased()
        let zipAsset = assets.first { asset in
            let lower = asset.name.lowercased()
            return lower.hasSuffix(".zip") && (lower.contains(archLower) || lower.contains("universal"))
        } ?? assets.first { $0.name.lowercased().hasSuffix(".zip") }

        let sha256Asset: GitHubReleaseAsset? = {
            if let zip = zipAsset {
                let exactName = (zip.name + ".sha256").lowercased()
                if let exact = assets.first(where: { $0.name.lowercased() == exactName }) {
                    return exact
                }
            }
            return assets.first { $0.name.lowercased().hasSuffix(".zip.sha256") }
        }()

        let dmgAsset = assets.first { asset in
            let lower = asset.name.lowercased()
            return lower.hasSuffix(".dmg") && (lower.contains(archLower) || lower.contains("universal"))
        } ?? assets.first { $0.name.lowercased().hasSuffix(".dmg") }

        let publishedDate = raw.publishedAt.flatMap { parseISO8601($0) }
        let title = (raw.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? raw.tagName
        let notes = raw.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return GitHubReleaseInfo(
            tagName: raw.tagName,
            version: version,
            title: title,
            releaseNotes: notes,
            htmlURL: htmlURL,
            publishedAt: publishedDate,
            zipAsset: zipAsset,
            sha256Asset: sha256Asset,
            dmgAsset: dmgAsset
        )
    }

    /// Parses standard `shasum -a 256` output (e.g. `<64-hex>  SuperMonitor-0.2.0-arm64.zip`) or a bare 64-hex hash.
    public static func parseSHA256Text(_ text: String, expectedFileName: String? = nil) -> String? {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let expected = expectedFileName?.lowercased() {
            for line in lines where line.lowercased().contains(expected) {
                if let hash = extractHex64(from: line) {
                    return hash
                }
            }
        }

        for line in lines {
            if let hash = extractHex64(from: line) {
                return hash
            }
        }
        return nil
    }

    /// Validates that a GitHub Release download URL uses HTTPS and belongs to GitHub's official download hosts.
    public static func isTrustedGitHubDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return host == "github.com"
            || host == "api.github.com"
            || host.hasSuffix(".githubusercontent.com")
    }

    private static func extractHex64(from line: String) -> String? {
        guard let token = line.split(whereSeparator: \.isWhitespace).first else { return nil }
        let candidate = token.lowercased()
        guard candidate.count == 64,
              candidate.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
            return nil
        }
        return candidate
    }

    private static func parseISO8601(_ str: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: str) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: str)
    }
}
