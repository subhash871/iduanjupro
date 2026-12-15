import Foundation
import CryptoKit

/// 三方合并使用的 JSON 值。比较与哈希一律走规范化 JSON（对象键按 UTF-8 字节排序、不含空白），
/// 见 `shared/sync/README.md`。
enum SyncValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([SyncValue])
    case object([String: SyncValue])

    private static let firstPrintableScalar: UInt32 = 0x20

    // MARK: Foundation 互转

    /// 由 `JSONSerialization` / plist 的对象构造。`Data`、`Date` 只用于比较，不保证能写回。
    init(foundation value: Any) {
        switch value {
        case let number as NSNumber: self = Self.fromNumber(number)
        case let text as String: self = .string(text)
        case let list as [Any]: self = .array(list.map(SyncValue.init(foundation:)))
        case let map as [String: Any]: self = .object(map.mapValues(SyncValue.init(foundation:)))
        case let data as Data: self = Self.fromData(data)
        case let date as Date: self = .object(["$date": .double(date.timeIntervalSince1970)])
        default: self = .null
        }
    }

    /// 由 JSON 字节构造；字节不是合法 JSON 时返回 nil。
    init?(jsonData: Data) {
        guard let parsed = try? JSONSerialization.jsonObject(with: jsonData, options: [.fragmentsAllowed]) else { return nil }
        self.init(foundation: parsed)
    }

    private static func fromNumber(_ number: NSNumber) -> SyncValue {
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
        if CFNumberIsFloatType(number) { return .double(number.doubleValue) }
        return .int(number.int64Value)
    }

    /// plist 里的 `Data` 多为 JSONEncoder 的产物，解析成 JSON 后再比较，避免字典键序差异被误判为修改。
    private static func fromData(_ data: Data) -> SyncValue {
        if let first = data.first, first == UInt8(ascii: "{") || first == UInt8(ascii: "["),
           let parsed = SyncValue(jsonData: data) {
            return .object(["$json": parsed])
        }
        return .object(["$data": .string(data.base64EncodedString())])
    }

    /// 可交给 `JSONSerialization` 的对象。
    var foundationValue: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let flag): return flag
        case .int(let number): return number
        case .double(let number): return number
        case .string(let text): return text
        case .array(let list): return list.map(\.foundationValue)
        case .object(let map): return map.mapValues(\.foundationValue)
        }
    }

    /// 序列化为 JSON 字节（供 `JSONDecoder` 解码成具体类型）。
    func jsonData() throws -> Data {
        try JSONSerialization.data(withJSONObject: foundationValue, options: [.fragmentsAllowed])
    }

    var objectValue: [String: SyncValue]? {
        if case .object(let map) = self { return map }
        return nil
    }

    var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    // MARK: 规范化 JSON 与哈希

    var canonicalJSON: String {
        var out = ""
        write(to: &out)
        return out
    }

    /// 规范化 JSON 的 SHA-256（小写十六进制）。
    var sha256: String {
        SHA256.hash(data: Data(canonicalJSON.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 两个可能不存在的值是否相同（`nil` 表示 ⊥）。
    static func same(_ lhs: SyncValue?, _ rhs: SyncValue?) -> Bool {
        lhs?.canonicalJSON == rhs?.canonicalJSON
    }

    private func write(to out: inout String) {
        switch self {
        case .null: out += "null"
        case .bool(let flag): out += flag ? "true" : "false"
        case .int(let number): out += String(number)
        case .double(let number): out += Self.format(number)
        case .string(let text): Self.writeString(text, to: &out)
        case .array(let list): Self.writeArray(list, to: &out)
        case .object(let map): Self.writeObject(map, to: &out)
        }
    }

    /// 规范化数值：整数不带 `.0`，其余用最短往返十进制，并把指数形式展开成普通十进制
    /// （`1e-7` → `0.0000001`、`1e20` → `100000000000000000000`），避免跨端 ping-pong。
    private static func format(_ number: Double) -> String {
        guard number.isFinite else { return "null" }
        if number == 0 { return "0" }
        let text = plainDecimal("\(number)")
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    private static func plainDecimal(_ text: String) -> String {
        guard let mark = text.firstIndex(where: { $0 == "e" || $0 == "E" }),
              let exponent = Int(text[text.index(after: mark)...]) else { return text }
        let mantissa = String(text[text.startIndex..<mark])
        let negative = mantissa.hasPrefix("-")
        let body = negative ? String(mantissa.dropFirst()) : mantissa
        let digits = body.filter { $0.isNumber }
        let point = body.firstIndex(of: ".").map { body.distance(from: body.startIndex, to: $0) } ?? digits.count
        let expanded = expand(digits: digits, point: point + exponent)
        return negative ? "-" + expanded : expanded
    }

    private static func expand(digits: String, point: Int) -> String {
        if point <= 0 { return "0." + String(repeating: "0", count: -point) + digits }
        if point >= digits.count { return digits + String(repeating: "0", count: point - digits.count) }
        let cut = digits.index(digits.startIndex, offsetBy: point)
        return String(digits[digits.startIndex..<cut]) + "." + String(digits[cut...])
    }

    private static func writeArray(_ list: [SyncValue], to out: inout String) {
        out += "["
        for (index, element) in list.enumerated() {
            if index > 0 { out += "," }
            element.write(to: &out)
        }
        out += "]"
    }

    private static func writeObject(_ map: [String: SyncValue], to out: inout String) {
        out += "{"
        let keys = map.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        for (index, key) in keys.enumerated() {
            if index > 0 { out += "," }
            writeString(key, to: &out)
            out += ":"
            map[key]?.write(to: &out)
        }
        out += "}"
    }

    private static func writeString(_ text: String, to out: inout String) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default: out += escapeControl(scalar)
            }
        }
        out += "\""
    }

    private static func escapeControl(_ scalar: Unicode.Scalar) -> String {
        guard scalar.value < firstPrintableScalar else { return String(scalar) }
        return String(format: "\\u%04x", scalar.value)
    }
}
