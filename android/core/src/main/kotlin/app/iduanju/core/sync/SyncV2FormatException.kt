package app.iduanju.core.sync

/** 同步 v2 的格式/校验失败：manifest、段、文件集、压缩数据都抛它，由传输层转成用户可读的同步错误。 */
class SyncV2FormatException(message: String) : IllegalArgumentException(message)
