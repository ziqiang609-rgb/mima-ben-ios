import Foundation
import CryptoKit

/// 密码本数据层。
/// 落盘内容：
/// - UserDefaults：salt、迭代次数、密码提示、加密校验块、
///   被主密码密钥包装的数据密钥（DEK）、每条笔记的密文（含附件元数据）。
/// - App 沙盒 Application Support/Attachments/<附件id>.enc：
///   图片/视频附件的 AES-GCM 密文，文件内容与文件名都不暴露明文。
/// 明文笔记、明文附件与密钥只在解锁期间存在于内存/临时目录，上锁即清除。
///
/// 密钥结构：主密码经 PBKDF2 派生 KEK；笔记与附件用独立随机 DEK 加密，
/// DEK 被 KEK 包装落盘。改密码只重新包装 DEK，附件文件无需重加密。
/// 旧版本（无 DEK、笔记直接用 KEK 加密）在首次解锁时自动迁移。
@MainActor
final class VaultStore: ObservableObject {
    @Published private(set) var hasVault: Bool
    @Published private(set) var isUnlocked = false
    @Published private(set) var notes: [Note] = []
    @Published private(set) var hint: String

    /// 数据密钥（DEK）；旧库迁移失败时临时等于 KEK（legacy 模式）
    private var key: SymmetricKey?
    /// 是否处于 legacy 模式（无包装 DEK）。正常迁移后为 false。
    private var isLegacyKey = false
    private let defaults: UserDefaults
    /// 本次解锁期间生成的视频临时明文文件，上锁时统一删除
    private var temporaryPreviewURLs: Set<URL> = []

    private enum Keys {
        static let salt = "vault.salt"
        static let iterations = "vault.iterations"
        static let verifier = "vault.verifier"
        static let hint = "vault.hint"
        static let records = "vault.records"
        static let wrappedDataKey = "vault.wrappedDataKey"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.hasVault = defaults.data(forKey: Keys.verifier) != nil
        self.hint = defaults.string(forKey: Keys.hint) ?? ""
    }

    // MARK: - 建本 / 解锁 / 上锁

    func createVault(password: String, hint: String) throws {
        let salt = try CryptoService.randomSalt()
        let iterations = CryptoService.defaultIterations
        let kek = try CryptoService.deriveKey(password: password, salt: salt, iterations: iterations)
        let verifier = try CryptoService.makeVerifier(using: kek)
        let dataKey = try CryptoService.makeDataKey()
        let wrapped = try Self.wrap(dataKey, using: kek)

        defaults.set(salt, forKey: Keys.salt)
        defaults.set(iterations, forKey: Keys.iterations)
        defaults.set(verifier, forKey: Keys.verifier)
        defaults.set(hint, forKey: Keys.hint)
        defaults.set(wrapped, forKey: Keys.wrappedDataKey)
        defaults.set(Data(), forKey: Keys.records)

        self.hint = hint
        self.key = dataKey
        self.isLegacyKey = false
        self.notes = []
        self.hasVault = true
        self.isUnlocked = true
    }

    /// 返回 true 表示解锁成功。密钥派生在后台线程进行，避免界面卡死。
    func unlock(password: String) async -> Bool {
        guard
            let salt = defaults.data(forKey: Keys.salt),
            let verifier = defaults.data(forKey: Keys.verifier)
        else { return false }
        let iterations = defaults.integer(forKey: Keys.iterations)
        let effectiveIterations = iterations > 0 ? iterations : CryptoService.defaultIterations
        let recordsData = defaults.data(forKey: Keys.records)
        let wrappedDataKey = defaults.data(forKey: Keys.wrappedDataKey)

        let result: (key: SymmetricKey, notes: [Note], isLegacy: Bool)? =
            await Task.detached(priority: .userInitiated) {
                guard
                    let kek = try? CryptoService.deriveKey(
                        password: password, salt: salt, iterations: effectiveIterations),
                    CryptoService.checkVerifier(verifier, using: kek)
                else { return nil }

                if let wrappedDataKey,
                   let dataKey = try? Self.unwrap(wrappedDataKey, using: kek) {
                    // 新结构：DEK 解密笔记
                    return (dataKey, Self.decodeNotes(recordsData: recordsData, using: dataKey), false)
                }
                // 旧结构：笔记直接用 KEK 加密，先按旧方式解出
                return (kek, Self.decodeNotes(recordsData: recordsData, using: kek), true)
            }.value

        guard let result else { return false }
        key = result.key
        notes = result.notes
        isLegacyKey = result.isLegacy
        isUnlocked = true

        if result.isLegacy {
            migrateToDataKey(kek: result.key)
        }
        cleanupOrphanAttachments()
        return true
    }

    /// 旧库迁移：生成 DEK，用 DEK 重新加密全部笔记并包装落盘。
    /// 迁移失败不影响使用（保持 legacy 模式，下次解锁再试）。
    private func migrateToDataKey(kek: SymmetricKey) {
        guard
            let dataKey = try? CryptoService.makeDataKey(),
            let wrapped = try? Self.wrap(dataKey, using: kek),
            let recordsData = try? encodeRecords(notes: notes, using: dataKey)
        else { return }
        defaults.set(wrapped, forKey: Keys.wrappedDataKey)
        defaults.set(recordsData, forKey: Keys.records)
        key = dataKey
        isLegacyKey = false
    }

    func lock() {
        cleanupTemporaryPreviews()
        key = nil
        notes = []
        isUnlocked = false
    }

    // MARK: - 改密码

    enum ChangePasswordError: Error {
        case wrongCurrentPassword
        case notUnlocked
    }

    func changePassword(current: String, new: String) throws {
        guard isUnlocked, let dataKey = key else { throw ChangePasswordError.notUnlocked }
        guard
            let salt = defaults.data(forKey: Keys.salt),
            let verifier = defaults.data(forKey: Keys.verifier)
        else { throw ChangePasswordError.notUnlocked }
        let iterations = defaults.integer(forKey: Keys.iterations)
        let effectiveIterations = iterations > 0 ? iterations : CryptoService.defaultIterations

        let currentKEK = try CryptoService.deriveKey(
            password: current, salt: salt, iterations: effectiveIterations)
        guard CryptoService.checkVerifier(verifier, using: currentKEK) else {
            throw ChangePasswordError.wrongCurrentPassword
        }

        let newSalt = try CryptoService.randomSalt()
        let newIterations = CryptoService.defaultIterations
        let newKEK = try CryptoService.deriveKey(
            password: new, salt: newSalt, iterations: newIterations)
        let newVerifier = try CryptoService.makeVerifier(using: newKEK)

        if isLegacyKey {
            // legacy 模式：借改密码生成 DEK，笔记改用 DEK 加密
            let newDataKey = try CryptoService.makeDataKey()
            let wrapped = try Self.wrap(newDataKey, using: newKEK)
            let recordsData = try encodeRecords(notes: notes, using: newDataKey)
            defaults.set(newSalt, forKey: Keys.salt)
            defaults.set(newIterations, forKey: Keys.iterations)
            defaults.set(newVerifier, forKey: Keys.verifier)
            defaults.set(wrapped, forKey: Keys.wrappedDataKey)
            defaults.set(recordsData, forKey: Keys.records)
            key = newDataKey
            isLegacyKey = false
        } else {
            // 正常模式：只用新 KEK 重新包装同一把 DEK，
            // 笔记与附件密文原样不动，改完附件照常可读
            let wrapped = try Self.wrap(dataKey, using: newKEK)
            defaults.set(newSalt, forKey: Keys.salt)
            defaults.set(newIterations, forKey: Keys.iterations)
            defaults.set(newVerifier, forKey: Keys.verifier)
            defaults.set(wrapped, forKey: Keys.wrappedDataKey)
        }
    }

    // MARK: - 笔记增删改

    func upsert(_ note: Note) {
        var note = note
        note.updatedAt = Date()
        if note.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            note.category = "未分类"
        }
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            // 编辑时被移除的附件，保存后清理其加密文件
            let keptIDs = Set(note.attachments.map(\.id))
            for removed in notes[index].attachments where !keptIDs.contains(removed.id) {
                deleteAttachmentFile(id: removed.id)
            }
            notes[index] = note
        } else {
            notes.append(note)
        }
        persist()
    }

    func delete(id: UUID) {
        if let note = notes.first(where: { $0.id == id }) {
            for attachment in note.attachments {
                deleteAttachmentFile(id: attachment.id)
            }
        }
        notes.removeAll { $0.id == id }
        persist()
    }

    func togglePin(id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].pinned.toggle()
        persist()
    }

    var categories: [String] {
        Array(Set(notes.map(\.category))).sorted()
    }

    /// 置顶在前，其余按更新时间倒序
    var sortedNotes: [Note] {
        notes.sorted {
            if $0.pinned != $1.pinned { return $0.pinned && !$1.pinned }
            return $0.updatedAt > $1.updatedAt
        }
    }

    // MARK: - 附件（加密文件）

    enum AttachmentError: Error {
        case notUnlocked
        case fileMissing
    }

    /// 把选中的图片/视频数据加密写入沙盒，返回附件元数据。
    /// 调用方把元数据加入笔记草稿，保存笔记后才算正式挂上；
    /// 若用户取消编辑，调用方应 deleteAttachmentFile 清理本次新增的文件。
    func addAttachment(data: Data, kind: AttachmentKind, fileExtension: String) throws -> NoteAttachment {
        guard let key else { throw AttachmentError.notUnlocked }
        let attachment = NoteAttachment(
            kind: kind,
            fileExtension: fileExtension.lowercased(),
            byteCount: data.count
        )
        let cipher = try CryptoService.encrypt(data, using: key)
        let url = try attachmentFileURL(id: attachment.id)
        try cipher.write(to: url, options: [.atomic, .completeFileProtection])
        return attachment
    }

    /// 解密读取附件明文（仅解锁状态）。图片直接用，视频建议走临时文件。
    func attachmentData(_ attachment: NoteAttachment) throws -> Data {
        guard let key else { throw AttachmentError.notUnlocked }
        let url = try attachmentFileURL(id: attachment.id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AttachmentError.fileMissing
        }
        let cipher = try Data(contentsOf: url)
        return try CryptoService.decrypt(cipher, using: key)
    }

    func deleteAttachmentFile(id: UUID) {
        guard let url = try? attachmentFileURL(id: id) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// 把视频附件解密到临时目录供 AVPlayer 播放。
    /// 临时文件登记在案：查看器退出时 removeTemporaryPreview、上锁时全部清理。
    func makeTemporaryPreviewURL(for attachment: NoteAttachment) throws -> URL {
        let data = try attachmentData(attachment)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MimaBenPreview", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = attachment.fileExtension.isEmpty ? "mov" : attachment.fileExtension
        let url = dir.appendingPathComponent("\(attachment.id.uuidString).\(ext)")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        temporaryPreviewURLs.insert(url)
        return url
    }

    func removeTemporaryPreview(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        temporaryPreviewURLs.remove(url)
    }

    private func cleanupTemporaryPreviews() {
        for url in temporaryPreviewURLs {
            try? FileManager.default.removeItem(at: url)
        }
        temporaryPreviewURLs.removeAll()
        // 兜底：清掉整个预览临时目录（防上次异常退出残留）
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MimaBenPreview", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    /// 清理没有任何笔记引用的附件密文文件（如编辑中途被杀进程留下的）。
    private func cleanupOrphanAttachments() {
        guard let dir = try? attachmentsDirectory() else { return }
        let referenced = Set(notes.flatMap { $0.attachments.map { "\($0.id.uuidString).enc" } })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for file in files where file.hasSuffix(".enc") && !referenced.contains(file) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(file))
        }
    }

    private func attachmentsDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = base.appendingPathComponent("Attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func attachmentFileURL(id: UUID) throws -> URL {
        try attachmentsDirectory().appendingPathComponent("\(id.uuidString).enc")
    }

    // MARK: - DEK 包装

    private nonisolated static func wrap(_ dataKey: SymmetricKey, using kek: SymmetricKey) throws -> Data {
        let raw = dataKey.withUnsafeBytes { Data($0) }
        return try CryptoService.encrypt(raw, using: kek)
    }

    private nonisolated static func unwrap(_ wrapped: Data, using kek: SymmetricKey) throws -> SymmetricKey {
        let raw = try CryptoService.decrypt(wrapped, using: kek)
        return SymmetricKey(data: raw)
    }

    // MARK: - 持久化

    private func persist() {
        guard let key else { return }
        if let data = try? encodeRecords(notes: notes, using: key) {
            defaults.set(data, forKey: Keys.records)
        }
    }

    private func encodeRecords(notes: [Note], using key: SymmetricKey) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let records = try notes.map { note -> StoredRecord in
            let plain = try encoder.encode(note)
            let cipher = try CryptoService.encrypt(plain, using: key)
            return StoredRecord(id: note.id, ciphertext: cipher)
        }
        return try encoder.encode(records)
    }

    private nonisolated static func decodeNotes(recordsData: Data?, using key: SymmetricKey) -> [Note] {
        guard let data = recordsData, !data.isEmpty else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let records = try? decoder.decode([StoredRecord].self, from: data) else {
            return []
        }
        return records.compactMap { record in
            guard
                let plain = try? CryptoService.decrypt(record.ciphertext, using: key),
                let note = try? decoder.decode(Note.self, from: plain)
            else { return nil }
            return note
        }
    }
}
