import Foundation
import CryptoKit
import CommonCrypto
import Security

extension MusicProviderHub {
    // MARK: - NetEase Serverless Native Phone + SMS / Password / QR Login & Account Info

    enum NetEaseSMSResult: Equatable {
        case sent
        case failed(String)
    }

    enum NetEasePhoneLoginResult: Equatable {
        case authorized(cookie: String, nickname: String?, avatarURL: String?)
        case requiresWebOrQR(String)
        case failed(String)
    }

    struct NetEaseQRSession {
        let key: String
        let url: String
        let deviceId: String
    }

    enum NetEaseQRPoll {
        case waiting
        case scanned(nickname: String?)
        case expired
        case refused(String)
        case authorized(cookie: String)
        case failed(String)
    }

    struct KugouQRSession {
        let key: String
        let imageData: Data?
        let qrText: String
    }

    enum KugouQRPoll {
        case waiting
        case scanned(nickname: String?)
        case expired
        case authorized(cookie: String, nickname: String?, avatarURL: String?)
        case failed(String)
    }

    static func normalizePhone(_ raw: String, countryCode: String = "86") -> (phone: String, ctcode: String) {
        let ct = countryCode.filter(\.isNumber)
        let resolvedCt = ct.isEmpty ? "86" : ct
        var digits = raw.filter(\.isNumber)
        if resolvedCt == "86", digits.hasPrefix("86"), digits.count > 11 {
            digits = String(digits.dropFirst(2))
        } else if digits.hasPrefix(resolvedCt), digits.count > resolvedCt.count + 7 {
            digits = String(digits.dropFirst(resolvedCt.count))
        }
        return (digits, resolvedCt)
    }

    static func md5Hex(_ s: String) -> String {
        Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func eapiEncrypt(apiPath: String, payload: [String: Any]) -> String? {
        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes]),
              let text = String(data: jsonData, encoding: .utf8) else { return nil }
        let digest = md5Hex("nobody\(apiPath)use\(text)md5forencrypt")
        let message = "\(apiPath)-36cd479b6b5-\(text)-36cd479b6b5-\(digest)"
        let keyBytes = Array("e82ckenh8dichen8".utf8)
        let inputBytes = Array(message.utf8)
        let outCapacity = inputBytes.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var outLen: Int = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
            keyBytes, keyBytes.count,
            nil,
            inputBytes, inputBytes.count,
            &outBytes, outCapacity,
            &outLen
        )
        guard status == kCCSuccess else { return nil }
        return outBytes.prefix(outLen).map { String(format: "%02X", $0) }.joined()
    }

    static func stableMusicDeviceId() -> String {
        let key = "stv.music.client.deviceid"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let fresh = md5Hex("iduanju-ios-\(UUID().uuidString)")
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }

    static let neteasePCAppVersion = "3.1.17.204416"
    static let neteasePCUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.164 NeteaseMusicDesktop/3.1.17.204416 Safari/537.36"

    static func randomHexUpper(length: Int) -> String {
        let alphabet = Array("0123456789ABCDEF")
        return String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
    }

    func buildNetEaseEAPIHeader(
        deviceId: String,
        musicU: String? = nil,
        musicA: String? = nil,
        csrf: String = ""
    ) -> [String: String] {
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        var hdr: [String: String] = [
            "osver": "Microsoft-Windows-10-Professional-build-19045-64bit",
            "deviceId": deviceId,
            "appver": Self.neteasePCAppVersion,
            "versioncode": "140",
            "mobilename": "",
            "buildver": "\(nowMs / 1000)",
            "resolution": "1920x1080",
            "__csrf": csrf,
            "os": "pc",
            "channel": "netease",
            "requestId": "\(nowMs)_\(String(format: "%04d", Int.random(in: 0...9999)))"
        ]
        if let musicU, !musicU.isEmpty {
            hdr["MUSIC_U"] = musicU
        }
        if let musicA, !musicA.isEmpty {
            hdr["MUSIC_A"] = musicA
        }
        return hdr
    }

    func postNetEaseEAPI(
        apiPath: String,
        payload: [String: Any],
        extraCookie: String = "",
        deviceId: String? = nil,
        usePCDomain: Bool = false
    ) async -> (json: [String: Any], http: HTTPURLResponse, url: URL)? {
        let suffix = apiPath.hasPrefix("/api") ? String(apiPath.dropFirst(4)) : apiPath
        let host = usePCDomain ? "https://interfacepc.music.163.com" : "https://interface.music.163.com"
        guard let url = URL(string: "\(host)/eapi\(suffix)") else { return nil }
        let devId = deviceId ?? Self.stableMusicDeviceId().uppercased()
        var musicU: String? = nil
        var musicA: String? = nil
        var csrf = ""
        if !extraCookie.isEmpty {
            for seg in extraCookie.components(separatedBy: ";") {
                let t = seg.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.hasPrefix("MUSIC_U=") {
                    musicU = String(t.dropFirst("MUSIC_U=".count))
                } else if t.hasPrefix("MUSIC_A=") {
                    musicA = String(t.dropFirst("MUSIC_A=".count))
                } else if t.hasPrefix("__csrf=") {
                    csrf = String(t.dropFirst("__csrf=".count))
                }
            }
        }
        let headerDict = buildNetEaseEAPIHeader(deviceId: devId, musicU: musicU, musicA: musicA, csrf: csrf)
        var body = payload
        body["header"] = headerDict
        body["e_r"] = false
        guard let paramsHex = Self.eapiEncrypt(apiPath: apiPath, payload: body) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data("params=\(paramsHex)".utf8)
        req.setValue(Self.neteasePCUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let baseCookie = headerDict.keys.sorted().map { k in
            "\(Self.urlValueEnc(k))=\(Self.urlValueEnc(headerDict[k] ?? ""))"
        }.joined(separator: "; ")
        req.setValue(extraCookie.isEmpty ? baseCookie : "\(baseCookie); \(extraCookie)", forHTTPHeaderField: "Cookie")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return (root, http, url)
    }

    func sendNetEaseSMSCode(phone: String, countryCode: String = "86") async -> NetEaseSMSResult {
        let norm = Self.normalizePhone(phone, countryCode: countryCode)
        guard norm.phone.count >= 6 else { return .failed("请输入有效的手机号") }
        guard let res = await postNetEaseEAPI(
            apiPath: "/api/sms/captcha/sent",
            payload: ["cellphone": norm.phone, "ctcode": norm.ctcode, "secrete": "music_middleuser_pclogin"]
        ) else {
            return .failed("无法直连网易云短信接口，请检查网络或改用扫码 / 桌面网页登录")
        }
        let code = res.json["code"] as? Int ?? 0
        if code == 200 { return .sent }
        let msg = (res.json["message"] as? String) ?? (res.json["msg"] as? String) ?? "发送失败（状态码 \(code)）"
        return .failed(msg)
    }

    func parseNetEaseLoginResponse(_ res: (json: [String: Any], http: HTTPURLResponse, url: URL)) -> NetEasePhoneLoginResult {
        let code = res.json["code"] as? Int ?? 0
        if code == 200 {
            var headerDict: [String: String] = [:]
            for (k, v) in res.http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String {
                    headerDict[ks] = vs
                }
            }
            let httpCookies = HTTPCookie.cookies(withResponseHeaderFields: headerDict, for: res.url)
            var pairs: [String: String] = [:]
            for c in httpCookies where !c.value.isEmpty {
                pairs[c.name] = c.value
            }
            if let rawCk = res.json["cookie"] as? String, !rawCk.isEmpty {
                let metaKeys: Set<String> = ["path", "domain", "expires", "max-age", "httponly", "secure", "samesite"]
                for segment in rawCk.components(separatedBy: ";") {
                    let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let eq = trimmed.firstIndex(of: "=") else { continue }
                    let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
                    let v = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                    if !k.isEmpty, !v.isEmpty, !metaKeys.contains(k.lowercased()), pairs[k] == nil {
                        pairs[k] = v
                    }
                }
            }
            let merged = pairs.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            guard !merged.isEmpty else {
                return .requiresWebOrQR("登录已通过但未返回 Cookie，请改用扫码或桌面网页登录")
            }
            let profile = res.json["profile"] as? [String: Any]
            let nick = (profile?["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let avatar = (profile?["avatarUrl"] as? String).map { Self.httpsURL($0) }
            return .authorized(cookie: merged, nickname: nick?.isEmpty == false ? nick : nil, avatarURL: avatar)
        }
        let msg = (res.json["message"] as? String) ?? (res.json["msg"] as? String) ?? (code == 502 ? "账号或密码错误" : (code == 501 ? "账号不存在" : "登录失败（状态码 \(code)）"))
        if code == -460 || code == -462 || code == 509 || code == 8821 || msg.contains("风险") || msg.contains("安全验证") || msg.contains("滑块") || msg.contains("升级") {
            return .requiresWebOrQR("\(msg)，建议改用「扫码」或「桌面网页」完成验证")
        }
        return .failed(msg)
    }

    func loginNetEaseByPhone(
        phone: String,
        countryCode: String = "86",
        captcha: String? = nil,
        password: String? = nil
    ) async -> NetEasePhoneLoginResult {
        let norm = Self.normalizePhone(phone, countryCode: countryCode)
        guard norm.phone.count >= 6 else { return .failed("请输入有效的手机号") }
        var payload: [String: Any] = [
            "type": "1",
            "https": "true",
            "phone": norm.phone,
            "countrycode": norm.ctcode,
            "remember": "true",
            "rememberLogin": "true"
        ]
        if let cap = captcha?.trimmingCharacters(in: .whitespacesAndNewlines), !cap.isEmpty {
            payload["captcha"] = cap
        } else if let pwd = password, !pwd.isEmpty {
            payload["password"] = Self.md5Hex(pwd)
        } else {
            return .failed("请输入验证码或密码")
        }
        guard let res = await postNetEaseEAPI(apiPath: "/api/w/login/cellphone", payload: payload) else {
            return .failed("无法直连网易云登录接口，请检查网络后重试")
        }
        return parseNetEaseLoginResponse(res)
    }

    func loginNetEaseByEmail(email: String, password: String) async -> NetEasePhoneLoginResult {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanEmail.contains("@"), !password.isEmpty else { return .failed("请输入有效的邮箱和密码") }
        let payload: [String: Any] = [
            "type": "0",
            "https": "true",
            "username": cleanEmail,
            "password": Self.md5Hex(password),
            "rememberLogin": "true"
        ]
        guard let res = await postNetEaseEAPI(apiPath: "/api/w/login", payload: payload) else {
            return .failed("无法直连网易云邮箱登录接口，请检查网络后重试")
        }
        return parseNetEaseLoginResponse(res)
    }

    func createNetEaseQRSession() async -> NetEaseQRSession? {
        let device = Self.randomHexUpper(length: 32)
        let anon = await ensureNetEaseAnonCookie() ?? ""
        guard let res = await postNetEaseEAPI(
            apiPath: "/api/login/qrcode/unikey",
            payload: ["type": 3],
            extraCookie: anon,
            deviceId: device,
            usePCDomain: true
        ),
              let key = res.json["unikey"] as? String, !key.isEmpty else {
            return nil
        }
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let chainId = "v1_\(device)_pc_login_\(ts)"
        let qrUrl = "https://music.163.com/login?codekey=\(Self.urlValueEnc(key))&chainId=\(Self.urlValueEnc(chainId))"
        return NetEaseQRSession(key: key, url: qrUrl, deviceId: device)
    }

    func createNetEaseQRKey() async -> String? {
        await createNetEaseQRSession()?.key
    }

    func pollNetEaseQR(session qr: NetEaseQRSession) async -> NetEaseQRPoll {
        let anon = await ensureNetEaseAnonCookie() ?? ""
        guard let res = await postNetEaseEAPI(
            apiPath: "/api/login/qrcode/client/login",
            payload: ["key": qr.key, "type": 3],
            extraCookie: anon,
            deviceId: qr.deviceId,
            usePCDomain: true
        ) else {
            return .failed("网络波动，等待重试…")
        }
        let root = res.json
        let code = root["code"] as? Int ?? 0
        switch code {
        case 800: return .expired
        case 801: return .waiting
        case 802: return .scanned(nickname: root["nickname"] as? String)
        case 803:
            var headers: [String: String] = [:]
            for (k, v) in res.http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String { headers[ks] = vs }
            }
            let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: res.url)
            var pairs: [String: String] = [:]
            for c in cookies where !c.value.isEmpty { pairs[c.name] = c.value }
            if let raw = root["cookie"] as? String, !raw.isEmpty {
                let metaKeys: Set<String> = ["path", "domain", "expires", "max-age", "httponly", "secure", "samesite"]
                for seg in raw.components(separatedBy: ";") {
                    let t = seg.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let eq = t.firstIndex(of: "=") else { continue }
                    let k = String(t[..<eq]).trimmingCharacters(in: .whitespaces)
                    let v = String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                    if !k.isEmpty, !v.isEmpty, !metaKeys.contains(k.lowercased()), pairs[k] == nil {
                        pairs[k] = v
                    }
                }
            }
            let merged = pairs.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            if !merged.isEmpty { return .authorized(cookie: merged) }
            return .failed("登录成功但未收到 Cookie，请改用桌面网页登录")
        default:
            let msg = (root["message"] as? String) ?? (root["msg"] as? String) ?? ""
            if code == 8821 || code == -462 || code == -460 || msg.contains("升级") || msg.contains("风险") || msg.contains("验证") {
                let reason = msg.isEmpty ? "\(code)" : "\(code)：\(msg)"
                return .refused("网易云拒绝了本次扫码（\(reason)），请切换「桌面网页」或「手机号」登录")
            }
            return .failed(msg.isEmpty ? "状态码 \(code)" : msg)
        }
    }

    func pollNetEaseQR(key: String) async -> NetEaseQRPoll {
        let fallback = NetEaseQRSession(key: key, url: "https://music.163.com/login?codekey=\(key)", deviceId: Self.stableMusicDeviceId().uppercased())
        return await pollNetEaseQR(session: fallback)
    }

    func fetchNetEaseAccount(cookie: String) async -> (nickname: String, avatarURL: String)? {
        guard let url = URL(string: "https://music.163.com/api/nuser/account/get") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let profile = root["profile"] as? [String: Any],
              let nick = profile["nickname"] as? String, !nick.isEmpty else { return nil }
        let avatar = Self.httpsURL(profile["avatarUrl"] as? String ?? "")
        return (nick, avatar)
    }

    // MARK: - Kugou Serverless Native QR Login

    static func kugouSign(_ params: [String: String], body: String = "") -> String {
        let salt = "NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt"
        let joined = params.keys.sorted().map { "\($0)=\(params[$0] ?? "")" }.joined()
        return md5Hex(salt + joined + body + salt).uppercased()
    }

    static func kugouQueryString(_ params: [String: String]) -> String {
        params.keys.sorted().map { "\($0)=\(urlValueEnc(params[$0] ?? ""))" }.joined(separator: "&")
    }

    func createKugouQR() async -> KugouQRSession? {
        let mid = Self.stableMusicDeviceId()
        let ts = "\(Int(Date().timeIntervalSince1970 * 1000))"
        let baseQR = "https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=1001&"
        var params: [String: String] = [
            "appid": "1001",
            "clienttime": ts,
            "clientver": "1000",
            "dfid": "-",
            "mid": mid,
            "plat": "4",
            "qrcode_txt": baseQR,
            "srcappid": "2919",
            "type": "1",
            "uuid": mid
        ]
        params["signature"] = Self.kugouSign(params)
        guard let url = URL(string: "https://login-user.kugou.com/v2/qrcode?\(Self.kugouQueryString(params))") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let key = d["qrcode"] as? String, !key.isEmpty else { return nil }
        var imgData: Data?
        if let rawImg = d["qrcode_img"] as? String {
            let b64 = rawImg.components(separatedBy: ",").last ?? rawImg
            imgData = Data(base64Encoded: b64)
        }
        return KugouQRSession(key: key, imageData: imgData, qrText: "\(baseQR)qrcode=\(key)")
    }

    func pollKugouQR(key: String) async -> KugouQRPoll {
        let mid = Self.stableMusicDeviceId()
        let ts = "\(Int(Date().timeIntervalSince1970 * 1000))"
        var params: [String: String] = [
            "appid": "1001",
            "clienttime": ts,
            "clientver": "1000",
            "dfid": "-",
            "mid": mid,
            "plat": "4",
            "qrcode": key,
            "srcappid": "2919",
            "uuid": mid
        ]
        params["signature"] = Self.kugouSign(params)
        guard let url = URL(string: "https://login-user.kugou.com/v2/get_userinfo_qrcode?\(Self.kugouQueryString(params))") else {
            return .failed("请求地址无效")
        }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = root["data"] as? [String: Any] else {
            return .failed("网络波动，等待重试…")
        }
        let st = d["status"] as? Int ?? -1
        switch st {
        case 0: return .expired
        case 1: return .waiting
        case 2: return .scanned(nickname: (d["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
        case 4:
            let token = (d["token"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let uid = d["userid"].map { String(describing: $0) } ?? ""
            var pairs: [String: String] = [:]
            if !token.isEmpty {
                pairs["t"] = token
                pairs["token"] = token
            }
            if !uid.isEmpty { pairs["KugooID"] = uid }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String { headers[ks] = vs }
            }
            for c in HTTPCookie.cookies(withResponseHeaderFields: headers, for: url) where !c.value.isEmpty {
                pairs[c.name] = c.value
            }
            let merged = pairs.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            guard !merged.isEmpty else { return .failed("未收到酷狗凭证，请改用桌面网页登录") }
            let nick = (d["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let pic = (d["pic"] as? String).map { Self.httpsURL($0) }
            return .authorized(cookie: merged, nickname: nick?.isEmpty == false ? nick : nil, avatarURL: pic)
        default:
            return .failed("等待酷狗 App 扫码…")
        }
    }

    // MARK: - Kugou Native Phone SMS, WeChat QR, Token Refresh & Direct /v5/url Playback

    enum KugouQRKind: String, CaseIterable {
        case kugou = "酷狗扫码"
        case wechat = "微信扫码"
    }

    struct KugouWeChatQRSession {
        let uuid: String
        let imageData: Data?
        let qrText: String
    }

    static let kugouPubKeyB64 = "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDIAG7QOELSYoIJvTFJhMpe1s/gbjDJX51HBNnEl5HXqTW6lQ7LC8jr9fWZTwusknp+sVGzwd40MwP6U5yDE27M/X1+UR4tvOGOqp94TJtQ1EPnWGWXngpeIW5GxoQGao1rmYWAu6oi1z9XkChrsUdC6DJE5E221wf/4WLFxwAtRQIDAQAB"
    static let kugouAndroidSalt = "OIlwieks28dk2k092lksi2UIkp"
    static let kugouWXAppId = "wx79f2c4418704b4f8"
    static let kugouWXSecret = "4efcab88b700769e376e3f6087b8abc9"

    static func makeSecPublicKey(fromSPKIBase64 b64: String) -> SecKey? {
        guard let spki = Data(base64Encoded: b64) else { return nil }
        let oidPrefix: [UInt8] = [0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00]
        var keyDer = spki
        let bytes = [UInt8](spki)
        if let oidRange = spki.range(of: Data(oidPrefix)) {
            var idx = oidRange.upperBound
            if idx < bytes.count, bytes[idx] == 0x03 {
                idx += 1
                if idx < bytes.count {
                    let lenByte = bytes[idx]
                    idx += 1
                    if lenByte & 0x80 != 0 { idx += Int(lenByte & 0x7F) }
                    if idx < bytes.count, bytes[idx] == 0x00 {
                        idx += 1
                        keyDer = spki.subdata(in: idx..<spki.count)
                    }
                }
            }
        }
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]
        return SecKeyCreateWithData(keyDer as CFData, attrs as CFDictionary, nil)
            ?? SecKeyCreateWithData(spki as CFData, attrs as CFDictionary, nil)
    }

    static func aesCBCCrypt(data: Data, key: Data, iv: Data, encrypt: Bool) -> Data? {
        let outCap = data.count + kCCBlockSizeAES128
        var out = [UInt8](repeating: 0, count: outCap)
        var outLen: Int = 0
        let status = CCCrypt(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding),
            [UInt8](key), key.count,
            [UInt8](iv),
            [UInt8](data), data.count,
            &out, outCap,
            &outLen
        )
        guard status == kCCSuccess else { return nil }
        return Data(out.prefix(outLen))
    }

    static func kugouRawRSAEncryptHex(_ plaintext: Data) -> String? {
        guard let secKey = makeSecPublicKey(fromSPKIBase64: kugouPubKeyB64) else { return nil }
        let blockSize = SecKeyGetBlockSize(secKey)
        guard plaintext.count <= blockSize else { return nil }
        var padded = Data(count: blockSize)
        padded.replaceSubrange(0..<plaintext.count, with: plaintext)
        var err: Unmanaged<CFError>?
        guard let encrypted = SecKeyCreateEncryptedData(secKey, .rsaEncryptionRaw, padded as CFData, &err) as Data? else {
            return nil
        }
        return encrypted.map { String(format: "%02x", $0) }.joined()
    }

    static func kugouAesEncrypt(_ jsonObj: [String: Any], fixedKey: String? = nil, fixedIv: String? = nil) -> (hex: String, tempKey: String)? {
        guard let plain = try? JSONSerialization.data(withJSONObject: jsonObj, options: [.withoutEscapingSlashes]) else { return nil }
        let tempKey = fixedKey ?? String(md5Hex(UUID().uuidString).prefix(16))
        let keyStr = (fixedKey != nil && fixedIv != nil) ? fixedKey! : String(md5Hex(tempKey).prefix(32))
        let ivStr = fixedIv ?? String(keyStr.suffix(16))
        guard let ct = aesCBCCrypt(data: plain, key: Data(keyStr.utf8), iv: Data(ivStr.utf8), encrypt: true) else { return nil }
        return (ct.map { String(format: "%02x", $0) }.joined(), tempKey)
    }

    static func kugouAesDecrypt(hex: String, tempKey: String) -> [String: Any]? {
        let keyStr = String(md5Hex(tempKey).prefix(32))
        let ivStr = String(keyStr.suffix(16))
        let chars = Array(hex)
        guard chars.count % 2 == 0 else { return nil }
        var ct = Data(capacity: chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let b = UInt8(String(chars[i...i + 1]), radix: 16) else { return nil }
            ct.append(b)
            i += 2
        }
        guard let plain = aesCBCCrypt(data: ct, key: Data(keyStr.utf8), iv: Data(ivStr.utf8), encrypt: false) else { return nil }
        if let obj = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any] { return obj }
        if let text = String(data: plain, encoding: .utf8), !text.isEmpty { return ["token": text] }
        return nil
    }

    static func kugouAndroidSign(_ params: [String: String], body: String = "") -> String {
        let joined = params.keys.sorted().map { "\($0)=\(params[$0] ?? "")" }.joined()
        return md5Hex(kugouAndroidSalt + joined + body + kugouAndroidSalt)
    }

    static func parseKugouCookie(_ cookie: String) -> (token: String, userid: String, t1: String, dfid: String) {
        var map: [String: String] = [:]
        for seg in cookie.components(separatedBy: ";") {
            let t = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = t.firstIndex(of: "=") else { continue }
            let k = String(t[..<eq]).trimmingCharacters(in: .whitespaces)
            let v = String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !k.isEmpty, !v.isEmpty { map[k] = v }
        }
        let token = map["token"] ?? map["t"] ?? ""
        let userid = map["userid"] ?? map["KugooID"] ?? "0"
        let t1 = map["t1"] ?? ""
        let dfid = map["dfid"] ?? "-"
        return (token, userid, t1, dfid)
    }

    func sendKugouSMSCode(phone: String, countryCode: String = "86") async -> NetEaseSMSResult {
        let norm = Self.normalizePhone(phone, countryCode: countryCode)
        guard norm.phone.count >= 6 else { return .failed("请输入有效的手机号") }
        let mid = Self.stableMusicDeviceId()
        let ts = "\(Int(Date().timeIntervalSince1970))"
        let bodyObj: [String: Any] = ["businessid": 5, "mobile": norm.phone, "plat": 3]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj, options: [.withoutEscapingSlashes]),
              let bodyStr = String(data: bodyData, encoding: .utf8) else { return .failed("参数编码失败") }
        var qp: [String: String] = [
            "dfid": "-", "mid": mid, "uuid": "-",
            "appid": "1005", "clientver": "20489", "clienttime": ts
        ]
        qp["signature"] = Self.kugouAndroidSign(qp, body: bodyStr)
        guard let url = URL(string: "https://login-user.kugou.com/v7/send_mobile_code?\(Self.kugouQueryString(qp))") else {
            return .failed("请求地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("-", forHTTPHeaderField: "dfid")
        req.setValue(mid, forHTTPHeaderField: "mid")
        req.setValue(ts, forHTTPHeaderField: "clienttime")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failed("无法直连酷狗短信接口，请检查网络或改用扫码登录")
        }
        if (root["status"] as? Int) == 1 { return .sent }
        let msg = (root["data"] as? String) ?? (root["error"] as? String) ?? "发送失败（状态码 \(root["error_code"] ?? 0)）"
        return .failed(msg)
    }

    func loginKugouByPhone(phone: String, countryCode: String = "86", code: String) async -> NetEasePhoneLoginResult {
        let norm = Self.normalizePhone(phone, countryCode: countryCode)
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard norm.phone.count >= 6 else { return .failed("请输入有效的手机号") }
        guard !cleanCode.isEmpty else { return .failed("请输入短信验证码") }
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        let ts = "\(nowMs / 1000)"
        let mid = Self.stableMusicDeviceId()
        guard let enc = Self.kugouAesEncrypt(["mobile": norm.phone, "code": cleanCode]),
              let pkPlain = try? JSONSerialization.data(withJSONObject: ["clienttime_ms": nowMs, "key": enc.tempKey], options: [.withoutEscapingSlashes]),
              let pkHex = Self.kugouRawRSAEncryptHex(pkPlain)?.uppercased() else {
            return .failed("加密参数初始化失败")
        }
        let maskedMobile = norm.phone.count >= 11
            ? "\(norm.phone.prefix(2))*****\(norm.phone.suffix(1))"
            : norm.phone
        let signParamsKey = Self.md5Hex("1005\(Self.kugouAndroidSalt)20489\(nowMs)")
        let dataMap: [String: Any] = [
            "plat": 1,
            "support_multi": 1,
            "t1": 0,
            "t2": 0,
            "t3": "MCwwLDAsMCwwLDAsMCwwLDA=",
            "clienttime_ms": nowMs,
            "mobile": maskedMobile,
            "key": signParamsKey,
            "pk": pkHex,
            "params": enc.hex
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: dataMap, options: [.withoutEscapingSlashes]),
              let bodyStr = String(data: bodyData, encoding: .utf8) else { return .failed("参数构建失败") }
        var qp: [String: String] = [
            "dfid": "-", "mid": mid, "uuid": "-",
            "appid": "1005", "clientver": "20489", "clienttime": ts
        ]
        qp["signature"] = Self.kugouAndroidSign(qp, body: bodyStr)
        guard let url = URL(string: "https://loginserviceretry.kugou.com/v7/login_by_verifycode?\(Self.kugouQueryString(qp))") else {
            return .failed("请求地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("Android16-1070-11440-130-0-LOGIN-wifi", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "support-calm")
        req.setValue("-", forHTTPHeaderField: "dfid")
        req.setValue(mid, forHTTPHeaderField: "mid")
        req.setValue(ts, forHTTPHeaderField: "clienttime")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failed("无法直连酷狗登录接口，请检查网络或改用扫码")
        }
        guard (root["status"] as? Int) == 1, var d = root["data"] as? [String: Any] else {
            let msg = (root["data"] as? String) ?? (root["error"] as? String) ?? "登录失败（状态码 \(root["error_code"] ?? 0)）"
            if msg.contains("验证") || (root["error_code"] as? Int) == 20028 {
                return .requiresWebOrQR(msg)
            }
            return .failed(msg)
        }
        if let secu = d["secu_params"] as? String, !secu.isEmpty,
           let dec = Self.kugouAesDecrypt(hex: secu, tempKey: enc.tempKey) {
            for (k, v) in dec { d[k] = v }
        }
        let token = (d["token"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let uid = d["userid"].map { String(describing: $0) } ?? ""
        let t1 = (d["t1"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return .requiresWebOrQR("登录成功但未解析到 token，请改用酷狗扫码登录") }
        var parts = ["t=\(token)", "token=\(token)"]
        if !uid.isEmpty && uid != "0" {
            parts.append("KugooID=\(uid)")
            parts.append("userid=\(uid)")
        }
        if !t1.isEmpty { parts.append("t1=\(t1)") }
        let nick = (d["nickname"] as? String ?? d["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let pic = (d["pic"] as? String).map { Self.httpsURL($0) }
        return .authorized(cookie: parts.joined(separator: "; "), nickname: nick?.isEmpty == false ? nick : nil, avatarURL: pic)
    }

    func createKugouWeChatQR() async -> KugouWeChatQRSession? {
        guard let tokURL = URL(string: "https://api.weixin.qq.com/cgi-bin/token?appid=\(Self.kugouWXAppId)&secret=\(Self.kugouWXSecret)&grant_type=client_credential") else { return nil }
        guard let (td, tr) = try? await session.data(for: URLRequest(url: tokURL)),
              (tr as? HTTPURLResponse)?.statusCode == 200,
              let tj = (try? JSONSerialization.jsonObject(with: td)) as? [String: Any],
              let accessToken = tj["access_token"] as? String, !accessToken.isEmpty else { return nil }
        guard let tickURL = URL(string: "https://api.weixin.qq.com/cgi-bin/ticket/getticket?access_token=\(Self.urlValueEnc(accessToken))&type=2") else { return nil }
        guard let (kd, kr) = try? await session.data(for: URLRequest(url: tickURL)),
              (kr as? HTTPURLResponse)?.statusCode == 200,
              let kj = (try? JSONSerialization.jsonObject(with: kd)) as? [String: Any],
              let ticket = kj["ticket"] as? String, !ticket.isEmpty else { return nil }
        let ts = "\(Int(Date().timeIntervalSince1970 * 1000))"
        let nonce = Self.md5Hex(UUID().uuidString)
        let rawSig = "appid=\(Self.kugouWXAppId)&noncestr=\(nonce)&sdk_ticket=\(ticket)&timestamp=\(ts)"
        let sig = Insecure.SHA1.hash(data: Data(rawSig.utf8)).map { String(format: "%02x", $0) }.joined()
        guard let qrURL = URL(string: "https://open.weixin.qq.com/connect/sdk/qrconnect?appid=\(Self.kugouWXAppId)&noncestr=\(nonce)&timestamp=\(ts)&scope=snsapi_userinfo&signature=\(sig)") else { return nil }
        guard let (qd, qr) = try? await session.data(for: URLRequest(url: qrURL)),
              (qr as? HTTPURLResponse)?.statusCode == 200,
              let qj = (try? JSONSerialization.jsonObject(with: qd)) as? [String: Any],
              (qj["errcode"] as? Int) == 0,
              let uuid = qj["uuid"] as? String, !uuid.isEmpty else { return nil }
        let qrDict = qj["qrcode"] as? [String: Any]
        let b64 = qrDict?["qrcodebase64"] as? String
        let imgData = b64.flatMap { Data(base64Encoded: $0) }
        return KugouWeChatQRSession(uuid: uuid, imageData: imgData, qrText: "https://open.weixin.qq.com/connect/confirm?uuid=\(uuid)")
    }

    func pollKugouWeChatQR(uuid: String) async -> KugouQRPoll {
        guard let url = URL(string: "https://long.open.weixin.qq.com/connect/l/qrconnect?f=json&uuid=\(Self.urlValueEnc(uuid))") else {
            return .failed("请求地址无效")
        }
        do {
            let (data, resp) = try await MusicDirectNet.longPollSession.data(for: URLRequest(url: url))
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return .waiting
            }
            let code = j["wx_errcode"] as? Int ?? 408
            switch code {
            case 408: return .waiting
            case 404: return .scanned(nickname: nil)
            case 402: return .expired
            case 403: return .failed("已取消微信授权，请刷新二维码重试")
            case 405:
                guard let wxCode = j["wx_code"] as? String, !wxCode.isEmpty else {
                    return .failed("未获取到微信授权 code")
                }
                return await authorizeKugouWeChat(code: wxCode)
            default:
                return .waiting
            }
        } catch {
            return .waiting
        }
    }

    func authorizeKugouWeChat(code: String) async -> KugouQRPoll {
        guard let tokURL = URL(string: "https://api.weixin.qq.com/sns/oauth2/access_token?appid=\(Self.kugouWXAppId)&secret=\(Self.kugouWXSecret)&code=\(Self.urlValueEnc(code))&grant_type=authorization_code") else {
            return .failed("授权地址无效")
        }
        var tokReq = URLRequest(url: tokURL)
        tokReq.httpMethod = "POST"
        guard let (td, tr) = try? await session.data(for: tokReq),
              (tr as? HTTPURLResponse)?.statusCode == 200,
              let tj = (try? JSONSerialization.jsonObject(with: td)) as? [String: Any],
              let accessToken = tj["access_token"] as? String, !accessToken.isEmpty,
              let openid = tj["openid"] as? String, !openid.isEmpty else {
            return .failed("微信授权换取 token 失败，请重试")
        }
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        let ts = "\(nowMs / 1000)"
        let mid = Self.stableMusicDeviceId()
        guard let enc = Self.kugouAesEncrypt(["access_token": accessToken]),
              let pkPlain = try? JSONSerialization.data(withJSONObject: ["clienttime_ms": nowMs, "key": enc.tempKey], options: [.withoutEscapingSlashes]),
              let pkHex = Self.kugouRawRSAEncryptHex(pkPlain)?.uppercased() else {
            return .failed("酷狗加密失败")
        }
        let dataMap: [String: Any] = [
            "force_login": 1,
            "partnerid": 36,
            "clienttime_ms": nowMs,
            "t1": 0,
            "t2": 0,
            "t3": "MCwwLDAsMCwwLDAsMCwwLDA=",
            "openid": openid,
            "params": enc.hex,
            "pk": pkHex
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: dataMap, options: [.withoutEscapingSlashes]),
              let bodyStr = String(data: bodyData, encoding: .utf8) else { return .failed("参数失败") }
        var qp: [String: String] = [
            "dfid": "-", "mid": mid, "uuid": "-",
            "appid": "1005", "clientver": "20489", "clienttime": ts
        ]
        qp["signature"] = Self.kugouAndroidSign(qp, body: bodyStr)
        guard let url = URL(string: "https://gateway.kugou.com/v6/login_by_openplat?\(Self.kugouQueryString(qp))") else {
            return .failed("请求地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("login.user.kugou.com", forHTTPHeaderField: "x-router")
        req.setValue("-", forHTTPHeaderField: "dfid")
        req.setValue(mid, forHTTPHeaderField: "mid")
        req.setValue(ts, forHTTPHeaderField: "clienttime")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (root["status"] as? Int) == 1,
              var d = root["data"] as? [String: Any] else {
            return .failed("酷狗微信登录换票失败，请改用酷狗 App 扫码或手机号")
        }
        if let secu = d["secu_params"] as? String, !secu.isEmpty,
           let dec = Self.kugouAesDecrypt(hex: secu, tempKey: enc.tempKey) {
            for (k, v) in dec { d[k] = v }
        }
        let token = (d["token"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let uid = d["userid"].map { String(describing: $0) } ?? ""
        let t1 = (d["t1"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return .failed("未收到酷狗 token") }
        var parts = ["t=\(token)", "token=\(token)"]
        if !uid.isEmpty && uid != "0" { parts.append("KugooID=\(uid)"); parts.append("userid=\(uid)") }
        if !t1.isEmpty { parts.append("t1=\(t1)") }
        let nick = (d["nickname"] as? String ?? d["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let pic = (d["pic"] as? String).map { Self.httpsURL($0) }
        return .authorized(cookie: parts.joined(separator: "; "), nickname: nick?.isEmpty == false ? nick : nil, avatarURL: pic)
    }

    func refreshKugouCookie(_ cookie: String) async -> String? {
        let parsed = Self.parseKugouCookie(cookie)
        guard !parsed.token.isEmpty, !parsed.userid.isEmpty, parsed.userid != "0" else { return nil }
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        let ts = nowMs / 1000
        let mid = Self.stableMusicDeviceId()
        guard let p3 = Self.kugouAesEncrypt(["clienttime": ts, "token": parsed.token], fixedKey: "90b8382a1bb4ccdcf063102053fd75b8", fixedIv: "f063102053fd75b8"),
              let encParams = Self.kugouAesEncrypt([:]),
              let pkPlain = try? JSONSerialization.data(withJSONObject: ["clienttime_ms": nowMs, "key": encParams.tempKey], options: [.withoutEscapingSlashes]),
              let pkHex = Self.kugouRawRSAEncryptHex(pkPlain) else { return nil }
        let dataMap: [String: Any] = [
            "dfid": parsed.dfid, "p3": p3.hex, "plat": 1, "t1": 0, "t2": 0,
            "t3": "MCwwLDAsMCwwLDAsMCwwLDA=", "pk": pkHex, "params": encParams.hex,
            "userid": parsed.userid, "clienttime_ms": nowMs
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: dataMap, options: [.withoutEscapingSlashes]),
              let bodyStr = String(data: bodyData, encoding: .utf8) else { return nil }
        var qp: [String: String] = [
            "dfid": parsed.dfid, "mid": mid, "uuid": "-",
            "appid": "1005", "clientver": "20489", "clienttime": "\(ts)",
            "token": parsed.token, "userid": parsed.userid
        ]
        qp["signature"] = Self.kugouAndroidSign(qp, body: bodyStr)
        guard let url = URL(string: "https://login-user.kugou.com/v5/login_by_token?\(Self.kugouQueryString(qp))") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (root["status"] as? Int) == 1,
              var d = root["data"] as? [String: Any] else { return nil }
        if let secu = d["secu_params"] as? String, !secu.isEmpty,
           let dec = Self.kugouAesDecrypt(hex: secu, tempKey: encParams.tempKey) {
            for (k, v) in dec { d[k] = v }
        }
        let newToken = (d["token"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newToken.isEmpty else { return nil }
        let uid = d["userid"].map { String(describing: $0) } ?? parsed.userid
        let newT1 = (d["t1"] as? String) ?? parsed.t1
        var parts = ["t=\(newToken)", "token=\(newToken)", "KugooID=\(uid)", "userid=\(uid)"]
        if !newT1.isEmpty { parts.append("t1=\(newT1)") }
        if parsed.dfid != "-" { parts.append("dfid=\(parsed.dfid)") }
        let refreshed = parts.joined(separator: "; ")
        await MainActor.run {
            let store = MusicStore.shared
            if let pref = store.sourcePrefs.first(where: { $0.kind == .kugou }) {
                store.setSourceAccount(pref.id, cookie: refreshed, nickname: pref.accountNickname, avatarURL: pref.accountAvatarURL)
            }
        }
        return refreshed
    }

    func resolveKugouStream(
        hash: String,
        cookie: String,
        allowRefresh: Bool = true,
        preferredQuality: MusicAudioQuality = .hires,
        expectedDurationSec: Double = 0
    ) async -> ResolvedAudio? {
        let cleanHash = hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parsed = Self.parseKugouCookie(cookie)
        guard !cleanHash.isEmpty, !parsed.token.isEmpty else { return nil }
        let mid = Self.stableMusicDeviceId()
        let ts = "\(Int(Date().timeIntervalSince1970))"
        let skey = Self.md5Hex("\(cleanHash)57ae12eb6890223e355ccfcb74edf70d1005\(mid)\(parsed.userid)")
        let specs: [(q: String, label: String)] = switch preferredQuality {
        case .hires, .lossless: [("flac", "FLAC 无损"), ("320", "MP3 320k"), ("128", "MP3 128k")]
        case .exhigh: [("320", "MP3 320k"), ("128", "MP3 128k")]
        case .standard: [("128", "MP3 128k")]
        }
        for spec in specs {
            var qp: [String: String] = [
                "dfid": parsed.dfid, "mid": mid, "uuid": "-", "appid": "1005",
                "clientver": "11430", "clienttime": ts, "token": parsed.token, "userid": parsed.userid,
                "album_id": "0", "area_code": "1", "hash": cleanHash, "ssa_flag": "is_fromtrack",
                "version": "11430", "page_id": "151369488", "quality": spec.q, "album_audio_id": "0",
                "behavior": "play", "pid": "2", "cmd": "26", "pidversion": "3001",
                "IsFreePart": "0", "ppage_id": "463467626,350369493,788954147",
                "cdnBackup": "1", "module": "", "key": skey
            ]
            qp["signature"] = Self.kugouAndroidSign(qp)
            guard let url = URL(string: "https://gateway.kugou.com/v5/url?\(Self.kugouQueryString(qp))") else { continue }
            var req = URLRequest(url: url)
            req.setValue("Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi", forHTTPHeaderField: "User-Agent")
            req.setValue("trackercdn.kugou.com", forHTTPHeaderField: "x-router")
            req.setValue(parsed.dfid, forHTTPHeaderField: "dfid")
            req.setValue(mid, forHTTPHeaderField: "mid")
            req.setValue(ts, forHTTPHeaderField: "clienttime")
            guard let (data, resp) = try? await session.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let urls = (root["url"] as? [String])?.filter { !$0.isEmpty } ?? []
            if let firstStr = urls.first, let streamURL = URL(string: Self.httpsURL(firstStr)) {
                let rawBr = (root["bitRate"] as? Int) ?? (root["bitrate"] as? Int) ?? 0
                let kbps = rawBr > 2000 ? rawBr / 1000 : rawBr
                let ext = ((root["extName"] as? String) ?? (root["extname"] as? String) ?? (spec.q == "flac" ? "flac" : "mp3")).uppercased()
                let timeLen = Double((root["timeLength"] as? Int) ?? (root["timelength"] as? Int) ?? 0)
                let durSec = timeLen > 1000 ? timeLen / 1000.0 : timeLen
                let isPreview = (root["is_free_part"] as? Int) == 1
                    || (expectedDurationSec > 75 && durSec > 5 && durSec <= 65 && durSec < expectedDurationSec * 0.6)
                var realLabel: String
                if ext == "FLAC" || kbps >= 700 {
                    realLabel = kbps > 0 ? "FLAC 无损 · \(kbps)k" : "FLAC 无损"
                } else if kbps > 0 {
                    realLabel = "\(ext) \(kbps)k"
                } else {
                    realLabel = spec.label
                }
                if isPreview {
                    let sec = durSec > 5 ? Int(round(durSec)) : 60
                    realLabel += " · \(sec)s试听"
                }
                return ResolvedAudio(
                    url: streamURL,
                    headers: [:],
                    qualityLabel: realLabel,
                    entitlement: isPreview ? .preview : .full,
                    actualSource: .kugou,
                    isCached: false
                )
            }
            if allowRefresh, (root["errcode"] as? Int) == 20010 || (root["status"] as? Int) == 0 {
                if let refreshed = await refreshKugouCookie(cookie) {
                    return await resolveKugouStream(hash: cleanHash, cookie: refreshed, allowRefresh: false, preferredQuality: preferredQuality, expectedDurationSec: expectedDurationSec)
                }
            }
        }
        return nil
    }

}
