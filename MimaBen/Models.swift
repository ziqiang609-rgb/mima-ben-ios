import Foundation

/// 一条笔记（解密后只存在于内存中）
struct Note: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var body: String
    var category: String
    var pinned: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String = "",
        body: String = "",
        category: String = "未分类",
        pinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.category = category
        self.pinned = pinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let firstLine = body
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "无标题笔记" : trimmed
    }
}

/// 落盘的加密记录：只有 id 和密文，不含任何明文信息
struct StoredRecord: Codable {
    var id: UUID
    /// AES-GCM combined 格式（nonce + 密文 + tag），base64 由 JSON Data 编码处理
    var ciphertext: Data
}
