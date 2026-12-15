import SwiftUI
import WebKit
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers

// MARK: - 2. Real Serverless Source Login Sheet (Phone SMS/Pwd + Native QR + Anti-H5 Desktop WebView + Manual Cookie)

enum MusicWebLoginGuard {
    static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private static let allowedSchemes: Set<String> = ["http", "https", "about", "data", "blob", "javascript"]

    private static let blockedHosts: Set<String> = [
        "a.app.qq.com",
        "apps.apple.com",
        "itunes.apple.com",
        "android.myapp.com",
        "sj.qq.com",
        "durl.kugou.com",
        "dl.kugou.com",
        "down.kugou.com",
        "download.kugou.com",
        "t.kugou.com",
        "m.kugou.com",
        "lf-luna.douyin.com",
        "d.douyin.com",
        "v.douyin.com",
        "zlink.fqnovel.com"
    ]

    private static let blockedPathFragments: [String] = [
        "/m/applink",
        "/applink",
        "/openapp",
        "/appdownload",
        "/download/app",
        "/download_app",
        "/luna/download",
        "/qishui/download",
        "/store/app",
        "/m/down",
        "/r/redirect",
        "/client/download",
        "openinapp"
    ]

    static func desktopLoginURL(for kind: MusicSourceKind) -> URL {
        switch kind {
        case .netease: return URL(string: "https://music.163.com/#/login")!
        case .qq: return URL(string: "https://y.qq.com/")!
        case .kugou: return URL(string: "https://www.kugou.com/")!
        case .qishui: return URL(string: "https://music.douyin.com/")!
        default: return URL(string: "https://music.163.com/#/login")!
        }
    }

    static func shouldBlock(url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), !scheme.isEmpty else { return false }
        if !allowedSchemes.contains(scheme) { return true }
        guard scheme == "http" || scheme == "https" else { return false }
        let host = (url.host ?? "").lowercased()
        if blockedHosts.contains(host) { return true }
        let lowerAbs = url.absoluteString.lowercased()
        if blockedPathFragments.contains(where: { lowerAbs.contains($0) }) { return true }
        return false
    }

    static func matchesLoggedInCookies(_ cookies: [String: String], for kind: MusicSourceKind) -> Bool {
        func has(_ k: String) -> Bool {
            guard let v = cookies[k]?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
            return !v.isEmpty
        }
        switch kind {
        case .netease:
            return has("MUSIC_U")
        case .qq:
            return has("qm_keyst") || has("qqmusic_key") || has("musickey") || (has("uin") && has("skey"))
        case .kugou:
            return has("t") || has("token") || has("KugooID")
        case .qishui:
            return has("sessionid") || has("sessionid_ss") || has("sid_tt")
        default:
            return false
        }
    }

    static let antiH5UserScript: String = """
    (function() {
      try {
        Object.defineProperty(navigator, 'platform', { get: function() { return 'MacIntel'; }, configurable: true });
        Object.defineProperty(navigator, 'maxTouchPoints', { get: function() { return 0; }, configurable: true });
        if (!navigator.userAgentData) {
          Object.defineProperty(navigator, 'userAgentData', {
            get: function() { return { mobile: false, platform: 'macOS', brands: [{ brand: 'Chromium', version: '131' }] }; },
            configurable: true
          });
        }
      } catch (e) {}
      var isBlockedUrl = function(u) {
        if (!u || typeof u !== 'string') return false;
        var s = u.trim().toLowerCase();
        if (!s || s.startsWith('/') || s.startsWith('#') || s.startsWith('.')) return false;
        if (/^[a-z][a-z0-9+.-]*:/.test(s)) {
          if (!(s.startsWith('http:') || s.startsWith('https:') || s.startsWith('about:') || s.startsWith('data:') || s.startsWith('blob:') || s.startsWith('javascript:'))) return true;
        }
        return s.indexOf('/m/applink') >= 0 || s.indexOf('a.app.qq.com') >= 0 || s.indexOf('apps.apple.com') >= 0 || s.indexOf('/openapp') >= 0;
      };
      try {
        var origOpen = window.open;
        window.open = function(url, name, specs) {
          if (isBlockedUrl(url)) return null;
          if (origOpen) return origOpen.apply(window, arguments);
          return null;
        };
      } catch (e) {}
      try {
        var desc = Object.getOwnPropertyDescriptor(HTMLIFrameElement.prototype, 'src');
        if (desc && desc.set) {
          Object.defineProperty(HTMLIFrameElement.prototype, 'src', {
            get: desc.get,
            set: function(v) { if (!isBlockedUrl(v)) desc.set.call(this, v); },
            configurable: true
          });
        }
        var origSetAttr = Element.prototype.setAttribute;
        Element.prototype.setAttribute = function(k, v) {
          if (this.tagName === 'IFRAME' && String(k).toLowerCase() === 'src' && isBlockedUrl(v)) return;
          return origSetAttr.call(this, k, v);
        };
      } catch (e) {}
    })();
    """
}

struct MusicSourceLoginSheet: View {
    enum Mode: String, CaseIterable {
        case phone = "手机号"
        case qr = "扫码"
        case web = "桌面网页"
        case manual = "Cookie"
    }

    enum PhoneAuthKind: String, CaseIterable {
        case sms = "短信验证码"
        case password = "手机密码"
        case email = "邮箱密码"
    }

    let sourcePref: MusicSourcePref
    let targetPluginID: String?
    var onLoggedIn: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var store = MusicStore.shared

    @State private var mode: Mode
    @State private var phoneAuthKind: PhoneAuthKind = .sms
    @State private var countryCode: String = "86"
    @State private var phoneNumber: String = ""
    @State private var emailAddress: String = ""
    @State private var smsCode: String = ""
    @State private var phonePassword: String = ""
    @State private var smsCooldown: Int = 0
    @State private var smsSending: Bool = false
    @State private var phoneSubmitting: Bool = false
    @State private var phoneMessage: String?
    @State private var phoneNeedFallback: Bool = false
    @State private var qqSecurityURL: URL?
    @State private var smsCountdownTask: Task<Void, Never>?

    @State private var qqQRKind: MusicProviderHub.QQQRKind = .qq
    @State private var qqQRSession: MusicProviderHub.QQQRSession?
    @State private var kugouQRKind: MusicProviderHub.KugouQRKind = .kugou
    @State private var kugouWXSession: MusicProviderHub.KugouWeChatQRSession?
    @State private var qishuiQRSession: MusicProviderHub.QishuiQRSession?
    @State private var neteaseQRSession: MusicProviderHub.NetEaseQRSession?
    @State private var qrKey: String = ""
    @State private var qrImage: UIImage?
    @State private var qrStatus: String = "正在生成二维码…"
    @State private var qrNeedWebFallback: Bool = false
    @State private var qrPollingTask: Task<Void, Never>?

    @State private var webStatus: String = "已启用桌面模式 · 自动拦截跳转外部 App"
    @State private var webStatusAlert: Bool = false
    @State private var webBackTick: Int = 0
    @State private var webReloadTick: Int = 0
    @State private var webHomeTick: Int = 0
    @State private var webCheckCookieTick: Int = 0

    @State private var manualCookie: String = ""

    init(sourcePref: MusicSourcePref, targetPluginID: String? = nil, onLoggedIn: @escaping (String) -> Void) {
        self.sourcePref = sourcePref
        self.targetPluginID = targetPluginID
        self.onLoggedIn = onLoggedIn
        let initial: Mode
        switch sourcePref.kind {
        case .netease, .kugou: initial = .phone
        case .qq, .qishui: initial = .qr
        default: initial = .web
        }
        _mode = State(initialValue: initial)
        _manualCookie = State(initialValue: sourcePref.customCookie ?? "")
    }

    init(pluginID: String, kind: MusicSourceKind, onLoggedIn: @escaping (String) -> Void) {
        let pref = MusicStore.shared.sourcePrefs.first(where: { $0.kind == kind })
            ?? MusicSourcePref(id: kind.rawValue, kind: kind, enabled: true)
        self.init(sourcePref: pref, targetPluginID: pluginID, onLoggedIn: onLoggedIn)
    }

    private var availableModes: [Mode] {
        switch sourcePref.kind {
        case .netease: return [.phone, .qr, .web, .manual]
        case .qq: return [.qr, .phone, .web, .manual]
        case .kugou: return [.phone, .qr, .web, .manual]
        case .qishui: return [.qr, .web, .manual]
        default: return [.web, .manual]
        }
    }

    private var webGuideText: String {
        switch sourcePref.kind {
        case .netease:
            return "桌面版网易云登录页，支持手机号验证码 / 密码 / 扫码；登录完成后自动捕获 Cookie。"
        case .qq:
            return "桌面版 QQ 音乐：点击右上角「登录」可用 QQ 账号密码或扫码，已屏蔽跳转 QQ / QQ 音乐 App。"
        case .kugou:
            return "桌面版酷狗：点击右上角「登录」可用手机号验证码或扫码，已屏蔽跳转酷狗 App。"
        case .qishui:
            return "桌面版汽水音乐 / 抖音网页：支持抖音扫码或手机号登录，登录完成后自动捕获凭证。"
        default:
            return "桌面版网页登录：登录完成后将自动捕获本机凭证并返回。"
        }
    }

    var body: some View {
        DSSheet("登录 \(sourcePref.kind.fullName)", subtitle: "凭证仅保存于本机，直连上游零中转", onClose: { dismiss() }) {
            VStack(spacing: 12) {
                Picker("登录方式", selection: $mode) {
                    ForEach(availableModes, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)

                switch mode {
                case .phone:
                    neteasePhoneBody
                case .qr:
                    qrLoginBody
                case .web:
                    sourceWebLoginBody
                case .manual:
                    manualCookieBody
                }
            }
            .padding(.top, 4)
        }
        .onAppear {
            if mode == .qr { startQRFlow() }
        }
        .compatOnChange(of: mode) { next in
            if next == .qr { startQRFlow() } else { qrPollingTask?.cancel() }
        }
        .onDisappear {
            qrPollingTask?.cancel()
            smsCountdownTask?.cancel()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if mode == .qr, (!qrKey.isEmpty || qqQRSession != nil || kugouWXSession != nil || qishuiQRSession != nil || neteaseQRSession != nil) {
                Task { await pollQROnce() }
            }
        }
        .sheet(isPresented: Binding(get: { qqSecurityURL != nil }, set: { if !$0 { qqSecurityURL = nil } })) {
            if let secURL = qqSecurityURL {
                DSSheet("腾讯安全验证", subtitle: "完成滑块验证后关闭此页，再重新点击获取验证码", onClose: { qqSecurityURL = nil }) {
                    MusicSecurityVerifyWebView(url: secURL)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(12)
                }
            }
        }
    }

    // MARK: Phone + SMS / Password / Email Login (NetEase EAPI + QQ CGI + Kugou Android v7)

    private var neteasePhoneBody: some View {
        let isQQ = sourcePref.kind == .qq
        let isKugou = sourcePref.kind == .kugou
        let isNetEase = sourcePref.kind == .netease
        let isEmailMode = isNetEase && phoneAuthKind == .email
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if isNetEase {
                    HStack(spacing: 8) {
                        ForEach(PhoneAuthKind.allCases, id: \.self) { kind in
                            let selected = phoneAuthKind == kind
                            Button {
                                phoneAuthKind = kind
                                phoneMessage = nil
                                phoneNeedFallback = false
                            } label: {
                                Text(kind.rawValue)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(selected ? (scheme == .dark ? .black : .white) : YMTheme.secondary(scheme))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(selected ? YMTheme.fg(scheme) : YMTheme.fill(scheme)))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                }

                if isEmailMode {
                    TextField("请输入网易云邮箱（如 xxx@163.com）", text: $emailAddress)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 15.5, weight: .medium))
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(YMTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    SecureField("请输入网易云邮箱密码", text: $phonePassword)
                        .textContentType(.password)
                        .font(.system(size: 15.5))
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(YMTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    // Country Code + Phone
                    HStack(spacing: 8) {
                        HStack(spacing: 2) {
                            Text("+")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(YMTheme.secondary(scheme))
                            TextField("86", text: $countryCode)
                                .keyboardType(.numberPad)
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 34)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 46)
                        .background(YMTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                        TextField("请输入手机号", text: $phoneNumber)
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .font(.system(size: 15.5, weight: .medium))
                            .padding(.horizontal, 14)
                            .frame(height: 46)
                            .background(YMTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    if isQQ || isKugou || phoneAuthKind == .sms {
                        HStack(spacing: 8) {
                            TextField("短信验证码", text: $smsCode)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .font(.system(size: 15.5, weight: .medium))
                                .padding(.horizontal, 14)
                                .frame(height: 46)
                                .background(YMTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                            Button {
                                Task { await sendSMSCode() }
                            } label: {
                                Group {
                                    if smsSending {
                                        ProgressView().tint(YMTheme.fg(scheme))
                                    } else {
                                        Text(smsCooldown > 0 ? "\(smsCooldown)s 后重发" : "获取验证码")
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundStyle(smsCooldown > 0 ? YMTheme.secondary(scheme) : YMTheme.fg(scheme))
                                    }
                                }
                                .frame(minWidth: 108, minHeight: 46)
                                .padding(.horizontal, 12)
                                .background(YMTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(smsSending || smsCooldown > 0 || phoneNumber.filter(\.isNumber).count < 6)
                        }
                    } else {
                        SecureField("请输入网易云账号密码", text: $phonePassword)
                            .textContentType(.password)
                            .font(.system(size: 15.5))
                            .padding(.horizontal, 14)
                            .frame(height: 46)
                            .background(YMTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }

                if let msg = phoneMessage, !msg.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(msg)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(phoneNeedFallback ? YMTheme.accent(scheme) : YMTheme.fg(scheme))
                        if phoneNeedFallback {
                            HStack(spacing: 8) {
                                Button {
                                    mode = .qr
                                } label: {
                                    Text(isQQ ? "切换 QQ/微信扫码" : (isKugou ? "切换酷狗/微信扫码" : "切换扫码登录"))
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(scheme == .dark ? .black : .white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(YMTheme.fg(scheme)))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    mode = .web
                                } label: {
                                    Text("切换桌面网页")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(YMTheme.fg(scheme))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(YMTheme.fill(scheme)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(YMTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    Task { await submitPhoneLogin() }
                } label: {
                    HStack(spacing: 8) {
                        if phoneSubmitting {
                            ProgressView().tint(scheme == .dark ? .black : .white)
                        }
                        Text(phoneSubmitting ? "正在登录…" : "立即登录")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(scheme == .dark ? .black : .white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Capsule().fill(YMTheme.fg(scheme)))
                }
                .buttonStyle(.plain)
                .disabled(phoneSubmitting || !canSubmitPhoneLogin)
                .opacity(canSubmitPhoneLogin ? 1 : 0.45)

                Text(
                    isQQ
                    ? "本机直连 QQ 音乐官方短信登录接口（零中转）。若触发腾讯安全滑块，将打开官方验证页由你手动完成；也可直接使用「扫码」支持 QQ / 微信登录。"
                    : (isKugou
                       ? "本机直连酷狗官方 Android v7 加密短信登录接口（零中转）。登录成功后自动启用无损直链与自动续期；也可一键切换「酷狗/微信扫码」。"
                       : "本机直连网易云 EAPI 接口，支持手机号验证码、手机密码与 163 邮箱密码登录，凭证不经过任何中转服务器。若触发官方风控滑块，可一键切换「扫码」或「桌面网页」。")
                )
                    .font(.system(size: 11.5))
                    .foregroundStyle(YMTheme.secondary(scheme))
                    .lineSpacing(3)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }

    private var canSubmitPhoneLogin: Bool {
        if sourcePref.kind == .netease && phoneAuthKind == .email {
            let trimmed = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.contains("@") && !phonePassword.isEmpty
        }
        guard phoneNumber.filter(\.isNumber).count >= 6 else { return false }
        if sourcePref.kind == .qq || sourcePref.kind == .kugou {
            return !smsCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        switch phoneAuthKind {
        case .sms: return !smsCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .password, .email: return !phonePassword.isEmpty
        }
    }

    @MainActor
    private func sendSMSCode() async {
        smsSending = true
        phoneMessage = nil
        phoneNeedFallback = false
        if sourcePref.kind == .qq {
            let res = await MusicProviderHub.shared.sendQQSMSCode(phone: phoneNumber, countryCode: countryCode)
            smsSending = false
            switch res {
            case .sent:
                phoneMessage = "验证码已发送，请查收短信"
                startSMSCooldown(60)
            case .captchaRequired(let sec):
                phoneMessage = "QQ 音乐要求先完成安全滑块验证，完成后请重新点击「获取验证码」"
                phoneNeedFallback = true
                if let sec, let url = URL(string: sec) {
                    qqSecurityURL = url
                }
            case .failed(let msg):
                phoneMessage = msg
                phoneNeedFallback = true
            }
            return
        }
        if sourcePref.kind == .kugou {
            let res = await MusicProviderHub.shared.sendKugouSMSCode(phone: phoneNumber, countryCode: countryCode)
            smsSending = false
            switch res {
            case .sent:
                phoneMessage = "酷狗验证码已发送，请查收短信"
                startSMSCooldown(60)
            case .failed(let msg):
                phoneMessage = msg
                phoneNeedFallback = true
            }
            return
        }
        let res = await MusicProviderHub.shared.sendNetEaseSMSCode(phone: phoneNumber, countryCode: countryCode)
        smsSending = false
        switch res {
        case .sent:
            phoneMessage = "验证码已发送，请查收短信"
            startSMSCooldown(60)
        case .failed(let msg):
            phoneMessage = msg
            phoneNeedFallback = msg.contains("限制") || msg.contains("频繁") || msg.contains("风险") || msg.contains("验证")
        }
    }

    @MainActor
    private func startSMSCooldown(_ seconds: Int) {
        smsCountdownTask?.cancel()
        smsCooldown = seconds
        smsCountdownTask = Task {
            while !Task.isCancelled && smsCooldown > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run { smsCooldown = max(0, smsCooldown - 1) }
            }
        }
    }

    @MainActor
    private func submitPhoneLogin() async {
        phoneSubmitting = true
        phoneMessage = nil
        phoneNeedFallback = false
        if sourcePref.kind == .qq {
            let res = await MusicProviderHub.shared.loginQQByPhone(phone: phoneNumber, countryCode: countryCode, authCode: smsCode)
            phoneSubmitting = false
            switch res {
            case .authorized(let cookie, let nick, let avatar):
                await finishLogin(cookie: cookie, prefilledNickname: nick, prefilledAvatar: avatar)
            case .failed(let msg):
                phoneMessage = msg
                phoneNeedFallback = true
            }
            return
        }
        if sourcePref.kind == .kugou {
            let res = await MusicProviderHub.shared.loginKugouByPhone(phone: phoneNumber, countryCode: countryCode, code: smsCode)
            phoneSubmitting = false
            switch res {
            case .authorized(let cookie, let nick, let avatar):
                await finishLogin(cookie: cookie, prefilledNickname: nick, prefilledAvatar: avatar)
            case .requiresWebOrQR(let msg):
                phoneMessage = msg
                phoneNeedFallback = true
            case .failed(let msg):
                phoneMessage = msg
                phoneNeedFallback = true
            }
            return
        }
        let res: MusicProviderHub.NetEasePhoneLoginResult
        if phoneAuthKind == .email {
            res = await MusicProviderHub.shared.loginNetEaseByEmail(email: emailAddress, password: phonePassword)
        } else {
            res = await MusicProviderHub.shared.loginNetEaseByPhone(
                phone: phoneNumber,
                countryCode: countryCode,
                captcha: phoneAuthKind == .sms ? smsCode : nil,
                password: phoneAuthKind == .password ? phonePassword : nil
            )
        }
        phoneSubmitting = false
        switch res {
        case .authorized(let cookie, let nick, let avatar):
            await finishLogin(cookie: cookie, prefilledNickname: nick, prefilledAvatar: avatar)
        case .requiresWebOrQR(let msg):
            phoneMessage = msg
            phoneNeedFallback = true
        case .failed(let msg):
            phoneMessage = msg
            phoneNeedFallback = msg.contains("风险") || msg.contains("验证")
        }
    }

    // MARK: Native QR Login (NetEase + QQ/WeChat + Kugou/WeChat + Qishui/Douyin)

    private var qrLoginBody: some View {
        ScrollView {
            VStack(spacing: 16) {
                if sourcePref.kind == .qq {
                    HStack(spacing: 8) {
                        ForEach(MusicProviderHub.QQQRKind.allCases, id: \.self) { k in
                            let on = qqQRKind == k
                            Button {
                                if qqQRKind != k {
                                    qqQRKind = k
                                    startQRFlow()
                                }
                            } label: {
                                Text(k.rawValue)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(on ? (scheme == .dark ? .black : .white) : YMTheme.secondary(scheme))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(on ? YMTheme.fg(scheme) : YMTheme.fill(scheme)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 4)
                } else if sourcePref.kind == .kugou {
                    HStack(spacing: 8) {
                        ForEach(MusicProviderHub.KugouQRKind.allCases, id: \.self) { k in
                            let on = kugouQRKind == k
                            Button {
                                if kugouQRKind != k {
                                    kugouQRKind = k
                                    startQRFlow()
                                }
                            } label: {
                                Text(k.rawValue)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(on ? (scheme == .dark ? .black : .white) : YMTheme.secondary(scheme))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(on ? YMTheme.fg(scheme) : YMTheme.fill(scheme)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 4)
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 220, height: 220)
                        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                    if let qrImage {
                        Image(uiImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 190, height: 190)
                    } else {
                        ProgressView().tint(.black)
                    }
                }
                .padding(.top, (sourcePref.kind == .qq || sourcePref.kind == .kugou) ? 0 : 8)

                Text(qrStatus)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(qrNeedWebFallback ? YMTheme.accent(scheme) : YMTheme.fg(scheme))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)

                if qrNeedWebFallback {
                    Button {
                        mode = .web
                    } label: {
                        Text("切换桌面网页登录")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(scheme == .dark ? .black : .white)
                            .padding(.horizontal, 18)
                            .frame(height: 38)
                            .background(Capsule().fill(YMTheme.accent(scheme)))
                    }
                    .buttonStyle(.plain)
                }

                Text(qrGuideHint)
                    .font(.system(size: 12))
                    .foregroundStyle(YMTheme.secondary(scheme))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)

                HStack(spacing: 12) {
                    Button {
                        startQRFlow()
                    } label: {
                        Label("刷新二维码", systemImage: "arrow.clockwise")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(YMTheme.fg(scheme))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Capsule().fill(YMTheme.fill(scheme)))
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await pollQROnce() }
                    } label: {
                        Text("我已确认登录")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(scheme == .dark ? .black : .white)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Capsule().fill(YMTheme.fg(scheme)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
            }
            .padding(.bottom, 24)
        }
    }

    private var qrGuideHint: String {
        switch sourcePref.kind {
        case .qq:
            return qqQRKind == .qq
                ? "使用手机 QQ 扫一扫上方二维码，或截图后在 QQ 相册扫码，确认后自动换取 QQ 音乐本机凭证。"
                : "使用微信扫一扫上方二维码，或截图后在微信相册扫码，确认后自动换取 QQ 音乐本机凭证。"
        case .kugou:
            return kugouQRKind == .kugou
                ? "使用酷狗音乐 App 扫一扫上方二维码，或截图后用相册扫码，确认后自动保存本机凭证。"
                : "使用微信扫一扫上方二维码，或截图后在微信相册扫码，确认后自动换取酷狗本机凭证。"
        case .qishui:
            return "使用抖音或汽水音乐 App 扫一扫上方二维码，或截图后用相册扫码，确认后自动解锁完整搜索与个人歌单。"
        default:
            return "使用网易云音乐 App 扫一扫上方二维码，或截图后用网易云相册扫码，确认后切回本 App 自动完成登录。"
        }
    }

    // MARK: Anti-H5 Desktop WebView Login

    private var sourceWebLoginBody: some View {
        VStack(spacing: 8) {
            // Anti-App-Jump Status + Compact Web Toolbar
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: webStatusAlert ? "shield.lefthalf.filled" : "desktopcomputer")
                        .font(.system(size: 11, weight: .bold))
                    Text(webStatus)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(webStatusAlert ? YMTheme.accent(scheme) : YMTheme.secondary(scheme))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(YMTheme.fill(scheme)))

                Spacer(minLength: 4)

                Button { webBackTick += 1 } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(YMTheme.fg(scheme))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(YMTheme.fill(scheme)))
                }
                .buttonStyle(.plain)

                Button { webReloadTick += 1 } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(YMTheme.fg(scheme))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(YMTheme.fill(scheme)))
                }
                .buttonStyle(.plain)

                Button { webHomeTick += 1 } label: {
                    Text("登录页")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(YMTheme.fg(scheme))
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(Capsule().fill(YMTheme.fill(scheme)))
                }
                .buttonStyle(.plain)

                Button { webCheckCookieTick += 1 } label: {
                    Text("读取凭证")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(scheme == .dark ? .black : .white)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Capsule().fill(YMTheme.fg(scheme)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)

            Text(webGuideText)
                .font(.system(size: 11.5))
                .foregroundStyle(YMTheme.secondary(scheme))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)

            MusicLoginWebView(
                kind: sourcePref.kind,
                backTick: webBackTick,
                reloadTick: webReloadTick,
                homeTick: webHomeTick,
                checkCookieTick: webCheckCookieTick,
                onStatusChange: { msg, isAlert in
                    webStatus = msg
                    webStatusAlert = isAlert
                },
                onCookieCaptured: { cookieString in
                    Task { @MainActor in
                        await finishLogin(cookie: cookieString)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    private var manualCookieBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("粘贴 \(sourcePref.kind.fullName) 的 Cookie（例如网易云 `MUSIC_U=...`、QQ 音乐 `uin=...; qm_keyst=...`、酷狗 `t=...; KugooID=...`、汽水音乐 `sessionid=...`）")
                .font(.system(size: 12.5))
                .foregroundStyle(YMTheme.secondary(scheme))
            TextEditor(text: $manualCookie)
                .font(.system(size: 13, design: .monospaced))
                .frame(height: 140)
                .padding(8)
                .background(YMTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Button {
                Task { await finishLogin(cookie: manualCookie) }
            } label: {
                Text("保存并验证")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(scheme == .dark ? .black : .white)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Capsule().fill(YMTheme.fg(scheme)))
            }
            .buttonStyle(.plain)
            .disabled(manualCookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Spacer()
        }
        .padding(.horizontal, 20)
    }

    private func startQRFlow() {
        qrPollingTask?.cancel()
        qrKey = ""
        qqQRSession = nil
        kugouWXSession = nil
        qishuiQRSession = nil
        neteaseQRSession = nil
        qrImage = nil
        qrNeedWebFallback = false
        let kind = sourcePref.kind
        let selectedQQKind = qqQRKind
        let selectedKugouKind = kugouQRKind
        qrStatus = switch kind {
        case .qq: selectedQQKind == .qq ? "正在请求 QQ 登录二维码…" : "正在请求微信登录二维码…"
        case .kugou: selectedKugouKind == .kugou ? "正在请求酷狗二维码…" : "正在请求酷狗微信登录二维码…"
        case .qishui: "正在请求抖音 / 汽水扫码二维码…"
        default: "正在请求网易云二维码…"
        }
        qrPollingTask = Task {
            switch kind {
            case .qq:
                guard let session = await MusicProviderHub.shared.createQQQR(kind: selectedQQKind) else {
                    await MainActor.run { qrStatus = "二维码获取失败，请切换另一种扫码或「桌面网页」" }
                    return
                }
                let img = UIImage(data: session.imageData)
                await MainActor.run {
                    qqQRSession = session
                    qrImage = img
                    qrStatus = selectedQQKind == .qq ? "等待手机 QQ 扫码…" : "等待微信扫码…"
                }
            case .kugou:
                if selectedKugouKind == .wechat {
                    guard let session = await MusicProviderHub.shared.createKugouWeChatQR() else {
                        await MainActor.run { qrStatus = "酷狗微信二维码获取失败，请切换「酷狗扫码」或「手机号」" }
                        return
                    }
                    let img = session.imageData.flatMap { UIImage(data: $0) } ?? Self.makeQRImage(from: session.qrText)
                    await MainActor.run {
                        kugouWXSession = session
                        qrImage = img
                        qrStatus = "等待微信扫码…"
                    }
                } else {
                    guard let session = await MusicProviderHub.shared.createKugouQR() else {
                        await MainActor.run { qrStatus = "酷狗二维码获取失败，请切换「手机号」或「桌面网页」" }
                        return
                    }
                    let img = session.imageData.flatMap { UIImage(data: $0) } ?? Self.makeQRImage(from: session.qrText)
                    await MainActor.run {
                        qrKey = session.key
                        qrImage = img
                        qrStatus = "等待酷狗 App 扫码…"
                    }
                }
            case .qishui:
                guard let session = await MusicProviderHub.shared.createQishuiQR() else {
                    await MainActor.run {
                        qrStatus = "汽水二维码获取失败，请切换「桌面网页」或重试"
                        qrNeedWebFallback = true
                    }
                    return
                }
                let img = session.imageData.flatMap { UIImage(data: $0) } ?? (session.qrText.isEmpty ? nil : Self.makeQRImage(from: session.qrText))
                await MainActor.run {
                    qishuiQRSession = session
                    qrImage = img
                    qrStatus = "请用抖音或汽水音乐 App 扫一扫确认登录"
                }
            default:
                guard let session = await MusicProviderHub.shared.createNetEaseQRSession() else {
                    await MainActor.run {
                        qrStatus = "二维码获取失败，请切换「手机号」或「桌面网页」"
                        qrNeedWebFallback = true
                    }
                    return
                }
                let img = Self.makeQRImage(from: session.url)
                await MainActor.run {
                    neteaseQRSession = session
                    qrKey = session.key
                    qrImage = img
                    qrStatus = "等待网易云 App 扫码…"
                }
            }
            let isLongPoll = (kind == .qq && selectedQQKind == .wechat) || (kind == .kugou && selectedKugouKind == .wechat)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: isLongPoll ? 400_000_000 : 2_200_000_000)
                guard !Task.isCancelled else { return }
                let done = await pollQROnce()
                if done { return }
            }
        }
    }

    @discardableResult
    private func pollQROnce() async -> Bool {
        if sourcePref.kind == .qq {
            guard let session = qqQRSession else { return false }
            let res = await MusicProviderHub.shared.pollQQQR(session: session)
            switch res {
            case .waiting:
                await MainActor.run { qrStatus = session.kind == .qq ? "等待手机 QQ 扫码…" : "等待微信扫码…" }
                return false
            case .scanned:
                await MainActor.run { qrStatus = session.kind == .qq ? "已扫码，请在手机 QQ 点击确认登录" : "已扫码，请在微信上点击确认登录" }
                return false
            case .expired:
                await MainActor.run { qrStatus = "二维码已过期，正在自动刷新…" }
                startQRFlow()
                return true
            case .refused:
                await MainActor.run { qrStatus = "已取消授权，点击「刷新二维码」重试" }
                return true
            case .authorized(let cookie, let nick, let avatar):
                await MainActor.run {
                    Task { await finishLogin(cookie: cookie, prefilledNickname: nick, prefilledAvatar: avatar) }
                }
                return true
            case .failed(let msg):
                await MainActor.run { qrStatus = msg }
                return false
            }
        }
        if sourcePref.kind == .qishui {
            guard let session = qishuiQRSession else { return false }
            let res = await MusicProviderHub.shared.pollQishuiQR(session: session)
            switch res {
            case .waiting:
                await MainActor.run { qrStatus = "请用抖音或汽水音乐 App 扫一扫确认登录" }
                return false
            case .scanned:
                await MainActor.run { qrStatus = "已扫码，请在抖音或汽水音乐 App 点击确认登录" }
                return false
            case .expired:
                await MainActor.run { qrStatus = "二维码已过期，正在自动刷新…" }
                startQRFlow()
                return true
            case .refused:
                await MainActor.run { qrStatus = "已取消授权，点击「刷新二维码」重试" }
                return true
            case .authorized(let cookie, let nick, let avatar):
                await MainActor.run {
                    Task { await finishLogin(cookie: cookie, prefilledNickname: nick, prefilledAvatar: avatar) }
                }
                return true
            case .needWebFallback(let msg):
                await MainActor.run {
                    qrStatus = msg
                    qrNeedWebFallback = true
                }
                return true
            case .failed(let msg):
                await MainActor.run { qrStatus = msg }
                return false
            }
        }
        if sourcePref.kind == .kugou {
            if let wx = kugouWXSession {
                let res = await MusicProviderHub.shared.pollKugouWeChatQR(uuid: wx.uuid)
                switch res {
                case .waiting:
                    await MainActor.run { qrStatus = "等待微信扫码…" }
                    return false
                case .scanned:
                    await MainActor.run { qrStatus = "已扫码，请在微信点击确认登录" }
                    return false
                case .expired:
                    await MainActor.run { qrStatus = "二维码已过期，正在自动刷新…" }
                    startQRFlow()
                    return true
                case .authorized(let cookie, let nick, let avatar):
                    await MainActor.run {
                        Task { await finishLogin(cookie: cookie, prefilledNickname: nick, prefilledAvatar: avatar) }
                    }
                    return true
                case .failed(let msg):
                    await MainActor.run { qrStatus = msg }
                    return false
                }
            }
            guard !qrKey.isEmpty else { return false }
            let res = await MusicProviderHub.shared.pollKugouQR(key: qrKey)
            switch res {
            case .waiting:
                await MainActor.run { qrStatus = "等待酷狗 App 扫码…" }
                return false
            case .scanned(let nick):
                await MainActor.run { qrStatus = "已扫码\(nick.map { "（\($0)）" } ?? "")，请在酷狗 App 点击确认登录" }
                return false
            case .expired:
                await MainActor.run { qrStatus = "二维码已过期，正在自动刷新…" }
                startQRFlow()
                return true
            case .authorized(let cookie, let nick, let avatar):
                await MainActor.run {
                    Task { await finishLogin(cookie: cookie, prefilledNickname: nick, prefilledAvatar: avatar) }
                }
                return true
            case .failed(let msg):
                await MainActor.run { qrStatus = msg }
                return false
            }
        }
        guard let neSession = neteaseQRSession else { return false }
        let res = await MusicProviderHub.shared.pollNetEaseQR(session: neSession)
        switch res {
        case .waiting:
            await MainActor.run { qrStatus = "等待网易云 App 扫码…" }
            return false
        case .scanned(let nick):
            await MainActor.run { qrStatus = "已扫码\(nick.map { "（\($0)）" } ?? "")，请在手机上点击确认登录" }
            return false
        case .expired:
            await MainActor.run { qrStatus = "二维码已过期，正在自动刷新…" }
            startQRFlow()
            return true
        case .refused(let msg):
            await MainActor.run {
                qrStatus = msg
                qrNeedWebFallback = true
            }
            return true
        case .authorized(let cookie):
            await MainActor.run {
                Task { await finishLogin(cookie: cookie) }
            }
            return true
        case .failed(let msg):
            await MainActor.run { qrStatus = msg }
            return false
        }
    }

    @MainActor
    private func finishLogin(cookie: String, prefilledNickname: String? = nil, prefilledAvatar: String? = nil) async {
        let trimmed = cookie.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        qrPollingTask?.cancel()
        smsCountdownTask?.cancel()
        var nickname = prefilledNickname
        var avatar = prefilledAvatar
        if sourcePref.kind == .netease && (nickname == nil || nickname?.isEmpty == true) {
            if let acc = await MusicProviderHub.shared.fetchNetEaseAccount(cookie: trimmed) {
                nickname = acc.nickname
                avatar = acc.avatarURL
            }
        } else if sourcePref.kind == .qq && (nickname == nil || nickname?.isEmpty == true) {
            if let acc = await MusicProviderHub.shared.fetchQQAccount(cookie: trimmed) {
                nickname = acc.nickname
                avatar = acc.avatarURL
            }
        } else if sourcePref.kind == .qishui && (nickname == nil || nickname?.isEmpty == true) {
            if let acc = await MusicProviderHub.shared.fetchQishuiAccount(cookie: trimmed) {
                nickname = acc.nickname
                avatar = acc.avatarURL
            }
        }
        if let pid = targetPluginID {
            PluginStore.shared.importManualCookies(pid, rawCookie: trimmed)
            let prof = await PluginAccountManager.shared.refreshProfile(pid, pullAfter: true)
            if let prof {
                if nickname == nil || nickname?.isEmpty == true { nickname = prof.nickname }
                if avatar == nil || avatar?.isEmpty == true { avatar = prof.avatarUrl }
            } else {
                let fallbackNick = (nickname?.isEmpty == false) ? nickname! : "\(sourcePref.kind.fullName)账号"
                PluginAccountManager.shared.setFallbackProfile(pid, nickname: fallbackNick, avatarUrl: avatar ?? "", subtitle: "已登录 · 本机凭证")
            }
        }
        store.setSourceAccount(sourcePref.id, cookie: trimmed, nickname: nickname, avatarURL: avatar)
        let syncedCount = await store.syncCloudPlaylists()
        let syncNote = syncedCount > 0 ? " · 已同步 \(syncedCount) 个云端歌单" : ""
        onLoggedIn("已登录 \(sourcePref.kind.fullName)\(nickname.map { "：\($0)" } ?? "")\(syncNote)")
        dismiss()
    }

    private static func makeQRImage(from string: String) -> UIImage? {
        let ctx = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

private struct MusicLoginWebView: UIViewRepresentable {
    let kind: MusicSourceKind
    let backTick: Int
    let reloadTick: Int
    let homeTick: Int
    let checkCookieTick: Int
    let onStatusChange: (String, Bool) -> Void
    let onCookieCaptured: (String) -> Void

    private var loginURL: URL { MusicWebLoginGuard.desktopLoginURL(for: kind) }

    func makeCoordinator() -> Coordinator {
        Coordinator(kind: kind, onStatusChange: onStatusChange, onCookieCaptured: onCookieCaptured)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.preferredContentMode = .desktop
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        cfg.userContentController.addUserScript(
            WKUserScript(source: MusicWebLoginGuard.antiH5UserScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.customUserAgent = MusicWebLoginGuard.desktopUserAgent
        web.allowsBackForwardNavigationGestures = true
        context.coordinator.webView = web
        web.load(URLRequest(url: loginURL))
        context.coordinator.startPolling(web)
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        let c = context.coordinator
        if c.lastBackTick != backTick {
            c.lastBackTick = backTick
            if uiView.canGoBack { uiView.goBack() }
        }
        if c.lastReloadTick != reloadTick {
            c.lastReloadTick = reloadTick
            uiView.reload()
        }
        if c.lastHomeTick != homeTick {
            c.lastHomeTick = homeTick
            uiView.load(URLRequest(url: loginURL))
        }
        if c.lastCheckCookieTick != checkCookieTick {
            c.lastCheckCookieTick = checkCookieTick
            c.inspectCookies(uiView, manual: true)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let kind: MusicSourceKind
        let onStatusChange: (String, Bool) -> Void
        let onCookieCaptured: (String) -> Void
        weak var webView: WKWebView?
        var lastBackTick = 0
        var lastReloadTick = 0
        var lastHomeTick = 0
        var lastCheckCookieTick = 0
        private var timer: Timer?
        private var delivered = false

        init(
            kind: MusicSourceKind,
            onStatusChange: @escaping (String, Bool) -> Void,
            onCookieCaptured: @escaping (String) -> Void
        ) {
            self.kind = kind
            self.onStatusChange = onStatusChange
            self.onCookieCaptured = onCookieCaptured
        }

        deinit { timer?.invalidate() }

        func startPolling(_ web: WKWebView) {
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self, weak web] _ in
                guard let self, let web, !self.delivered else { return }
                self.inspectCookies(web, manual: false)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if MusicWebLoginGuard.shouldBlock(url: url) {
                DispatchQueue.main.async {
                    self.onStatusChange("已拦截外部 App 跳转，请在桌面网页内登录", true)
                }
                decisionHandler(.cancel)
                return
            }
            // Prevent iOS Universal Links from kicking out to installed NetEase / QQ / Kugou / WeChat apps:
            // Universal Links only trigger when `.linkActivated` is allowed directly; loading programmatically enters as `.other`.
            if navigationAction.navigationType == .linkActivated,
               (navigationAction.request.httpMethod ?? "GET").uppercased() == "GET",
               navigationAction.request.httpBody == nil,
               (navigationAction.targetFrame == nil || navigationAction.targetFrame?.isMainFrame == true) {
                decisionHandler(.cancel)
                webView.load(navigationAction.request)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url {
                if MusicWebLoginGuard.shouldBlock(url: url) {
                    DispatchQueue.main.async {
                        self.onStatusChange("已拦截外部 App 跳转，请在桌面网页内登录", true)
                    }
                } else {
                    webView.load(navigationAction.request)
                }
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            inspectCookies(webView, manual: false)
        }

        func inspectCookies(_ web: WKWebView, manual: Bool) {
            web.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.delivered else { return }
                var map: [String: String] = [:]
                for c in cookies where !c.value.isEmpty {
                    map[c.name] = c.value
                }
                if MusicWebLoginGuard.matchesLoggedInCookies(map, for: self.kind) {
                    self.delivered = true
                    self.timer?.invalidate()
                    let merged = map.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
                    DispatchQueue.main.async {
                        self.onCookieCaptured(merged)
                    }
                } else if manual {
                    DispatchQueue.main.async {
                        self.onStatusChange("暂未检测到登录凭证，请先在页面内完成登录", false)
                    }
                }
            }
        }
    }
}

private struct MusicSecurityVerifyWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

