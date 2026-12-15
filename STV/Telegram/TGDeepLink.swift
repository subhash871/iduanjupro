import Foundation
import SwiftUI

/// Unified parser for Telegram URLs (`t.me/...`, `tg://...`, and `@username` mentions) so post links,
/// inline buttons, link previews and bot replies route inside the app instead of jumping to Safari / Telegram.
enum TGDeepLink: Hashable {
    case bot(TGBotLink)
    case channel(username: String, msgId: Int?)
    case privateChat(chatId: Int64, msgId: Int?)
    case invite(link: String)

    static let reservedSegments: Set<String> = [
        "iv", "share", "addstickers", "addemoji", "addtheme", "setlanguage",
        "proxy", "socks", "bg", "login", "contact", "nft", "giftcode",
        "boost", "addlist", "c", "joinchat", "s"
    ]

    static let webHosts: Set<String> = [
        "t.me", "www.t.me", "telegram.me", "www.telegram.me", "telegram.dog", "www.telegram.dog"
    ]

    static func isTelegramWebHost(_ host: String) -> Bool {
        let low = host.lowercased()
        if webHosts.contains(low) { return true }
        if let baseHost = URL(string: TGClient.base)?.host?.lowercased(), !baseHost.isEmpty, low == baseHost {
            return true
        }
        return false
    }

    static func isValidUsername(_ raw: String) -> Bool {
        guard raw.count >= 4, raw.count <= 64,
              let first = raw.unicodeScalars.first,
              first.isASCII, CharacterSet.letters.contains(first) else { return false }
        return raw.unicodeScalars.allSatisfy { s in
            s.isASCII && (CharacterSet.alphanumerics.contains(s) || s == "_")
        }
    }

    init?(string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("@") {
            let name = String(trimmed.dropFirst())
            guard Self.isValidUsername(name), !Self.reservedSegments.contains(name.lowercased()) else { return nil }
            self = .channel(username: name, msgId: nil)
            return
        }
        var candidate = trimmed
        let low = candidate.lowercased()
        if Self.webHosts.contains(where: { low.hasPrefix($0 + "/") }) {
            candidate = "https://" + candidate
        }
        guard let url = URL(string: candidate) else { return nil }
        self.init(url: url)
    }

    init?(url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = c.scheme?.lowercased() else { return nil }

        func queryValue(_ name: String) -> String? {
            c.queryItems?.first(where: { $0.name.lowercased() == name })?.value
        }

        if scheme == "tg" {
            let rawAction = (c.host?.isEmpty == false ? c.host : c.path) ?? ""
            let action = rawAction.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            switch action {
            case "resolve":
                guard let domain = queryValue("domain"),
                      Self.isValidUsername(domain),
                      !Self.reservedSegments.contains(domain.lowercased()) else { return nil }
                if let payload = queryValue("start") ?? queryValue("startapp"),
                   domain.lowercased().hasSuffix("bot") {
                    self = .bot(TGBotLink(bot: domain, payload: payload))
                    return
                }
                let post = queryValue("post").flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
                self = .channel(username: domain, msgId: post)
                return
            case "privatepost":
                guard let rawId = queryValue("channel").flatMap(Int64.init), rawId > 0 else { return nil }
                let post = queryValue("post").flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
                self = .privateChat(chatId: -1_000_000_000_000 - rawId, msgId: post)
                return
            case "join":
                guard let hash = queryValue("invite"), !hash.isEmpty else { return nil }
                self = .invite(link: "https://t.me/+\(hash)")
                return
            default:
                return nil
            }
        }

        guard scheme == "http" || scheme == "https",
              let host = c.host?.lowercased(),
              Self.isTelegramWebHost(host) else { return nil }

        let segs = c.path.split(separator: "/").map(String.init)
        guard let first = segs.first else { return nil }
        let low = first.lowercased()

        if first.hasPrefix("+") {
            let hash = String(first.dropFirst())
            guard !hash.isEmpty else { return nil }
            self = .invite(link: "https://t.me/+\(hash)")
            return
        }
        if low == "joinchat" {
            guard segs.count >= 2, !segs[1].isEmpty else { return nil }
            self = .invite(link: "https://t.me/joinchat/\(segs[1])")
            return
        }
        if low == "c" {
            guard segs.count >= 2, let rawId = Int64(segs[1]), rawId > 0 else { return nil }
            let tail = segs.dropFirst(2)
            guard tail.allSatisfy({ Int($0) != nil }) else { return nil }
            let post = tail.last.flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            self = .privateChat(chatId: -1_000_000_000_000 - rawId, msgId: post)
            return
        }
        if low == "s" {
            guard segs.count >= 2,
                  Self.isValidUsername(segs[1]),
                  !Self.reservedSegments.contains(segs[1].lowercased()) else { return nil }
            let tail = segs.dropFirst(2)
            guard tail.allSatisfy({ Int($0) != nil }) else { return nil }
            let post = tail.last.flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            self = .channel(username: segs[1], msgId: post)
            return
        }
        if Self.reservedSegments.contains(low) { return nil }

        if let bot = TGBotLink(url: url.absoluteString) {
            self = .bot(bot)
            return
        }

        guard Self.isValidUsername(first) else { return nil }
        let tail = segs.dropFirst()
        guard tail.allSatisfy({ Int($0) != nil }) else { return nil }
        let post = tail.last.flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        self = .channel(username: first, msgId: post)
    }

    var tgNativeURL: URL? {
        switch self {
        case .bot(let b):
            return b.tgURL
        case .channel(let u, let mid):
            if let mid { return URL(string: "tg://resolve?domain=\(u)&post=\(mid)") }
            return URL(string: "tg://resolve?domain=\(u)")
        case .privateChat(let cid, let mid):
            let raw = -1_000_000_000_000 - cid
            guard raw > 0 else { return nil }
            if let mid { return URL(string: "tg://privatepost?channel=\(raw)&post=\(mid)") }
            return URL(string: "tg://privatepost?channel=\(raw)")
        case .invite(let l):
            if let idx = l.range(of: "t.me/+")?.upperBound {
                return URL(string: "tg://join?invite=\(l[idx...])")
            }
            if let idx = l.range(of: "joinchat/")?.upperBound {
                return URL(string: "tg://join?invite=\(l[idx...])")
            }
            return nil
        }
    }

    /// Explicit 「在 Telegram 中打开」 escape hatch: tries `tg://` first, falls back to `https://t.me/...`.
    @MainActor
    static func openExternally(_ rawURL: String, using openURL: OpenURLAction) {
        let web = URL(string: rawURL)
        if let deep = TGDeepLink(string: rawURL), let tg = deep.tgNativeURL {
            openURL(tg) { ok in
                if !ok, let web { openURL(web) }
            }
        } else if let web {
            openURL(web)
        }
    }
}
