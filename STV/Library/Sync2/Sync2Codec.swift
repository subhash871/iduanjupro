import Foundation
import Compression
import CryptoKit

/// 同步 v2 的哈希、压缩与规范化 JSON（规格见 `shared/sync/sync-v2.md`）。
///
/// blob 内容固定为 raw deflate（RFC 1951）：与 v1 归档、Android `Deflater(nowrap = true)`、
/// 桌面 `flate2::Decompress::new(false)` 一致，不带 `IDJB` 头、zlib 包装或 base64。
enum Sync2Codec {
    static let hexLength = 64

    /// 未压缩段字节的 SHA-256（小写十六进制）。
    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func isHexDigest(_ value: String) -> Bool {
        value.count == hexLength && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// raw deflate 压缩；空输入的合法结果是 `03 00`。
    static func deflate(_ data: Data) throws -> Data {
        guard let out = try? (data as NSData).compressed(using: .zlib) as Data else {
            throw Sync2Error.corrupt("段压缩失败")
        }
        return out
    }

    /// 解压 raw deflate：边解压边限长，绝不先整段解到内存再检查。
    static func inflate(_ data: Data, limit: Int) throws -> Data {
        try Inflater(limit: limit).run(data)
    }

    /// 规范化 JSON 字节：对象键按 UTF-8 升序递归排序、无多余空白、数值取最短往返表示。
    static func canonicalJSON(_ object: Any) -> Data {
        Data(SyncValue(foundation: object).canonicalJSON.utf8)
    }

    /// 解析 JSON 文本/字节；非法时抛 `corrupt`。
    static func object(from data: Data) throws -> Any {
        guard let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw Sync2Error.corrupt("段内容不是合法 JSON")
        }
        return value
    }
}

/// raw deflate 的流式解压器：输出缓冲用 allocate/deallocate 管理，全程没有强制解包。
private final class Inflater {
    private static let bufferSize = 32 * 1024

    private let buffer: UnsafeMutablePointer<UInt8>
    private let limit: Int
    private var stream: compression_stream
    private var result = Data()
    private var status = COMPRESSION_STATUS_OK
    private var initialized = false

    init(limit: Int) {
        self.limit = limit
        buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.bufferSize)
        buffer.initialize(repeating: 0, count: Self.bufferSize)
        stream = compression_stream(dst_ptr: buffer, dst_size: 0,
                                    src_ptr: UnsafePointer(buffer), src_size: 0, state: nil)
        initialized = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
    }

    deinit {
        if initialized { compression_stream_destroy(&stream) }
        buffer.deinitialize(count: Self.bufferSize)
        buffer.deallocate()
    }

    func run(_ data: Data) throws -> Data {
        guard initialized else { throw Sync2Error.corrupt("段解压初始化失败") }
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { throw Sync2Error.corrupt("段为空") }
            stream.src_ptr = base
            stream.src_size = data.count
            repeat {
                try step()
            } while status == COMPRESSION_STATUS_OK
        }
        guard status == COMPRESSION_STATUS_END else { throw Sync2Error.corrupt("段解压不完整") }
        return result
    }

    private func step() throws {
        let remaining = stream.src_size
        stream.dst_ptr = buffer
        stream.dst_size = Self.bufferSize
        status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
        guard status == COMPRESSION_STATUS_OK || status == COMPRESSION_STATUS_END else {
            throw Sync2Error.corrupt("段解压失败")
        }
        let written = Self.bufferSize - stream.dst_size
        guard written > 0 || stream.src_size < remaining || status == COMPRESSION_STATUS_END else {
            throw Sync2Error.corrupt("段解压停滞")
        }
        let (next, overflow) = result.count.addingReportingOverflow(written)
        guard !overflow, next <= limit else { throw Sync2Error.tooLarge("单段超过 \(limit) 字节") }
        result.append(buffer, count: written)
    }
}
