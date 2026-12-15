import Foundation
import CryptoKit
import CommonCrypto
import Security

extension MusicProviderHub {
    // MARK: - QQ Music Serverless Native Phone SMS / QQ QR / WeChat QR Login & Vkey Playback

    enum QQSMSResult: Equatable {
        case sent
        case captchaRequired(securityURL: String?)
        case failed(String)
    }

    enum QQPhoneLoginResult: Equatable {
        case authorized(cookie: String, nickname: String?, avatarURL: String?)
        case failed(String)
    }

    enum QQQRKind: String, CaseIterable {
        case qq = "QQ 扫码"
        case wechat = "微信扫码"
    }

    struct QQQRSession {
        let kind: QQQRKind
        let identifier: String
        let imageData: Data
    }

    enum QQQRPoll {
        case waiting
        case scanned
        case expired
        case refused
        case authorized(cookie: String, nickname: String?, avatarURL: String?)
        case failed(String)
    }

    static func qqHash33(_ s: String, seed: Int = 0) -> Int {
        var h: UInt64 = UInt64(seed) & 0x7fff_ffff
        for scalar in s.unicodeScalars {
            h = ((h &<< 5) &+ h &+ UInt64(scalar.value)) & 0x7fff_ffff
        }
        return Int(h)
    }

    static func qqZZCSign(_ payload: String) -> String {
        let digestBytes = Array(Insecure.SHA1.hash(data: Data(payload.utf8)))
        let hex = digestBytes.map { String(format: "%02X", $0) }.joined()
        let chars = Array(hex)
        let part1Idx = [23, 14, 6, 36, 16, 7, 19]
        let part2Idx = [16, 1, 32, 12, 19, 27, 8, 5]
        let scramble: [UInt8] = [89, 39, 179, 150, 218, 82, 58, 252, 177, 52, 186, 123, 120, 64, 242, 133, 143, 161, 121, 179]
        let p1 = String(part1Idx.map { chars[$0] })
        let p2 = String(part2Idx.map { chars[$0] })
        var xored = [UInt8](repeating: 0, count: 20)
        for i in 0..<20 {
            xored[i] = scramble[i] ^ digestBytes[i]
        }
        let b64 = Data(xored).base64EncodedString()
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: "+", with: "")
            .replacingOccurrences(of: "=", with: "")
        return "zzc\(p1)\(b64)\(p2)".lowercased()
    }

    static func parseQQCookie(_ cookie: String) -> (uin: String, musickey: String, loginType: Int) {
        var map: [String: String] = [:]
        for seg in cookie.components(separatedBy: ";") {
            let t = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = t.firstIndex(of: "=") else { continue }
            let k = String(t[..<eq]).trimmingCharacters(in: .whitespaces)
            let v = String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !k.isEmpty, !v.isEmpty { map[k] = v }
        }
        let rawUin = map["qqmusic_uin"] ?? map["musicid"] ?? map["uin"] ?? ""
        let uin = rawUin.filter(\.isNumber)
        let musickey = map["musickey"] ?? map["qm_keyst"] ?? map["qqmusic_key"] ?? ""
        let lt: Int
        if let rawLt = map["tmeLoginType"], let parsed = Int(rawLt) {
            lt = parsed
        } else if musickey.hasPrefix("W_X") {
            lt = 1
        } else if !musickey.isEmpty {
            lt = 2
        } else {
            lt = 0
        }
        return (uin, musickey, lt)
    }

    static let qqQimeiPubKeyB64 = "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDEIxgwoutfwoJxcGQeedgP7FG9qaIuS0qzfR8gWkrkTZKM2iWHn2ajQpBRZjMSoSf6+KJGvar2ORhBfpDXyVtZCKpqLQ+FLkpncClKVIrBwv6PHyUvuCb0rIarmgDnzkfQAqVufEtR64iazGDKatvJ9y6B9NMbHddGSAUmRTCrHQIDAQAB"

    func ensureQQQimei() async -> String {
        if let hit = cachedQimei36, !hit.isEmpty { return hit }
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: "stv.music.qq.qimei36") ?? ""
        let savedAt = defaults.double(forKey: "stv.music.qq.qimei36.ts")
        if !saved.isEmpty, Date().timeIntervalSince1970 - savedAt < 86400 {
            cachedQimei36 = saved
            return saved
        }
        guard let secKey = Self.makeSecPublicKey(fromSPKIBase64: Self.qqQimeiPubKeyB64) else { return "" }
        let aid = String(Self.stableMusicDeviceId().prefix(16))
        let cryptKey = String(Self.md5Hex(UUID().uuidString).prefix(16))
        let nonce = String(Self.md5Hex("\(UUID().uuidString)-n").prefix(16))
        guard let ozData = Self.aesCBCCrypt(data: Data(aid.utf8), key: Data("lvcwmSYVr2Axv1gn".utf8), iv: Data("Zs0ntDqG2jyhKN0c".utf8), encrypt: true),
              let ooData = Self.aesCBCCrypt(data: Data("Pixel 8".utf8), key: Data("lvcwmSYVr2Axv1gn".utf8), iv: Data("Zs0ntDqG2jyhKN0c".utf8), encrypt: true) else { return "" }
        let reserved: [String: Any] = [
            "harmony": "0", "clone": "0", "containe": "",
            "oz": ozData.base64EncodedString(), "oo": ooData.base64EncodedString(),
            "kelong": "0", "ip": "192.168.1.25", "uptimes": "2026-11-28 04:00:00",
            "multiUser": "0", "bod": "shiba", "brd": "Google", "dv": "shiba",
            "firstLevel": "34", "manufact": "Google", "name": "shiba", "host": "abfarm",
            "kernel": "Linux", "pre": "0", "av": "20.9.0.8", "ch": ""
        ]
        guard let resData = try? JSONSerialization.data(withJSONObject: reserved, options: [.withoutEscapingSlashes]),
              let resStr = String(data: resData, encoding: .utf8) else { return "" }
        let payload: [String: Any] = [
            "androidId": aid, "platformId": 1, "appKey": "0AND0HD6FE4HY80F",
            "appVersion": "20.9.0.8", "beaconIdSrc": "k1:2026-11-01123456.123456789;k3:0000000000000000;",
            "brand": "Google", "channelId": "10003505", "cid": "", "imei": "861234567890123",
            "imsi": "", "mac": "", "model": "Pixel 8", "networkType": "wifi", "oaid": "",
            "osVersion": "Android 14,level 34", "qimei": "", "qimei36": "", "sdkVersion": "1.2.13.6",
            "targetSdkVersion": "30", "audit": "", "userId": "{}", "packageId": "com.tencent.qqmusic",
            "deviceType": "Phone", "sdkName": "", "reserved": resStr
        ]
        var rsaErr: Unmanaged<CFError>?
        guard let payloadData = try? JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes]),
              let rsaCT = SecKeyCreateEncryptedData(secKey, .rsaEncryptionPKCS1, Data(cryptKey.utf8) as CFData, &rsaErr) as Data?,
              let paramsCT = Self.aesCBCCrypt(data: payloadData, key: Data(cryptKey.utf8), iv: Data(cryptKey.utf8), encrypt: true) else { return "" }
        let keyB64 = rsaCT.base64EncodedString()
        let paramsB64 = paramsCT.base64EncodedString()
        let ts = Int(Date().timeIntervalSince1970)
        let extra = "{\"appKey\":\"0AND0HD6FE4HY80F\"}"
        let reqSign = Self.md5Hex("\(keyB64)\(paramsB64)\(ts * 1000)\(nonce)ZdJqM15EeO2zWc08\(extra)")
        let hdrSign = Self.md5Hex("qimei_qq_androidpzAuCmaFAaFaHrdakPjLIEqKrGnSOOvH\(ts)")
        let qBody: [String: Any] = [
            "app": 0, "os": 1,
            "qimeiParams": [
                "key": keyB64, "params": paramsB64, "time": "\(ts)",
                "nonce": nonce, "sign": reqSign, "extra": extra
            ]
        ]
        guard let qBodyData = try? JSONSerialization.data(withJSONObject: qBody, options: [.withoutEscapingSlashes]),
              let url = URL(string: "https://api.tencentmusic.com/tme/trpc/proxy") else { return "" }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = qBodyData
        req.setValue("api.tencentmusic.com", forHTTPHeaderField: "Host")
        req.setValue("GetQimei", forHTTPHeaderField: "method")
        req.setValue("trpc.tme_datasvr.qimeiproxy.QimeiProxy", forHTTPHeaderField: "service")
        req.setValue("qimei_qq_android", forHTTPHeaderField: "appid")
        req.setValue(hdrSign, forHTTPHeaderField: "sign")
        req.setValue("QQMusic", forHTTPHeaderField: "user-agent")
        req.setValue("\(ts)", forHTTPHeaderField: "timestamp")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let innerStr = root["data"] as? String,
              let innerObj = (try? JSONSerialization.jsonObject(with: Data(innerStr.utf8))) as? [String: Any],
              let d = innerObj["data"] as? [String: Any],
              let q36 = d["q36"] as? String, !q36.isEmpty else { return "" }
        cachedQimei36 = q36
        defaults.set(q36, forKey: "stv.music.qq.qimei36")
        defaults.set(Date().timeIntervalSince1970, forKey: "stv.music.qq.qimei36.ts")
        return q36
    }

    func postQQMusicCGI(
        module: String,
        method: String,
        param: [String: Any],
        commExtra: [String: Any] = [:],
        cookie: String? = nil
    ) async -> (code: Int, data: [String: Any])? {
        let guid = Self.stableMusicDeviceId()
        let q36 = await ensureQQQimei()
        var comm: [String: Any] = [
            "ct": "11",
            "cv": "20090008",
            "v": "20090008",
            "chid": "10003505",
            "tmeAppID": "qqmusic",
            "OpenUDID": guid,
            "udid": guid,
            "os_ver": "14",
            "phonetype": "iPhone"
        ]
        if !q36.isEmpty { comm["QIMEI36"] = q36 }
        if let cookie, !cookie.isEmpty {
            let parsed = Self.parseQQCookie(cookie)
            if !parsed.uin.isEmpty { comm["qq"] = parsed.uin }
            if !parsed.musickey.isEmpty { comm["authst"] = parsed.musickey }
            if parsed.loginType > 0 { comm["tmeLoginType"] = "\(parsed.loginType)" }
        }
        for (k, v) in commExtra {
            comm[k] = "\(v)"
        }
        let bodyObj: [String: Any] = [
            "comm": comm,
            "req_0": [
                "module": module,
                "method": method,
                "param": param
            ]
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj, options: [.withoutEscapingSlashes]),
              let bodyText = String(data: bodyData, encoding: .utf8) else { return nil }
        let sig = Self.qqZZCSign(bodyText)
        guard let url = URL(string: "https://u.y.qq.com/cgi-bin/musics.fcg?sign=\(sig)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("QQMusic 20090008(android 14)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        if let cookie, !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let req0 = root["req_0"] as? [String: Any] else { return nil }
        let code = req0["code"] as? Int ?? -1
        let d = req0["data"] as? [String: Any] ?? [:]
        return (code, d)
    }

    static func buildQQCookie(from data: [String: Any], defaultLoginType: Int) -> String? {
        let strId = (data["str_musicid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let numId = data["musicid"].map { String(describing: $0) } ?? ""
        let musicid = (strId?.isEmpty == false && strId != "0") ? strId! : (numId != "0" ? numId : "")
        let musickey = (data["musickey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !musicid.isEmpty, !musickey.isEmpty else { return nil }
        let loginType = (data["loginType"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            ?? (musickey.hasPrefix("W_X") ? 1 : defaultLoginType)
        var parts = [
            "uin=\(musicid)",
            "qqmusic_uin=\(musicid)",
            "qm_keyst=\(musickey)",
            "qqmusic_key=\(musickey)",
            "musickey=\(musickey)",
            "tmeLoginType=\(loginType)"
        ]
        if let openid = data["openid"] as? String, !openid.isEmpty { parts.append("openid=\(openid)") }
        if let unionid = data["unionid"] as? String, !unionid.isEmpty { parts.append("unionid=\(unionid)") }
        if let euin = data["encryptUin"] as? String, !euin.isEmpty { parts.append("euin=\(euin)") }
        if let rk = data["refresh_key"] as? String, !rk.isEmpty { parts.append("refresh_key=\(rk)") }
        if let rt = data["refresh_token"] as? String, !rt.isEmpty { parts.append("refresh_token=\(rt)") }
        return parts.joined(separator: "; ")
    }

    static func qqLoginErrorMessage(code: Int, data: [String: Any]) -> String {
        switch code {
        case 20271: return "验证码错误，请核对后重试"
        case 20272, 20274: return "该手机号尚未绑定 QQ 音乐账号，请先使用 QQ / 微信扫码登录"
        case 20277, 20278, 20450: return "账号受限或已封禁"
        case 20279: return "登录设备数量已达上限"
        case 104604, 100001: return "操作过于频繁，请稍后再试"
        case 1000, 104400, 104401: return "验证码已过期或参数无效，请重新获取"
        default:
            let tip = (data["errTip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !tip.isEmpty { return tip }
            let msg = (data["errMsg"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return msg.isEmpty ? "登录失败（状态码 \(code)）" : msg
        }
    }

    func sendQQSMSCode(phone: String, countryCode: String = "86") async -> QQSMSResult {
        let norm = Self.normalizePhone(phone, countryCode: countryCode)
        guard norm.phone.count >= 6 else { return .failed("请输入有效的手机号") }
        guard let res = await postQQMusicCGI(
            module: "music.login.LoginServer",
            method: "SendPhoneAuthCode",
            param: ["tmeAppid": "qqmusic", "areaCode": norm.ctcode, "phoneNo": norm.phone],
            commExtra: ["tmeLoginMethod": "3"]
        ) else {
            return .failed("无法直连 QQ 音乐短信接口，请检查网络或改用扫码登录")
        }
        switch res.code {
        case 0:
            return .sent
        case 20276:
            let sec = (res.data["securityURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .captchaRequired(securityURL: sec?.isEmpty == false ? sec : nil)
        case 100001:
            return .failed("发送过于频繁，请稍后再试")
        default:
            return .failed(Self.qqLoginErrorMessage(code: res.code, data: res.data))
        }
    }

    func loginQQByPhone(phone: String, countryCode: String = "86", authCode: String) async -> QQPhoneLoginResult {
        let norm = Self.normalizePhone(phone, countryCode: countryCode)
        let codeStr = authCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard norm.phone.count >= 6 else { return .failed("请输入有效的手机号") }
        guard !codeStr.isEmpty else { return .failed("请输入短信验证码") }
        guard let res = await postQQMusicCGI(
            module: "music.login.LoginServer",
            method: "Login",
            param: ["code": codeStr, "loginMode": 1, "phoneNo": norm.phone],
            commExtra: ["tmeLoginMethod": "3", "tmeLoginType": "0"]
        ) else {
            return .failed("无法直连 QQ 音乐登录接口，请检查网络后重试")
        }
        guard res.code == 0 else {
            return .failed(Self.qqLoginErrorMessage(code: res.code, data: res.data))
        }
        guard let cookie = Self.buildQQCookie(from: res.data, defaultLoginType: 0) else {
            return .failed("登录成功但未收到凭证，请改用 QQ / 微信扫码登录")
        }
        let acc = await fetchQQAccount(cookie: cookie)
        return .authorized(cookie: cookie, nickname: acc?.nickname, avatarURL: acc?.avatarURL)
    }

    func createQQQR(kind: QQQRKind) async -> QQQRSession? {
        switch kind {
        case .qq:
            let t = String(Double.random(in: 0.01...0.99))
            guard let url = URL(string: "https://ssl.ptlogin2.qq.com/ptqrshow?appid=716027609&e=2&l=M&s=3&d=72&v=4&t=\(t)&daid=383&pt_3rd_aid=100497308") else { return nil }
            var req = URLRequest(url: url)
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            req.setValue("https://xui.ptlogin2.qq.com/", forHTTPHeaderField: "Referer")
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  http.statusCode == 200,
                  !data.isEmpty else { return nil }
            var hdrs: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String { hdrs[ks] = vs }
            }
            let cookies = HTTPCookie.cookies(withResponseHeaderFields: hdrs, for: url)
            guard let qrsig = cookies.first(where: { $0.name == "qrsig" })?.value, !qrsig.isEmpty else { return nil }
            return QQQRSession(kind: .qq, identifier: qrsig, imageData: data)

        case .wechat:
            let redirect = Self.urlValueEnc("https://y.qq.com/portal/wx_redirect.html?login_type=2&surl=https://y.qq.com/")
            let href = Self.urlValueEnc("https://y.qq.com/mediastyle/music_v17/src/css/popup_wechat.css#wechat_redirect")
            guard let pageURL = URL(string: "https://open.weixin.qq.com/connect/qrconnect?appid=wx48db31d50e334801&redirect_uri=\(redirect)&response_type=code&scope=snsapi_login&state=STATE&href=\(href)") else { return nil }
            var req = URLRequest(url: pageURL)
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            guard let (htmlData, resp) = try? await session.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let html = String(data: htmlData, encoding: .utf8),
                  let uuidRange = html.range(of: #"uuid=([^"&']+)"#, options: .regularExpression) else { return nil }
            let uuid = String(html[uuidRange]).replacingOccurrences(of: "uuid=", with: "")
            guard !uuid.isEmpty, let imgURL = URL(string: "https://open.weixin.qq.com/connect/qrcode/\(uuid)") else { return nil }
            var imgReq = URLRequest(url: imgURL)
            imgReq.setValue(ua, forHTTPHeaderField: "User-Agent")
            imgReq.setValue("https://open.weixin.qq.com/connect/qrconnect", forHTTPHeaderField: "Referer")
            guard let (imgData, imgResp) = try? await session.data(for: imgReq),
                  (imgResp as? HTTPURLResponse)?.statusCode == 200,
                  !imgData.isEmpty else { return nil }
            return QQQRSession(kind: .wechat, identifier: uuid, imageData: imgData)
        }
    }

    func pollQQQR(session qr: QQQRSession) async -> QQQRPoll {
        switch qr.kind {
        case .qq:
            let token = Self.qqHash33(qr.identifier)
            let nowMs = Int(Date().timeIntervalSince1970 * 1000)
            let urlStr = "https://ssl.ptlogin2.qq.com/ptqrlogin?u1=https%3A%2F%2Fgraph.qq.com%2Foauth2.0%2Flogin_jump&ptqrtoken=\(token)&ptredirect=0&h=1&t=1&g=1&from_ui=1&ptlang=2052&action=0-0-\(nowMs)&js_ver=20102616&js_type=1&pt_uistyle=40&aid=716027609&daid=383&pt_3rd_aid=100497308&has_onekey=1"
            guard let url = URL(string: urlStr) else { return .failed("请求地址无效") }
            var req = URLRequest(url: url)
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            req.setValue("https://xui.ptlogin2.qq.com/", forHTTPHeaderField: "Referer")
            req.setValue("qrsig=\(qr.identifier)", forHTTPHeaderField: "Cookie")
            guard let (data, resp) = try? await self.session.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let text = String(data: data, encoding: .utf8) else {
                return .failed("网络波动，等待重试…")
            }
            let args = Self.extractPTUIArgs(from: text)
            guard let codeStr = args.first, let code = Int(codeStr) else {
                return .failed("二维码状态解析失败")
            }
            switch code {
            case 66: return .waiting
            case 67: return .scanned
            case 65: return .expired
            case 68: return .refused
            case 0:
                guard args.count >= 3 else { return .failed("缺少 QQ 授权跳转参数") }
                let jump = args[2]
                let uin = Self.queryParam(named: "uin", in: jump)
                let sigx = Self.queryParam(named: "ptsigx", in: jump)
                guard let uin, let sigx else { return .failed("无法解析 QQ 授权票据") }
                return await authorizeQQQR(uin: uin, sigx: sigx)
            default:
                return .failed(args.count > 4 ? args[4] : "等待扫码…")
            }

        case .wechat:
            let nowMs = Int(Date().timeIntervalSince1970 * 1000)
            guard let url = URL(string: "https://lp.open.weixin.qq.com/connect/l/qrconnect?uuid=\(Self.urlValueEnc(qr.identifier))&_=\(nowMs)") else {
                return .failed("请求地址无效")
            }
            var req = URLRequest(url: url)
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            req.setValue("https://open.weixin.qq.com/", forHTTPHeaderField: "Referer")
            do {
                let (data, resp) = try await MusicDirectNet.longPollSession.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200,
                      let text = String(data: data, encoding: .utf8) else {
                    return .waiting
                }
                guard let errRange = text.range(of: #"wx_errcode=(\d+)"#, options: .regularExpression) else {
                    return .waiting
                }
                let codeStr = String(text[errRange]).replacingOccurrences(of: "wx_errcode=", with: "")
                guard let code = Int(codeStr) else { return .waiting }
                switch code {
                case 408: return .waiting
                case 404: return .scanned
                case 402: return .expired
                case 403: return .refused
                case 405:
                    guard let codeRange = text.range(of: #"wx_code='([^']+)'"#, options: .regularExpression) else {
                        return .failed("未获取到微信授权 code")
                    }
                    let wxCode = String(text[codeRange])
                        .replacingOccurrences(of: "wx_code='", with: "")
                        .replacingOccurrences(of: "'", with: "")
                    return await authorizeWeChatQR(code: wxCode)
                default:
                    return .waiting
                }
            } catch {
                return .waiting
            }
        }
    }

    func authorizeQQQR(uin: String, sigx: String) async -> QQQRPoll {
        let checkURLStr = "https://ssl.ptlogin2.graph.qq.com/check_sig?uin=\(Self.urlValueEnc(uin))&pttype=1&service=ptqrlogin&nodirect=0&ptsigx=\(Self.urlValueEnc(sigx))&s_url=https%3A%2F%2Fgraph.qq.com%2Foauth2.0%2Flogin_jump&ptlang=2052&ptredirect=100&aid=716027609&daid=383&j_later=0&low_login_hour=0&regmaster=0&pt_login_type=3&pt_aid=0&pt_aaid=16&pt_light=0&pt_3rd_aid=100497308"
        guard let checkURL = URL(string: checkURLStr) else { return .failed("授权地址无效") }
        var checkReq = URLRequest(url: checkURL)
        checkReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        checkReq.setValue("https://xui.ptlogin2.qq.com/", forHTTPHeaderField: "Referer")
        guard let (_, checkResp) = try? await session.data(for: checkReq, delegate: MusicNoRedirectDelegate()),
              let checkHTTP = checkResp as? HTTPURLResponse else {
            return .failed("QQ 授权校验失败，请重试")
        }
        var hdrs: [String: String] = [:]
        for (k, v) in checkHTTP.allHeaderFields {
            if let ks = k as? String, let vs = v as? String { hdrs[ks] = vs }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: hdrs, for: checkURL)
        guard let pSkey = cookies.first(where: { $0.name == "p_skey" })?.value, !pSkey.isEmpty else {
            return .failed("获取 p_skey 失败，请重试或改用桌面网页登录")
        }
        let cookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")

        guard let authURL = URL(string: "https://graph.qq.com/oauth2.0/authorize") else { return .failed("OAuth 地址无效") }
        let formFields: [(String, String)] = [
            ("response_type", "code"),
            ("client_id", "100497308"),
            ("redirect_uri", "https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https://y.qq.com/"),
            ("scope", "get_user_info,get_app_friends"),
            ("state", "state"),
            ("switch", ""),
            ("from_ptlogin", "1"),
            ("src", "1"),
            ("update_auth", "1"),
            ("openapi", "1010_1030"),
            ("g_tk", "\(Self.qqHash33(pSkey, seed: 5381))"),
            ("auth_time", "\(Int(Date().timeIntervalSince1970 * 1000))"),
            ("ui", UUID().uuidString)
        ]
        let formBody = formFields.map { "\($0.0)=\(Self.urlValueEnc($0.1))" }.joined(separator: "&")
        var authReq = URLRequest(url: authURL)
        authReq.httpMethod = "POST"
        authReq.httpBody = Data(formBody.utf8)
        authReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        authReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        authReq.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        guard let (_, authResp) = try? await session.data(for: authReq, delegate: MusicNoRedirectDelegate()),
              let authHTTP = authResp as? HTTPURLResponse,
              let loc = authHTTP.value(forHTTPHeaderField: "Location"),
              let code = Self.queryParam(named: "code", in: loc) else {
            return .failed("QQ 授权未返回 code，请重试或改用桌面网页登录")
        }

        guard let res = await postQQMusicCGI(
            module: "QQConnectLogin.LoginServer",
            method: "QQLogin",
            param: ["code": code],
            commExtra: ["tmeLoginType": "2"]
        ) else {
            return .failed("换取 QQ 音乐凭证失败，请重试")
        }
        guard res.code == 0 else {
            return .failed(Self.qqLoginErrorMessage(code: res.code, data: res.data))
        }
        guard let cookie = Self.buildQQCookie(from: res.data, defaultLoginType: 2) else {
            return .failed("未收到 QQ 音乐凭证")
        }
        let acc = await fetchQQAccount(cookie: cookie)
        return .authorized(cookie: cookie, nickname: acc?.nickname, avatarURL: acc?.avatarURL)
    }

    func authorizeWeChatQR(code: String) async -> QQQRPoll {
        guard let res = await postQQMusicCGI(
            module: "music.login.LoginServer",
            method: "Login",
            param: ["code": code, "strAppid": "wx48db31d50e334801"],
            commExtra: ["tmeLoginType": "1"]
        ) else {
            return .failed("换取微信登录凭证失败，请重试")
        }
        guard res.code == 0 else {
            return .failed(Self.qqLoginErrorMessage(code: res.code, data: res.data))
        }
        guard let cookie = Self.buildQQCookie(from: res.data, defaultLoginType: 1) else {
            return .failed("未收到 QQ 音乐凭证")
        }
        let acc = await fetchQQAccount(cookie: cookie)
        return .authorized(cookie: cookie, nickname: acc?.nickname, avatarURL: acc?.avatarURL)
    }

    func fetchQQAccount(cookie: String) async -> (nickname: String, avatarURL: String)? {
        let parsed = Self.parseQQCookie(cookie)
        if let res = await postQQMusicCGI(
            module: "music.UserInfo.userInfoServer",
            method: "GetLoginUserInfo",
            param: [:],
            cookie: cookie
        ), res.code == 0 {
            let info = (res.data["userInfo"] as? [String: Any]) ?? res.data
            let nick = ((info["nick"] as? String) ?? (info["nickname"] as? String) ?? (res.data["nick"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let head = (info["headurl"] as? String) ?? (info["headpic"] as? String) ?? (res.data["headurl"] as? String) ?? ""
            if !nick.isEmpty {
                return (nick, Self.httpsURL(head))
            }
        }
        if !parsed.uin.isEmpty {
            return ("QQ音乐 \(parsed.uin)", "")
        }
        return nil
    }

    func refreshQQCookie(_ cookie: String) async -> String? {
        var map: [String: String] = [:]
        for seg in cookie.components(separatedBy: ";") {
            let t = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = t.firstIndex(of: "=") else { continue }
            let k = String(t[..<eq]).trimmingCharacters(in: .whitespaces)
            let v = String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !k.isEmpty, !v.isEmpty { map[k] = v }
        }
        let parsed = Self.parseQQCookie(cookie)
        let rk = map["refresh_key"] ?? ""
        let rt = map["refresh_token"] ?? ""
        let openid = map["openid"] ?? ""
        guard !parsed.uin.isEmpty, !parsed.musickey.isEmpty, (!rk.isEmpty || !rt.isEmpty) else { return nil }
        let param: [String: Any] = [
            "openid": openid,
            "refresh_token": rt,
            "str_musicid": parsed.uin,
            "musicid": Int(parsed.uin) ?? 0,
            "musickey": parsed.musickey,
            "unionid": map["unionid"] ?? "",
            "refresh_key": rk,
            "loginMode": 2
        ]
        guard let res = await postQQMusicCGI(
            module: "music.login.LoginServer",
            method: "Login",
            param: param,
            commExtra: ["tmeLoginType": "\(parsed.loginType)"],
            cookie: cookie
        ), res.code == 0,
           let refreshed = Self.buildQQCookie(from: res.data, defaultLoginType: parsed.loginType) else {
            return nil
        }
        await MainActor.run {
            let store = MusicStore.shared
            if let pref = store.sourcePrefs.first(where: { $0.kind == .qq }) {
                store.setSourceAccount(pref.id, cookie: refreshed, nickname: pref.accountNickname, avatarURL: pref.accountAvatarURL)
            }
        }
        return refreshed
    }

    func resolveQQStream(
        songMid: String,
        cookie: String,
        allowRefresh: Bool = true,
        preferredQuality: MusicAudioQuality = .hires
    ) async -> ResolvedAudio? {
        let parsed = Self.parseQQCookie(cookie)
        guard !parsed.uin.isEmpty, !parsed.musickey.isEmpty, !songMid.isEmpty else { return nil }
        let specs: [(prefix: String, ext: String, label: String)] = switch preferredQuality {
        case .hires, .lossless:
            [("F000", ".flac", "FLAC 无损"), ("M800", ".mp3", "MP3 320k"), ("M500", ".mp3", "MP3 128k"), ("C400", ".m4a", "AAC 96k")]
        case .exhigh:
            [("M800", ".mp3", "MP3 320k"), ("M500", ".mp3", "MP3 128k"), ("C400", ".m4a", "AAC 96k")]
        case .standard:
            [("M500", ".mp3", "MP3 128k"), ("C400", ".m4a", "AAC 96k")]
        }
        for spec in specs {
            let filename = "\(spec.prefix)\(songMid)\(songMid)\(spec.ext)"
            guard let res = await postQQMusicCGI(
                module: "music.vkey.GetVkey",
                method: "UrlGetVkey",
                param: [
                    "uin": parsed.uin,
                    "filename": [filename],
                    "guid": Self.stableMusicDeviceId(),
                    "songmid": [songMid],
                    "songtype": [0],
                    "ctx": 0
                ],
                cookie: cookie
            ) else { continue }
            if allowRefresh, [1000, 104400, 104401].contains(res.code) {
                if let refreshed = await refreshQQCookie(cookie) {
                    return await resolveQQStream(songMid: songMid, cookie: refreshed, allowRefresh: false, preferredQuality: preferredQuality)
                }
                return nil
            }
            guard res.code == 0,
                  let infoList = res.data["midurlinfo"] as? [[String: Any]],
                  let first = infoList.first,
                  let purl = first["purl"] as? String, !purl.isEmpty else { continue }
            let sipList = (res.data["sip"] as? [String])?.filter { !$0.isEmpty } ?? []
            let hostBase = Self.httpsURL(sipList.first ?? "https://ws.stream.qqmusic.qq.com/")
            let fullStr = purl.hasPrefix("http") ? Self.httpsURL(purl) : (hostBase.hasSuffix("/") ? "\(hostBase)\(purl)" : "\(hostBase)/\(purl)")
            guard let streamURL = URL(string: fullStr) else { continue }
            return ResolvedAudio(
                url: streamURL,
                headers: ["Referer": "https://y.qq.com/"],
                qualityLabel: spec.label,
                entitlement: .full,
                actualSource: .qq,
                isCached: false
            )
        }
        return nil
    }

    // MARK: - Qishui Music (汽水音乐 / Soda Music — Serverless Direct Charts, Search, Playback, Lyrics & Douyin QR)

    final class QishuiQRSession: @unchecked Sendable {
        let token: String
        let imageData: Data?
        let qrText: String
        let deviceId: String
        let installId: String
        let msToken: String
        let verifyPortraitId: String
        let isFrontier: Bool
        private let lock = NSLock()
        private var cookieJar: [String: String]
        private var cooldownUntil: Date = .distantPast
        private var lastResult: QishuiQRPoll?

        var initialCookie: String { currentCookieHeader() }

        init(
            token: String,
            imageData: Data?,
            qrText: String,
            initialCookie: String,
            deviceId: String = MusicProviderHub.qishuiDeviceProfile().deviceId,
            installId: String = MusicProviderHub.qishuiDeviceProfile().installId,
            msToken: String = MusicProviderHub.randomQishuiMsToken(),
            verifyPortraitId: String = "\(UUID().uuidString.lowercased()).login",
            isFrontier: Bool = false
        ) {
            self.token = token
            self.imageData = imageData
            self.qrText = qrText
            self.deviceId = deviceId
            self.installId = installId
            self.msToken = msToken
            self.verifyPortraitId = verifyPortraitId
            self.isFrontier = isFrontier
            self.cookieJar = MusicProviderHub.parseCookiePairs(initialCookie)
        }

        func mergeCookies(_ pairs: [String: String]) {
            guard !pairs.isEmpty else { return }
            lock.lock()
            for (k, v) in pairs where !k.isEmpty && !v.isEmpty {
                cookieJar[k] = v
            }
            lock.unlock()
        }

        func snapshotCookies() -> [String: String] {
            lock.lock()
            defer { lock.unlock() }
            return cookieJar
        }

        func currentCookieHeader() -> String {
            lock.lock()
            defer { lock.unlock() }
            return cookieJar
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: "; ")
        }

        func csrfToken() -> String? {
            lock.lock()
            defer { lock.unlock() }
            return cookieJar["passport_csrf_token"]
        }

        func activeCooldownResult(now: Date = Date()) -> QishuiQRPoll? {
            lock.lock()
            defer { lock.unlock() }
            guard now < cooldownUntil else { return nil }
            return lastResult ?? .waiting
        }

        func markCooldown(seconds: TimeInterval, fallback: QishuiQRPoll = .waiting, now: Date = Date()) -> QishuiQRPoll {
            lock.lock()
            defer { lock.unlock() }
            cooldownUntil = now.addingTimeInterval(seconds)
            if lastResult == nil { lastResult = fallback }
            return lastResult ?? fallback
        }

        func recordResult(_ result: QishuiQRPoll) {
            lock.lock()
            lastResult = result
            lock.unlock()
        }
    }

    enum QishuiQRPoll {
        case waiting
        case scanned
        case expired
        case refused
        case authorized(cookie: String, nickname: String?, avatarURL: String?)
        case needWebFallback(String)
        case failed(String)
    }

    enum QishuiQRParsedEvent: Equatable {
        case waiting
        case scanned
        case expired
        case refused
        case rateLimited
        case secondVerifyRequired(String)
        case confirmed(extraCookies: [String: String], redirectURL: String)
        case failed(String)
    }

    private static let qishuiPassportUA = "LunaPC/3.0.0(290101097)"
    private static let qishuiPassportAPIBase = "https://api.qishui.com"
    private static let qishuiLoginCookieNames: Set<String> = ["sessionid", "sessionid_ss", "sid_guard", "sid_tt"]

    static func qishuiDeviceProfile() -> (deviceId: String, installId: String) {
        let defaults = UserDefaults.standard
        let didKey = "stv.music.qishui.qr.deviceId"
        let iidKey = "stv.music.qishui.qr.installId"
        let existingDid = defaults.string(forKey: didKey) ?? ""
        let existingIid = defaults.string(forKey: iidKey) ?? ""
        if existingDid.count == 16, existingDid.allSatisfy(\.isNumber), !existingDid.hasPrefix("0"),
           existingIid.count == 15, existingIid.allSatisfy(\.isNumber), !existingIid.hasPrefix("0") {
            return (existingDid, existingIid)
        }
        func randomDigits(_ count: Int) -> String {
            var chars: [Character] = [Character(String(Int.random(in: 1...8)))]
            for _ in 1..<count {
                chars.append(Character(String(Int.random(in: 0...9))))
            }
            return String(chars)
        }
        let did = randomDigits(16)
        let iid = randomDigits(15)
        defaults.set(did, forKey: didKey)
        defaults.set(iid, forKey: iidKey)
        return (did, iid)
    }

    static func randomQishuiMsToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 88)
        for i in 0..<bytes.count { bytes[i] = UInt8.random(in: 0...255) }
        let b64 = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return b64 + "=="
    }

    static func randomQishuiTraceId() -> String {
        let hex = Array("0123456789abcdef")
        return String((0..<8).map { _ in hex[Int.random(in: 0..<hex.count)] })
    }

    static func qishuiEncodeOrderedQuery(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(urlValueEnc($0.0))=\(urlValueEnc($0.1))" }.joined(separator: "&")
    }

    static func qishuiPassportCommonParams(
        deviceId: String,
        installId: String,
        msToken: String,
        bizTraceId: String
    ) -> [(String, String)] {
        [
            ("passport_jssdk_version", "2.4.13"),
            ("passport_jssdk_type", "normal"),
            ("is_from_ttaccountsdk", "1"),
            ("aid", "386088"),
            ("language", "zh"),
            ("account_sdk_source", "web"),
            ("p_js_v", "2.4.13"),
            ("p_js_t", "pro"),
            ("p_zt", "3.3.5"),
            ("p_ver", "1.0.29"),
            ("request_host", "app://resources"),
            ("p_bd", "1.0.0.41"),
            ("is_new_login", "1"),
            ("is_from_iesaccountsaas", "1"),
            ("device_platform", "PC"),
            ("version_code", "3.5.2"),
            ("account_sdk_source_info", "00"),
            ("biz_trace_id", bizTraceId),
            ("device_id", deviceId),
            ("install_id", installId),
            ("did", deviceId),
            ("iid", installId),
            ("msToken", msToken)
        ]
    }

    static func decodeQishuiQRImageData(_ raw: String?) -> Data? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if let comma = s.range(of: "base64,") {
            s = String(s[comma.upperBound...])
        }
        s = s.replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
        let rem = s.count % 4
        if rem != 0 { s += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: s, options: .ignoreUnknownCharacters)
    }

    static func hasQishuiLoginCookie(_ jar: [String: String]) -> Bool {
        for name in qishuiLoginCookieNames {
            if let v = jar[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                return true
            }
        }
        return false
    }

    static func parseQishuiQRPollPayload(root: [String: Any]) -> QishuiQRParsedEvent {
        guard let d = root["data"] as? [String: Any] else {
            return .failed("汽水登录接口返回无效数据")
        }
        let errCode: Int = {
            if let n = d["error_code"] as? Int { return n }
            if let n = d["error_code"] as? NSNumber { return n.intValue }
            if let s = d["error_code"] as? String, let n = Int(s) { return n }
            return 0
        }()
        let rawStatus: String = {
            if let s = d["status"] as? String { return s }
            if let n = d["status"] as? Int { return "\(n)" }
            if let n = d["status"] as? NSNumber { return "\(n.intValue)" }
            return ""
        }()
        let st = rawStatus.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let desc = (d["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let confirmed = ["3", "confirmed", "success"].contains(st)
            || (d["logged_in"] as? Bool) == true
            || (d["session_cookie"] as? String)?.isEmpty == false
            || (root["session_cookie"] as? String)?.isEmpty == false

        if errCode == 2046 {
            return .secondVerifyRequired(desc)
        }
        if errCode == 2 || ["expired", "expire", "timeout", "5"].contains(st) {
            return .expired
        }
        if errCode == 7 && !confirmed {
            return .rateLimited
        }
        if errCode != 0 && !confirmed && !desc.contains("访问太频繁") && !desc.contains("操作频繁") {
            return .failed(desc.isEmpty ? "汽水扫码失败（\(errCode)）" : desc)
        }
        if confirmed {
            var extra: [String: String] = [:]
            for raw in [d["session_cookie"] as? String, d["cookie"] as? String, root["session_cookie"] as? String] {
                if let raw, !raw.isEmpty {
                    for (k, v) in parseCookiePairs(raw) { extra[k] = v }
                }
            }
            for key in ["sessionid", "session_id", "sessionid_ss"] {
                if let v = d[key] as? String, !v.isEmpty {
                    extra[key == "session_id" ? "sessionid" : key] = v
                }
            }
            if let auth = d["auth"] as? [String: Any] {
                for key in ["sessionid", "session_id"] {
                    if let v = auth[key] as? String, !v.isEmpty {
                        extra["sessionid"] = v
                    }
                }
            }
            let redir = ((d["redirect_url"] as? String) ?? (d["redirectUrl"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .confirmed(extraCookies: extra, redirectURL: redir)
        }
        if ["refused", "canceled", "cancelled"].contains(st) {
            return .refused
        }
        if ["1", "2", "scanned"].contains(st) {
            return .scanned
        }
        return .waiting
    }


    static func qishuiCoverURL(from coverObj: Any?) -> String {
        guard let dict = coverObj as? [String: Any] else {
            return httpsURL(coverObj as? String ?? "")
        }
        let uri = (dict["uri"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let urls = dict["urls"] as? [String], let first = urls.first, !first.isEmpty, !uri.isEmpty {
            let base = httpsURL(first + uri)
            return base.contains("~") ? base : "\(base)~c5_500x500.jpeg"
        }
        return httpsURL((dict["url"] as? String) ?? "")
    }

    static func parseQishuiTrack(_ trackDict: [String: Any]) -> MusicTrack? {
        let tid = trackDict["id"].map { String(describing: $0) } ?? ""
        let name = (trackDict["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tid.isEmpty, !name.isEmpty else { return nil }
        let artistsArr = trackDict["artists"] as? [[String: Any]] ?? []
        let artists = artistsArr.compactMap { a -> String? in
            if let n = a["name"] as? String, !n.isEmpty { return n }
            return (a["user_info"] as? [String: Any])?["nickname"] as? String
        }.joined(separator: " / ")
        let albumObj = trackDict["album"] as? [String: Any]
        let albumName = albumObj?["name"] as? String ?? ""
        let cover = qishuiCoverURL(from: albumObj?["url_cover"] ?? trackDict["url_cover"])
        let rawDur = (trackDict["duration"] as? Double) ?? Double(trackDict["duration"] as? Int ?? 210_000)
        let durSec = rawDur > 1000 ? rawDur / 1000.0 : rawDur
        let qBadge: String = {
            if let brs = trackDict["bit_rates"] as? [[String: Any]], !brs.isEmpty {
                if brs.contains(where: { (($0["quality"] as? String) ?? "").lowercased().contains("lossless") }) {
                    return "FLAC 无损"
                }
                let maxBr = brs.compactMap { ($0["br"] as? Int) ?? Int($0["br"] as? Double ?? 0) }.max() ?? 0
                let kbps = maxBr > 2000 ? maxBr / 1000 : maxBr
                if kbps >= 290 { return "AAC 320k" }
                if kbps >= 200 { return "AAC 256k" }
                if kbps >= 100 { return "AAC 128k" }
                if kbps > 0 { return "AAC \(kbps)k" }
            }
            return "AAC 256k"
        }()
        return MusicTrack(
            id: "qishui:\(tid)",
            source: .qishui,
            sourceId: tid,
            title: name,
            artist: artists.isEmpty ? "汽水音乐人" : artists,
            album: albumName,
            coverURL: cover,
            durationSec: max(20, durSec),
            qualityLabel: qBadge,
            entitlement: .full,
            streamURL: nil,
            streamHeaders: nil,
            pluginId: nil,
            extraHash: nil
        )
    }

    func fetchQishuiCharts() async -> [MusicChart] {
        guard let mixURL = URL(string: "https://beta-luna.douyin.com/luna/discover/mix") else { return [] }
        var req = URLRequest(url: mixURL)
        req.httpMethod = "POST"
        req.httpBody = Data("{\"count\":10}".utf8)
        req.setValue("Luna/19.1.0 Android", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let blocks = root["inner_block"] as? [[String: Any]] else { return [] }
        var playlistSpecs: [(id: String, title: String, cover: String)] = []
        for b in blocks {
            guard let resources = b["resources"] as? [[String: Any]] else { continue }
            for r in resources {
                guard let pl = (r["entity"] as? [String: Any])?["playlist"] as? [String: Any],
                      let pid = pl["id"].map({ String(describing: $0) }), !pid.isEmpty else { continue }
                let title = (pl["title"] as? String ?? b["title"] as? String ?? "汽水精选").trimmingCharacters(in: .whitespacesAndNewlines)
                let cover = Self.qishuiCoverURL(from: pl["url_cover"])
                if !playlistSpecs.contains(where: { $0.id == pid }) {
                    playlistSpecs.append((pid, title, cover))
                }
                if playlistSpecs.count >= 4 { break }
            }
            if playlistSpecs.count >= 4 { break }
        }
        guard !playlistSpecs.isEmpty else { return [] }
        let charts: [MusicChart] = await withTaskGroup(of: (Int, MusicChart?).self) { group in
            for (idx, sp) in playlistSpecs.enumerated() {
                group.addTask {
                    let chart = await self.fetchQishuiPlaylistChart(id: sp.id, title: sp.title, fallbackCover: sp.cover)
                    return (idx, chart)
                }
            }
            var pairs: [(Int, MusicChart)] = []
            for await (i, c) in group { if let c { pairs.append((i, c)) } }
            return pairs.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let allTracks = charts.flatMap(\.tracks)
        if !allTracks.isEmpty { cachedQishuiDiscoverTracks = allTracks }
        return charts
    }

    func fetchQishuiPlaylistChart(id: String, title: String, fallbackCover: String) async -> MusicChart? {
        guard let url = URL(string: "https://beta-luna.douyin.com/luna/playlist/detail") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["playlist_id": id, "count": 25])
        req.setValue("Luna/19.1.0 Android", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let mres = root["media_resources"] as? [[String: Any]] else { return nil }
        let tracks: [MusicTrack] = mres.compactMap { item in
            let ent = item["entity"] as? [String: Any]
            let tr = ((ent?["track_wrapper"] as? [String: Any])?["track"] as? [String: Any])
                ?? (ent?["track"] as? [String: Any])
                ?? (item["track"] as? [String: Any])
            return tr.flatMap(Self.parseQishuiTrack)
        }
        guard !tracks.isEmpty else { return nil }
        var covers = tracks.prefix(3).map(\.coverURL).filter { !$0.isEmpty }
        if covers.isEmpty, !fallbackCover.isEmpty { covers = [fallbackCover] }
        return MusicChart(
            id: "qishui:\(id)",
            source: .qishui,
            name: title,
            updateFrequency: "汽水发现推荐",
            updatedLabel: "今日精选 · 汽水音乐",
            coverURLs: covers,
            previewTracks: Array(tracks.prefix(3)),
            tracks: tracks
        )
    }

    func searchQishui(query: String, cookie: String?) async -> [MusicTrack] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        if let cookie, !cookie.isEmpty {
            let dev = Self.stableMusicDeviceId().filter(\.isNumber)
            let devId = dev.count >= 16 ? String(dev.prefix(16)) : "7392817263541209"
            let params: [String: String] = [
                "aid": "386088", "app_name": "luna_pc", "region": "cn", "geo_region": "cn", "os_region": "cn",
                "device_id": devId, "iid": devId, "version_name": "3.0.0", "version_code": "30000000",
                "channel": "official", "build_mode": "master", "ac": "wifi", "tz_name": "Asia/Shanghai",
                "device_platform": "windows", "device_type": "Windows", "os_version": "Windows 11",
                "fp": devId, "q": q, "cursor": "0", "search_method": "input"
            ]
            if let url = URL(string: "https://api.qishui.com/luna/pc/search/track?\(Self.kugouQueryString(params))") {
                var req = URLRequest(url: url)
                req.setValue("LunaPC/3.0.0(290101097)", forHTTPHeaderField: "User-Agent")
                req.setValue(cookie, forHTTPHeaderField: "Cookie")
                if let (data, resp) = try? await session.data(for: req),
                   (resp as? HTTPURLResponse)?.statusCode == 200,
                   let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    var found: [MusicTrack] = []
                    let groups = (root["result_groups"] as? [[String: Any]]) ?? []
                    for g in groups {
                        for item in (g["data"] as? [[String: Any]] ?? []) {
                            let tr = (item["entity"] as? [String: Any])?["track"] as? [String: Any]
                                ?? ((item["entity"] as? [String: Any])?["track_wrapper"] as? [String: Any])?["track"] as? [String: Any]
                                ?? (item["track"] as? [String: Any])
                            if let parsed = tr.flatMap(Self.parseQishuiTrack) { found.append(parsed) }
                        }
                    }
                    if !found.isEmpty { return found }
                }
            }
        }
        let lower = q.lowercased()
        return cachedQishuiDiscoverTracks.filter {
            $0.title.lowercased().contains(lower) || $0.artist.lowercased().contains(lower) || $0.album.lowercased().contains(lower)
        }
    }

    struct QishuiSEOResult {
        let audioURL: String?
        let qualityLabel: String
        let isPreview: Bool
        let streamDurationSec: Double
        let fullDurationSec: Double
        let lyric: String?
    }

    static func parseQishuiVideoModel(
        _ vm: [String: Any],
        previewVid: String?,
        fullDurationSec: Double,
        preferredQuality: MusicAudioQuality
    ) -> (url: String, qualityLabel: String, isPreview: Bool, streamDurationSec: Double)? {
        guard let vlist = vm["video_list"] as? [[String: Any]], !vlist.isEmpty else { return nil }
        struct Candidate {
            let url: String
            let qualityKey: String
            let codec: String
            let vtype: String
            let kbps: Int
            let sampleRate: Int
        }
        var candidates: [Candidate] = []
        for item in vlist {
            let u = (item["main_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? (item["backup_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let u, !u.isEmpty else { continue }
            let meta = item["video_meta"] as? [String: Any]
            let qKey = ((meta?["quality"] as? String) ?? (item["quality"] as? String) ?? "").lowercased()
            let codec = ((meta?["codec_type"] as? String) ?? "aac").uppercased()
            let vtype = ((meta?["vtype"] as? String) ?? "m4a").uppercased()
            let rawBr = (meta?["real_bitrate"] as? Int)
                ?? (meta?["bitrate"] as? Int)
                ?? Int(meta?["real_bitrate"] as? Double ?? meta?["bitrate"] as? Double ?? 0)
            let kbps = rawBr > 2000 ? Int(round(Double(rawBr) / 1000.0)) : rawBr
            let srStr = (meta?["audio_sample_rate"] as? String) ?? ""
            let sr = Int(srStr) ?? (meta?["audio_sample_rate"] as? Int) ?? 44_100
            candidates.append(Candidate(url: u, qualityKey: qKey, codec: codec, vtype: vtype, kbps: kbps, sampleRate: sr))
        }
        guard !candidates.isEmpty else { return nil }

        func pickBest(_ order: [String]) -> Candidate? {
            for key in order {
                if let hit = candidates.first(where: { $0.qualityKey == key }) { return hit }
            }
            return nil
        }

        let chosen: Candidate = {
            switch preferredQuality {
            case .hires, .lossless:
                return pickBest(["spatial", "lossless", "highest", "higher", "medium"])
                    ?? candidates.max(by: { $0.kbps < $1.kbps })!
            case .exhigh:
                return pickBest(["highest", "higher", "medium"])
                    ?? candidates.max(by: { $0.kbps < $1.kbps })!
            case .standard:
                return pickBest(["higher", "medium", "highest"])
                    ?? candidates.min(by: { $0.kbps < $1.kbps })!
            }
        }()

        let vmVid = (vm["video_id"] as? String) ?? ""
        let vmDur = (vm["video_duration"] as? Double) ?? Double(vm["video_duration"] as? Int ?? 0)
        let isPreview = (!(previewVid ?? "").isEmpty && previewVid == vmVid)
            || (fullDurationSec > 60 && vmDur > 1 && vmDur <= 65 && vmDur < fullDurationSec * 0.65)

        let srLabel = chosen.sampleRate >= 48_000
            ? (chosen.sampleRate % 1000 == 0 ? " · \(chosen.sampleRate / 1000)kHz" : String(format: " · %.1fkHz", Double(chosen.sampleRate) / 1000.0))
            : ""
        let baseLabel: String
        if chosen.qualityKey.contains("lossless") || chosen.vtype == "FLAC" || chosen.codec == "FLAC" || chosen.kbps >= 700 {
            baseLabel = chosen.kbps > 0 ? "FLAC 无损 · \(chosen.kbps)k\(srLabel)" : "FLAC 无损\(srLabel)"
        } else {
            let codecName = chosen.codec.isEmpty ? chosen.vtype : chosen.codec
            let brText = chosen.kbps > 0 ? "\(chosen.kbps)k" : (chosen.qualityKey == "highest" ? "256k" : chosen.qualityKey == "higher" ? "128k" : "64k")
            baseLabel = "\(codecName) \(brText)\(srLabel)"
        }
        let finalLabel = isPreview
            ? "\(baseLabel) · \(max(15, Int(round(vmDur > 1 ? vmDur : 30))))s试听"
            : baseLabel
        return (chosen.url, finalLabel, isPreview, vmDur)
    }

    func fetchQishuiSEOTrack(
        trackId: String,
        cookie: String?,
        preferredQuality: MusicAudioQuality = .hires,
        expectedDurationSec: Double = 0
    ) async -> QishuiSEOResult? {
        guard let url = URL(string: "https://beta-luna.douyin.com/luna/h5/seo_track?track_id=\(Self.urlValueEnc(trackId))&device_platform=web") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        if let cookie, !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let lyric = (root["lyric"] as? [String: Any])?["content"] as? String
        let trackObj = ((root["seo_track"] as? [String: Any])?["track"] as? [String: Any])
            ?? (root["track"] as? [String: Any])
        let rawFullDur = (trackObj?["duration"] as? Double) ?? Double(trackObj?["duration"] as? Int ?? 0)
        let fullDur = rawFullDur > 1000 ? rawFullDur / 1000.0 : max(rawFullDur, expectedDurationSec)
        let previewVid = ((trackObj?["preview"] as? [String: Any])?["vid"] as? String)
            ?? ((trackObj?["audition_info"] as? [String: Any])?["vid"] as? String)

        if let vmStr = (root["track_player"] as? [String: Any])?["video_model"] as? String,
           let vm = (try? JSONSerialization.jsonObject(with: Data(vmStr.utf8))) as? [String: Any],
           let picked = Self.parseQishuiVideoModel(vm, previewVid: previewVid, fullDurationSec: fullDur, preferredQuality: preferredQuality) {
            return QishuiSEOResult(
                audioURL: picked.url,
                qualityLabel: picked.qualityLabel,
                isPreview: picked.isPreview,
                streamDurationSec: picked.streamDurationSec,
                fullDurationSec: fullDur,
                lyric: lyric
            )
        }
        return QishuiSEOResult(audioURL: nil, qualityLabel: "AAC", isPreview: false, streamDurationSec: 0, fullDurationSec: fullDur, lyric: lyric)
    }

    func resolveQishuiStream(
        trackId: String,
        cookie: String?,
        preferredQuality: MusicAudioQuality = .hires,
        expectedDurationSec: Double = 0
    ) async -> ResolvedAudio? {
        guard !trackId.isEmpty else { return nil }
        if let seo = await fetchQishuiSEOTrack(
            trackId: trackId,
            cookie: cookie,
            preferredQuality: preferredQuality,
            expectedDurationSec: expectedDurationSec
        ),
           let rawUrl = seo.audioURL, !rawUrl.isEmpty,
           let streamURL = URL(string: Self.httpsURL(rawUrl)) {
            return ResolvedAudio(
                url: streamURL,
                headers: [:],
                qualityLabel: seo.qualityLabel,
                entitlement: seo.isPreview ? .preview : .full,
                actualSource: .qishui,
                isCached: false
            )
        }
        return nil
    }

    private static func extractResponseCookies(http: HTTPURLResponse, url: URL) -> [String: String] {
        var hdrs: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            if let ks = k as? String, let vs = v as? String { hdrs[ks] = vs }
        }
        var out: [String: String] = [:]
        for c in HTTPCookie.cookies(withResponseHeaderFields: hdrs, for: url) where !c.value.isEmpty {
            out[c.name] = c.value
        }
        return out
    }

    func createQishuiQR() async -> QishuiQRSession? {
        let profile = Self.qishuiDeviceProfile()
        let msToken = Self.randomQishuiMsToken()
        let verifyPortraitId = "\(UUID().uuidString.lowercased()).login"
        let traceId = Self.randomQishuiTraceId()
        var params = Self.qishuiPassportCommonParams(
            deviceId: profile.deviceId,
            installId: profile.installId,
            msToken: msToken,
            bizTraceId: traceId
        )
        params.append(contentsOf: [
            ("next", Self.qishuiPassportAPIBase),
            ("need_logo", "false"),
            ("need_short_url", "false"),
            ("is_new_login", "1")
        ])
        guard let url = URL(string: "\(Self.qishuiPassportAPIBase)/passport/web/get_qrcode/?\(Self.qishuiEncodeOrderedQuery(params))") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.setValue(Self.qishuiPassportUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/javascript", forHTTPHeaderField: "Accept")
        req.setValue(verifyPortraitId, forHTTPHeaderField: "x-tt-passport-verify-portrait")
        req.setValue(traceId, forHTTPHeaderField: "x-tt-passport-trace-id")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let token = (d["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            return nil
        }
        let errCode = (d["error_code"] as? Int) ?? (d["error_code"] as? NSNumber)?.intValue ?? 0
        guard errCode == 0 else { return nil }
        // Keep the server's `qrcode_index_url` and PNG verbatim: rewriting it to `light/invoke/scan_login`
        // only triggers `scanned` and never transitions to `confirmed` on mobile confirmation.
        let qrIdxUrl = ((d["qrcode_index_url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let imageData = Self.decodeQishuiQRImageData(d["qrcode"] as? String)
        guard imageData != nil || !qrIdxUrl.isEmpty else { return nil }
        let isFrontier = (d["is_frontier"] as? Bool) ?? false
        let initCookies = Self.extractResponseCookies(http: http, url: url)
        let initCk = initCookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        return QishuiQRSession(
            token: token,
            imageData: imageData,
            qrText: qrIdxUrl,
            initialCookie: initCk,
            deviceId: profile.deviceId,
            installId: profile.installId,
            msToken: msToken,
            verifyPortraitId: verifyPortraitId,
            isFrontier: isFrontier
        )
    }

    static func parseCookiePairs(_ raw: String) -> [String: String] {
        var map: [String: String] = [:]
        let skipAttrs: Set<String> = ["path", "domain", "expires", "max-age", "samesite", "secure", "httponly"]
        for part in raw.components(separatedBy: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let v = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !k.isEmpty, !v.isEmpty, !skipAttrs.contains(k.lowercased()) { map[k] = v }
        }
        return map
    }

    func followQishuiRedirectsCollectingCookies(startURL: String, initialJar: [String: String]) async -> [String: String] {
        var jar = initialJar
        let cfg = MusicDirectNet.makeConfiguration(timeout: 15, resourceTimeout: 20)
        let noRedir = URLSession(configuration: cfg, delegate: MusicNoRedirectDelegate(), delegateQueue: nil)
        defer { noRedir.finishTasksAndInvalidate() }
        var current = startURL.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<8 {
            guard !current.isEmpty, let url = URL(string: current) else { break }
            var req = URLRequest(url: url)
            req.setValue(Self.qishuiPassportUA, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json, text/javascript", forHTTPHeaderField: "Accept")
            let ckHeader = jar.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            if !ckHeader.isEmpty { req.setValue(ckHeader, forHTTPHeaderField: "Cookie") }
            guard let (_, resp) = try? await noRedir.data(for: req),
                  let http = resp as? HTTPURLResponse else { break }
            for (k, v) in Self.extractResponseCookies(http: http, url: url) {
                jar[k] = v
            }
            if (300..<400).contains(http.statusCode),
               let loc = http.value(forHTTPHeaderField: "Location"),
               let nextURL = URL(string: loc, relativeTo: url)?.absoluteString {
                current = nextURL
            } else {
                break
            }
        }
        return jar
    }

    func pollQishuiQR(session qr: QishuiQRSession) async -> QishuiQRPoll {
        if let cooled = qr.activeCooldownResult() {
            return cooled
        }
        let traceId = Self.randomQishuiTraceId()
        let qp = Self.qishuiPassportCommonParams(
            deviceId: qr.deviceId,
            installId: qr.installId,
            msToken: qr.msToken,
            bizTraceId: traceId
        )
        guard let postURL = URL(string: "\(Self.qishuiPassportAPIBase)/passport/web/check_qrconnect/?\(Self.qishuiEncodeOrderedQuery(qp))") else {
            return .failed("请求地址无效")
        }
        let bodyPairs: [(String, String)] = [
            ("need_logo", "false"),
            ("need_short_url", "false"),
            ("is_frontier", qr.isFrontier ? "true" : "false"),
            ("token", qr.token),
            ("is_new_login", "1"),
            ("next", Self.qishuiPassportAPIBase)
        ]
        let bodyStr = Self.qishuiEncodeOrderedQuery(bodyPairs)
        let cookieHeader = qr.currentCookieHeader()
        var req = URLRequest(url: postURL)
        req.httpMethod = "POST"
        req.httpBody = Data(bodyStr.utf8)
        req.setValue(Self.qishuiPassportUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/javascript", forHTTPHeaderField: "Accept")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.md5Hex(bodyStr).uppercased(), forHTTPHeaderField: "x-ss-stub")
        req.setValue(qr.verifyPortraitId, forHTTPHeaderField: "x-tt-passport-verify-portrait")
        req.setValue(traceId, forHTTPHeaderField: "x-tt-passport-trace-id")
        if let csrf = qr.csrfToken(), !csrf.isEmpty {
            req.setValue(csrf, forHTTPHeaderField: "x-tt-passport-csrf-token")
        }
        if !cookieHeader.isEmpty { req.setValue(cookieHeader, forHTTPHeaderField: "Cookie") }

        var rawData: Data?
        var httpResp: HTTPURLResponse?
        var reqURL = postURL
        if let (d0, r0) = try? await self.session.data(for: req),
           let h0 = r0 as? HTTPURLResponse, h0.statusCode == 200,
           (try? JSONSerialization.jsonObject(with: d0)) is [String: Any] {
            rawData = d0
            httpResp = h0
        } else {
            var getParams = qp
            getParams.append(contentsOf: bodyPairs)
            if let getURL = URL(string: "\(Self.qishuiPassportAPIBase)/passport/web/check_qrconnect/?\(Self.qishuiEncodeOrderedQuery(getParams))") {
                var gReq = URLRequest(url: getURL)
                gReq.setValue(Self.qishuiPassportUA, forHTTPHeaderField: "User-Agent")
                gReq.setValue("application/json, text/javascript", forHTTPHeaderField: "Accept")
                gReq.setValue(qr.verifyPortraitId, forHTTPHeaderField: "x-tt-passport-verify-portrait")
                gReq.setValue(traceId, forHTTPHeaderField: "x-tt-passport-trace-id")
                if !cookieHeader.isEmpty { gReq.setValue(cookieHeader, forHTTPHeaderField: "Cookie") }
                if let (d1, r1) = try? await self.session.data(for: gReq), let h1 = r1 as? HTTPURLResponse, h1.statusCode == 200 {
                    rawData = d1
                    httpResp = h1
                    reqURL = getURL
                }
            }
        }
        guard let data = rawData,
              let http = httpResp,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failed("网络波动，等待重试…")
        }
        qr.mergeCookies(Self.extractResponseCookies(http: http, url: reqURL))

        switch Self.parseQishuiQRPollPayload(root: root) {
        case .waiting:
            qr.recordResult(.waiting)
            return .waiting
        case .scanned:
            qr.recordResult(.scanned)
            return .scanned
        case .expired:
            return .expired
        case .refused:
            return .refused
        case .rateLimited:
            return qr.markCooldown(seconds: 5.0, fallback: .waiting)
        case .secondVerifyRequired:
            return .needWebFallback("汽水音乐触发账号安全二次验证，请点击下方切换「桌面网页」完成登录")
        case .failed(let msg):
            return .failed(msg)
        case .confirmed(let extraCookies, let redir):
            qr.mergeCookies(extraCookies)
            var jar = qr.snapshotCookies()
            if !Self.hasQishuiLoginCookie(jar), !redir.isEmpty {
                jar = await followQishuiRedirectsCollectingCookies(startURL: redir, initialJar: jar)
                qr.mergeCookies(jar)
            }
            if (jar["sessionid"] ?? "").isEmpty, let ss = jar["sessionid_ss"], !ss.isEmpty {
                jar["sessionid"] = ss
            }
            guard Self.hasQishuiLoginCookie(jar) else {
                return .needWebFallback("已确认但未收到汽水登录凭证，请重新扫码或切换「桌面网页」登录")
            }
            let merged = jar.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            let acc = await fetchQishuiAccount(cookie: merged)
            return .authorized(cookie: merged, nickname: acc?.nickname, avatarURL: acc?.avatarURL)
        }
    }

    func fetchQishuiAccount(cookie: String) async -> (nickname: String, avatarURL: String)? {
        guard let url = URL(string: "https://api.qishui.com/luna/pc/me?aid=386088") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("LunaPC/3.0.0(290101097)", forHTTPHeaderField: "User-Agent")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let info = (root["my_info"] as? [String: Any]) ?? (root["user"] as? [String: Any]) ?? root
        let nick = ((info["nickname"] as? String) ?? (info["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let avatar = Self.qishuiCoverURL(from: info["avatar_url"] ?? info["medium_avatar_url"] ?? info["thumb_avatar_url"])
        return nick.isEmpty ? nil : (nick, avatar)
    }

    static func extractPTUIArgs(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"'((?:\\.|[^'])*)'"#) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard m.numberOfRanges > 1 else { return nil }
            return ns.substring(with: m.range(at: 1))
        }
    }

    static func queryParam(named name: String, in rawURL: String) -> String? {
        if let comps = URLComponents(string: rawURL),
           let val = comps.queryItems?.first(where: { $0.name == name })?.value,
           !val.isEmpty {
            return val
        }
        let pattern = "(?:\\?|&)\(NSRegularExpression.escapedPattern(for: name))=([^&]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: rawURL, range: NSRange(location: 0, length: (rawURL as NSString).length)),
              match.numberOfRanges > 1 else { return nil }
        return (rawURL as NSString).substring(with: match.range(at: 1))
    }

}
