import Foundation

/// `IDJS` 文件集容器：确定性二进制格式，不引入 zip 与 base64（规格见「文件集二进制格式」）。
enum Sync2FileSet {
    static let magic = Data([0x49, 0x44, 0x4A, 0x53]) // "IDJS"
    static let formatVersion: UInt8 = 2
    static let maxFiles = 10_000
    static let maxPathBytes = 1024
    static let maxBytes = 96 << 20

    /// 编码：文件按路径 UTF-8 字节升序排列。
    static func encode(_ files: [String: Data]) throws -> Data {
        let paths = try sortedPaths(files)
        var out = magic
        out.append(formatVersion)
        var writer = Writer(data: out)
        writer.u32(UInt32(paths.count))
        for path in paths {
            guard let content = files[path] else { continue }
            let name = Data(path.utf8)
            writer.u32(UInt32(name.count))
            writer.u64(UInt64(content.count))
            writer.bytes(name)
            writer.bytes(content)
        }
        return writer.data
    }

    /// 解码；长度非法、重复路径、非法路径或尾随字节时抛错。
    static func decode(_ raw: Data) throws -> [String: Data] {
        var reader = try Reader(data: raw, magic: magic, version: formatVersion)
        let count = Int(try reader.u32())
        guard count <= maxFiles else { throw Sync2Error.tooLarge("文件数 \(count) 超过 \(maxFiles)") }
        var out: [String: Data] = [:]
        var total = 0
        for _ in 0..<count {
            let pathLength = Int(try reader.u32())
            guard let size = Int(exactly: try reader.u64()) else { throw Sync2Error.tooLarge("文件长度越界") }
            let path = try reader.path(length: pathLength)
            let (next, overflow) = total.addingReportingOverflow(size)
            guard !overflow, next <= maxBytes else { throw Sync2Error.tooLarge("文件集超过 \(maxBytes) 字节") }
            guard out[path] == nil else { throw Sync2Error.corrupt("文件集出现重复路径 \(path)") }
            out[path] = try reader.take(size)
            total = next
        }
        guard reader.isAtEnd else { throw Sync2Error.corrupt("文件集存在尾随字节") }
        return out
    }

    /// 安全的相对路径：非空、以 `/` 分隔、不含 `\`、NUL、空段、`.` 或 `..`，不以 `/` 开头。
    static func isSafePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func sortedPaths(_ files: [String: Data]) throws -> [String] {
        guard files.count <= maxFiles else { throw Sync2Error.tooLarge("文件数 \(files.count) 超过 \(maxFiles)") }
        var total = 0
        for (path, content) in files {
            guard isSafePath(path) else { throw Sync2Error.invalidPath(path) }
            guard path.utf8.count <= maxPathBytes else { throw Sync2Error.tooLarge("路径超过 \(maxPathBytes) 字节") }
            total += content.count
        }
        guard total <= maxBytes else { throw Sync2Error.tooLarge("文件集超过 \(maxBytes) 字节") }
        return files.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }
}

// MARK: - 大端读写

private struct Writer {
    var data: Data

    mutating func u32(_ value: UInt32) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    mutating func u64(_ value: UInt64) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    mutating func bytes(_ value: Data) { data.append(value) }
}

private struct Reader {
    let data: Data
    private(set) var offset = 0

    init(data: Data, magic: Data, version: UInt8) throws {
        guard data.count >= magic.count + 1, data.prefix(magic.count) == magic else {
            throw Sync2Error.corrupt("文件集缺少 IDJS 头")
        }
        guard data[data.startIndex + magic.count] == version else { throw Sync2Error.corrupt("文件集版本未知") }
        self.data = data
        offset = magic.count + 1
    }

    var isAtEnd: Bool { offset == data.count }

    mutating func u32() throws -> UInt32 { try UInt32(exactly: takeNumber(4)) ?? 0 }

    mutating func u64() throws -> UInt64 { UInt64(try takeNumber(8)) }

    mutating func path(length: Int) throws -> String {
        guard length > 0, length <= Sync2FileSet.maxPathBytes else { throw Sync2Error.corrupt("文件路径长度非法") }
        let bytes = try take(length)
        guard let path = String(data: bytes, encoding: .utf8), Sync2FileSet.isSafePath(path) else {
            throw Sync2Error.invalidPath(String(decoding: bytes, as: UTF8.self))
        }
        return path
    }

    mutating func take(_ length: Int) throws -> Data {
        guard length >= 0, length <= data.count - offset else { throw Sync2Error.corrupt("文件集长度越界") }
        let start = data.startIndex + offset
        offset += length
        return data[start..<start + length]
    }

    private mutating func takeNumber(_ width: Int) throws -> UInt64 {
        let bytes = try take(width)
        return bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}
