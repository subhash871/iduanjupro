import Foundation
import SwiftUI

/// One iOS release published on GitHub Releases (main non-`-android` tag carrying an `.ipa` asset).
struct AppReleaseInfo: Identifiable, Equatable {
    let tag: String
    let version: [Int]
    let name: String
    let notes: String
    let ipaUrl: String
    let ipaName: String
    let ipaSize: Int64
    let sha256: String?
    let htmlUrl: String
    var publishedAt: String = ""

    var id: String { tag }
    var versionName: String { version.map(String.init).joined(separator: ".") }

    static let repo = "my-name-is-alan/iDuanJu"
    static let apiURL = "https://api.github.com/repos/\(repo)/releases?per_page=30"
    static let mirrorPresets = ["https://gh-proxy.com/", "https://ghfast.top/"]

    private static let githubHosts: Set<String> = [
        "github.com",
        "api.github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "raw.githubusercontent.com",
    ]

    enum MirrorError: LocalizedError {
        case invalid(String)
        var errorDescription: String? {
            switch self {
            case .invalid(let msg): return msg
            }
        }
    }

    static func normalizeMirrorPrefix(_ raw: String) throws -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("#") {
            cleaned.removeLast()
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return nil }
        guard let comps = URLComponents(string: cleaned),
              comps.scheme?.lowercased() == "https",
              let host = comps.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            throw MirrorError.invalid("更新加速镜像地址格式无效（需以 https:// 开头）")
        }
        if let port = comps.port, port != 443 {
            throw MirrorError.invalid("更新加速镜像仅支持无凭证的公网 https:// 域名（443 端口）")
        }
        if comps.user != nil || comps.password != nil || comps.query != nil || comps.fragment != nil {
            throw MirrorError.invalid("更新加速镜像仅支持无凭证的公网 https:// 域名（443 端口）")
        }
        let lowerHost = host.lowercased()
        if lowerHost == "localhost"
            || lowerHost.hasSuffix(".localhost")
            || lowerHost.hasSuffix(".local")
            || lowerHost.hasSuffix(".internal")
            || isIPLiteral(lowerHost) {
            throw MirrorError.invalid("更新加速镜像仅支持无凭证的公网 https:// 域名（443 端口）")
        }
        let base = comps.url?.absoluteString ?? cleaned
        return base.hasSuffix("/") ? base : base + "/"
    }

    private static func isIPLiteral(_ host: String) -> Bool {
        let stripped = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if stripped.contains(":") { return true }
        let parts = stripped.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4 && parts.allSatisfy({ p in
            guard let n = Int(p), n >= 0, n <= 255 else { return false }
            return !p.isEmpty && p.allSatisfy(\.isNumber)
        }) {
            return true
        }
        return false
    }

    static func applyMirror(_ targetURL: String, mirrorPrefix: String?) -> String {
        guard let prefix = mirrorPrefix?.trimmingCharacters(in: .whitespacesAndNewlines), !prefix.isEmpty,
              let url = URL(string: targetURL),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              githubHosts.contains(host) else {
            return targetURL
        }
        let norm = prefix.hasSuffix("/") ? prefix : prefix + "/"
        return norm + targetURL
    }

    static func mirrorHost(_ mirrorPrefix: String?) -> String {
        guard let raw = mirrorPrefix, !raw.isEmpty, let u = URL(string: raw) else { return "" }
        return u.host ?? ""
    }

    /// Parses leading numeric version segments: `"v1.0.18-release"` / `"1.0.18"` -> `[1, 0, 18]`.
    static func parseVersion(_ s: String) -> [Int]? {
        var trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard let first = trimmed.first, first.isNumber else { return nil }
        var token = ""
        for ch in trimmed {
            if ch.isNumber || ch == "." {
                token.append(ch)
            } else {
                break
            }
        }
        while token.hasSuffix(".") { token.removeLast() }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var nums: [Int] = []
        nums.reserveCapacity(parts.count)
        for p in parts {
            guard let n = Int(p) else { return nil }
            nums.append(n)
        }
        return nums
    }

    static func compare(_ a: [Int], _ b: [Int]) -> Int {
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av < bv ? -1 : 1 }
        }
        return 0
    }

    static func shouldAutoCheck(
        autoCheckEnabled: Bool,
        lastCheckAt: TimeInterval,
        now: TimeInterval,
        interval: TimeInterval
    ) -> Bool {
        autoCheckEnabled && (now - lastCheckAt >= interval)
    }

    /// All non-draft, non-`-android` GitHub releases carrying an `.ipa` asset, sorted by version descending.
    static func allIOS(from data: Data) -> [AppReleaseInfo] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        var candidates: [AppReleaseInfo] = []
        for r in arr {
            let draft = (r["draft"] as? Bool) ?? false
            let tag = (r["tag_name"] as? String) ?? ""
            if draft || tag.isEmpty || tag.lowercased().hasSuffix("-android") { continue }
            guard let ver = parseVersion(tag) else { continue }
            guard let assets = r["assets"] as? [[String: Any]] else { continue }
            guard let ipa = assets.first(where: {
                (($0["name"] as? String) ?? "").lowercased().hasSuffix(".ipa")
            }) else { continue }
            let ipaUrl = (ipa["browser_download_url"] as? String) ?? ""
            guard !ipaUrl.isEmpty else { continue }
            let digest = (ipa["digest"] as? String) ?? ""
            let sha256: String? = digest.hasPrefix("sha256:")
                ? String(digest.dropFirst("sha256:".count)).lowercased()
                : nil
            let title = ((r["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let publishedAt = (r["published_at"] as? String) ?? ""
            candidates.append(AppReleaseInfo(
                tag: tag,
                version: ver,
                name: title.isEmpty ? tag : title,
                notes: (r["body"] as? String) ?? "",
                ipaUrl: ipaUrl,
                ipaName: (ipa["name"] as? String) ?? "iDuanJu.ipa",
                ipaSize: (ipa["size"] as? NSNumber)?.int64Value ?? 0,
                sha256: sha256,
                htmlUrl: (r["html_url"] as? String) ?? "https://github.com/\(repo)/releases/tag/\(tag)",
                publishedAt: publishedAt
            ))
        }
        return candidates.sorted { compare($0.version, $1.version) > 0 }
    }

    /// Picks the newest non-draft, non-`-android` GitHub release that carries an `.ipa` asset.
    static func newestIOS(from data: Data) -> AppReleaseInfo? {
        allIOS(from: data).first
    }

    static func plainNotes(_ md: String) -> String {
        let base: String
        if let range = md.range(of: "### 校验") {
            base = String(md[..<range.lowerBound])
        } else {
            base = md
        }
        let cleanedLines = base
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
            .map { line -> String in
                var s = line
                while s.hasPrefix("#") { s.removeFirst() }
                if s.hasPrefix(" ") && line.hasPrefix("#") { s = s.trimmingCharacters(in: .whitespaces) }
                if s.hasPrefix("> ") { s = String(s.dropFirst(2)) }
                else if s.hasPrefix(">") { s = String(s.dropFirst()) }
                return s.replacingOccurrences(of: "**", with: "")
            }
        var joined = cleanedLines.joined(separator: "\n")
        while joined.contains("\n\n\n") {
            joined = joined.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return joined.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Checks GitHub Releases for newer iOS `.ipa` releases.
/// Automatic launch checks honor `autoCheckEnabled` and are throttled to once every 6 hours.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()
    static let autoInterval: TimeInterval = 6 * 3600

    private static let keyAutoCheck = "appUpdate.autoCheckEnabled"
    private static let keyLastCheck = "appUpdate.lastCheckAt"
    private static let keyIgnoredTag = "appUpdate.ignoredTag"
    private static let keyMirror = "appUpdate.mirrorPrefix"

    typealias DataFetcher = (URL) async throws -> (Data, Int)

    private let defaults: UserDefaults
    private let currentVersionProvider: () -> String
    private let nowProvider: () -> TimeInterval
    private let fetcher: DataFetcher

    @Published var offer: AppReleaseInfo?
    @Published var checking = false
    @Published var autoCheckEnabled: Bool
    @Published var mirrorPrefix: String

    init(
        defaults: UserDefaults = .standard,
        currentVersionProvider: @escaping () -> String = {
            (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        },
        nowProvider: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        fetcher: @escaping DataFetcher = AppUpdater.defaultFetch
    ) {
        self.defaults = defaults
        self.currentVersionProvider = currentVersionProvider
        self.nowProvider = nowProvider
        self.fetcher = fetcher
        if defaults.object(forKey: Self.keyAutoCheck) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = defaults.bool(forKey: Self.keyAutoCheck)
        }
        let savedMirror = defaults.string(forKey: Self.keyMirror) ?? ""
        self.mirrorPrefix = (try? AppReleaseInfo.normalizeMirrorPrefix(savedMirror)) ?? ""
    }

    var currentVersionString: String { currentVersionProvider() }
    var currentVersion: [Int] { AppReleaseInfo.parseVersion(currentVersionString) ?? [] }

    var mirrorLabel: String {
        guard !mirrorPrefix.isEmpty else { return "直连 GitHub" }
        let host = AppReleaseInfo.mirrorHost(mirrorPrefix)
        return host.isEmpty ? "已配置" : host
    }

    func setAutoCheckEnabled(_ enabled: Bool) {
        autoCheckEnabled = enabled
        defaults.set(enabled, forKey: Self.keyAutoCheck)
    }

    func setMirrorPrefix(_ raw: String) -> String? {
        do {
            let norm = try AppReleaseInfo.normalizeMirrorPrefix(raw) ?? ""
            mirrorPrefix = norm
            defaults.set(norm, forKey: Self.keyMirror)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Launch check: skipped immediately when `autoCheckEnabled == false`, throttled to 6h, silent on failure.
    func autoCheck() async {
        let now = nowProvider()
        let last = defaults.double(forKey: Self.keyLastCheck)
        guard AppReleaseInfo.shouldAutoCheck(
            autoCheckEnabled: autoCheckEnabled,
            lastCheckAt: last,
            now: now,
            interval: Self.autoInterval
        ) else { return }
        do {
            let release = try await fetchNewer()
            defaults.set(now, forKey: Self.keyLastCheck)
            if let release, release.tag != defaults.string(forKey: Self.keyIgnoredTag) {
                offer = release
            }
        } catch {
            // Silent on automatic launch check failures
        }
    }

    /// Manual check from 我的 → 检查更新: always queries, ignores ignoredTag, returns status toast when no sheet opens.
    func manualCheck() async -> String? {
        guard !checking else { return nil }
        checking = true
        defer { checking = false }
        do {
            let release = try await fetchNewer()
            defaults.set(nowProvider(), forKey: Self.keyLastCheck)
            if let release {
                offer = release
                return nil
            }
            return "已是最新版本（\(currentVersionString)）"
        } catch {
            let hint = mirrorPrefix.isEmpty ? "（国内网络可在「更新加速镜像」配置加速前缀）" : ""
            return "检查更新失败：\(error.localizedDescription)\(hint)"
        }
    }

    func ignore(_ release: AppReleaseInfo) {
        defaults.set(release.tag, forKey: Self.keyIgnoredTag)
        offer = nil
    }

    func dismiss() {
        offer = nil
    }

    func downloadURL(for release: AppReleaseInfo) -> URL? {
        let target = AppReleaseInfo.applyMirror(release.ipaUrl, mirrorPrefix: mirrorPrefix)
        return URL(string: target) ?? URL(string: release.htmlUrl)
    }

    func releasePageURL(for release: AppReleaseInfo) -> URL? {
        URL(string: release.htmlUrl)
    }

    func fetchReleaseList() async throws -> [AppReleaseInfo] {
        let data = try await fetchReleasesData()
        return AppReleaseInfo.allIOS(from: data)
    }

    private func fetchReleasesData() async throws -> Data {
        var candidates: [String] = []
        if !mirrorPrefix.isEmpty {
            candidates.append(AppReleaseInfo.applyMirror(AppReleaseInfo.apiURL, mirrorPrefix: mirrorPrefix))
        }
        if !candidates.contains(AppReleaseInfo.apiURL) {
            candidates.append(AppReleaseInfo.apiURL)
        }
        var lastError: Error?
        for rawURL in candidates {
            guard let url = URL(string: rawURL) else { continue }
            do {
                let (data, status) = try await fetcher(url)
                if status == 403 || status == 429 {
                    throw NSError(domain: "AppUpdater", code: status, userInfo: [NSLocalizedDescriptionKey: "GitHub 请求过于频繁，请稍后再试"])
                }
                guard (200..<300).contains(status) else {
                    throw NSError(domain: "AppUpdater", code: status, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status)"])
                }
                return data
            } catch {
                lastError = error
            }
        }
        throw lastError ?? NSError(domain: "AppUpdater", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法连接更新服务器"])
    }

    private func fetchNewer() async throws -> AppReleaseInfo? {
        let data = try await fetchReleasesData()
        if let latest = AppReleaseInfo.newestIOS(from: data),
           AppReleaseInfo.compare(latest.version, currentVersion) > 0 {
            return latest
        }
        return nil
    }

    private static func defaultFetch(_ url: URL) async throws -> (Data, Int) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("iDuanJu-iOS", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }
}
