import Foundation

/// 附件类型
enum AttachmentKind: String, Codable, Equatable {
    case image
    case video
}

/// 一条附件的元数据。随笔记一起加密保存，不含文件内容本身；
/// 文件内容单独 AES-GCM 加密后存在 App 沙盒的 Attachments 目录，
/// 文件名为 "<id>.enc"，不暴露原始文件名。
struct NoteAttachment: Codable, Identifiable, Equatable {
    var id: UUID
    var kind: AttachmentKind
    /// 原始扩展名（小写，如 "jpg" / "mov"），解密播放/显示时用
    var fileExtension: String
    /// 明文字节数，仅用于界面显示大小
    var byteCount: Int
    var createdAt: Date

    init(
        id: UUID = UUID(),
        kind: AttachmentKind,
        fileExtension: String,
        byteCount: Int,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.fileExtension = fileExtension
        self.byteCount = byteCount
        self.createdAt = createdAt
    }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
    }
}

/// 一条笔记（解密后只存在于内存中）
struct Note: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var body: String
    var category: String
    var pinned: Bool
    var createdAt: Date
    var updatedAt: Date
    var attachments: [NoteAttachment]

    init(
        id: UUID = UUID(),
        title: String = "",
        body: String = "",
        category: String = "未分类",
        pinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        attachments: [NoteAttachment] = []
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.category = category
        self.pinned = pinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.attachments = attachments
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, body, category, pinned, createdAt, updatedAt, attachments
    }

    /// 兼容旧数据：附件功能上线前保存的笔记没有 attachments 字段，缺省为空数组。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        category = try container.decode(String.self, forKey: .category)
        pinned = try container.decode(Bool.self, forKey: .pinned)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        attachments = try container.decodeIfPresent([NoteAttachment].self, forKey: .attachments) ?? []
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

    var imageAttachments: [NoteAttachment] {
        attachments.filter { $0.kind == .image }
    }

    var videoAttachments: [NoteAttachment] {
        attachments.filter { $0.kind == .video }
    }
}

/// 落盘的加密记录：只有 id 和密文，不含任何明文信息
struct StoredRecord: Codable {
    var id: UUID
    /// AES-GCM combined 格式（nonce + 密文 + tag），base64 由 JSON Data 编码处理
    var ciphertext: Data
}
