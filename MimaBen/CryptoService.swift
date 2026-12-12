import Foundation
import CryptoKit
import CommonCrypto
import Security

/// 加密服务：
/// - 主密码经 PBKDF2-HMAC-SHA256（随机 salt）派生 256 位密钥（KEK）
/// - 笔记与附件用一把独立的随机数据密钥（DEK）AES-GCM 加密，
///   DEK 本身被 KEK 加密（包装）后落盘；改密码只需重新包装 DEK，
///   不必重新加密全部笔记和附件文件
/// - 密码本身从不落盘
enum CryptoService {
    /// PBKDF2 迭代次数（存入 UserDefaults，便于将来升级）
    static let defaultIterations = 210_000
    static let saltLength = 16
    static let keyLength = 32

    /// 校验块明文：能解出这个字符串即证明密码正确
    static let verifierPlaintext = "MIMABEN-VERIFIER-V1"

    enum CryptoError: Error {
        case randomFailed
        case keyDerivationFailed
        case encryptionFailed
        case decryptionFailed
    }

    static func randomSalt() throws -> Data {
        try randomData(count: saltLength)
    }

    static func randomData(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw CryptoError.randomFailed }
        return Data(bytes)
    }

    /// 生成一把新的随机数据密钥（DEK，256 位）
    static func makeDataKey() throws -> SymmetricKey {
        SymmetricKey(data: try randomData(count: keyLength))
    }

    static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        var derived = [UInt8](repeating: 0, count: keyLength)
        let saltBytes = [UInt8](salt)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            password,
            password.utf8.count,
            saltBytes,
            saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            UInt32(iterations),
            &derived,
            derived.count
        )
        guard status == kCCSuccess else { throw CryptoError.keyDerivationFailed }
        return SymmetricKey(data: Data(derived))
    }

    static func encrypt(_ data: Data, using key: SymmetricKey) throws -> Data {
        let sealed = try AES.GCM.seal(data, using: key)
        guard let combined = sealed.combined else { throw CryptoError.encryptionFailed }
        return combined
    }

    static func decrypt(_ combined: Data, using key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(box, using: key)
    }

    static func makeVerifier(using key: SymmetricKey) throws -> Data {
        try encrypt(Data(verifierPlaintext.utf8), using: key)
    }

    static func checkVerifier(_ verifier: Data, using key: SymmetricKey) -> Bool {
        guard let data = try? decrypt(verifier, using: key) else { return false }
        return String(data: data, encoding: .utf8) == verifierPlaintext
    }
}
