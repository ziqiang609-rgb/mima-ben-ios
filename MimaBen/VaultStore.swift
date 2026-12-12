import Foundation
import CryptoKit

/// 密码本数据层。
/// 落盘内容（UserDefaults）：salt、迭代次数、密码提示、加密校验块、每条笔记的密文。
/// 明文笔记与派生密钥只在解锁期间存在于内存，上锁即清除。
@MainActor
final class VaultStore: ObservableObject {
    @Published private(set) var hasVault: Bool
    @Published private(set) var isUnlocked = false
    @Published private(set) var notes: [Note] = []
    @Published private(set) var hint: String

    private var key: SymmetricKey?
    private let defaults: UserDefaults

    private enum Keys {
        static let salt = "vault.salt"
        static let iterations = "vault.iterations"
        static let verifier = "vault.verifier"
        static let hint = "vault.hint"
        static let records = "vault.records"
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
        let derived = try CryptoService.deriveKey(password: password, salt: salt, iterations: iterations)
        let verifier = try CryptoService.makeVerifier(using: derived)

        defaults.set(salt, forKey: Keys.salt)
        defaults.set(iterations, forKey: Keys.iterations)
        defaults.set(verifier, forKey: Keys.verifier)
        defaults.set(hint, forKey: Keys.hint)
        defaults.set(Data(), forKey: Keys.records)

        self.hint = hint
        self.key = derived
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

        let result: (key: SymmetricKey, notes: [Note])? = await Task.detached(priority: .userInitiated) {
            guard
                let derived = try? CryptoService.deriveKey(
                    password: password, salt: salt, iterations: effectiveIterations),
                CryptoService.checkVerifier(verifier, using: derived)
            else { return nil }
            return (derived, Self.decodeNotes(recordsData: recordsData, using: derived))
        }.value

        guard let result else { return false }
        key = result.key
        notes = result.notes
        isUnlocked = true
        return true
    }

    func lock() {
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
        guard isUnlocked else { throw ChangePasswordError.notUnlocked }
        guard
            let salt = defaults.data(forKey: Keys.salt),
            let verifier = defaults.data(forKey: Keys.verifier)
        else { throw ChangePasswordError.notUnlocked }
        let iterations = defaults.integer(forKey: Keys.iterations)
        let effectiveIterations = iterations > 0 ? iterations : CryptoService.defaultIterations

        let currentKey = try CryptoService.deriveKey(
            password: current, salt: salt, iterations: effectiveIterations)
        guard CryptoService.checkVerifier(verifier, using: currentKey) else {
            throw ChangePasswordError.wrongCurrentPassword
        }

        let newSalt = try CryptoService.randomSalt()
        let newIterations = CryptoService.defaultIterations
        let newKey = try CryptoService.deriveKey(
            password: new, salt: newSalt, iterations: newIterations)
        let newVerifier = try CryptoService.makeVerifier(using: newKey)

        // 先用新密钥把全部笔记重新加密，成功后再落盘，避免中途失败丢数据
        let recordsData = try encodeRecords(notes: notes, using: newKey)

        defaults.set(newSalt, forKey: Keys.salt)
        defaults.set(newIterations, forKey: Keys.iterations)
        defaults.set(newVerifier, forKey: Keys.verifier)
        defaults.set(recordsData, forKey: Keys.records)
        key = newKey
    }

    // MARK: - 笔记增删改

    func upsert(_ note: Note) {
        var note = note
        note.updatedAt = Date()
        if note.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            note.category = "未分类"
        }
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            notes[index] = note
        } else {
            notes.append(note)
        }
        persist()
    }

    func delete(id: UUID) {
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
