import Foundation

/// 同步 v2 的错误（规格见 `shared/sync/sync-v2.md`）。云端 v2 数据损坏时必须直接报错，禁止回退到可能过期的 v1。
enum Sync2Error: LocalizedError, Equatable {
    /// manifest 或段损坏、版本未知、哈希或长度校验失败。
    case corrupt(String)
    /// 文件集里的路径非法。
    case invalidPath(String)
    /// 文件集超过规格上限。
    case tooLarge(String)

    var errorDescription: String? {
        switch self {
        case .corrupt(let detail): return "云端同步数据已损坏：\(detail)"
        case .invalidPath(let path): return "同步文件中存在非法路径：\(path)"
        case .tooLarge(let detail): return "同步数据超过上限：\(detail)"
        }
    }
}
