import CryptoKit
import Foundation

enum CloudError: LocalizedError {
    case configuration, protocolError, recoveryCode, storage, session, envelopeSize
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .configuration: return "Servidor de sincronização não configurado."
        case .protocolError: return "O servidor retornou dados de sincronização inválidos."
        case .recoveryCode: return "Código de recuperação inválido."
        case .storage: return "Não foi possível salvar a conta neste aparelho."
        case .session: return "Entre novamente na sua conta."
        case .envelopeSize: return "O registro excede o tamanho permitido para sincronização."
        case .http(429): return "Aguarde antes de tentar novamente."
        case .http(401), .http(403): return "Entre novamente na sua conta."
        case .http: return "O servidor recusou a solicitação. Confira os dados e tente novamente."
        }
    }
}

struct CloudKeys {
    let encryption: SymmetricKey
    let identifier: SymmetricKey

    private static let prefix = "JP1-"

    private static func derive(_ key: SymmetricKey, salt: Data, info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: salt, info: Data(info.utf8), outputByteCount: 32)
    }

    private static func aad(_ purpose: String, _ ids: String...) -> Data {
        Data(([purpose] + ids.map { $0.lowercased() }).joined(separator: "|").utf8)
    }

    private init(master: SymmetricKey) {
        let salt = Data("jphinance.keys.v1".utf8)
        encryption = Self.derive(master, salt: salt, info: "record-encryption")
        identifier = Self.derive(master, salt: salt, info: "record-id")
    }

    private static func code(_ data: Data) -> String {
        prefix + data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func create(user: String) throws -> (code: String, master: Data, request: CloudVaultRequest) {
        let secret = SymmetricKey(size: .bits256)
        let master = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let wrap = derive(secret, salt: salt, info: "jphinance:vault-wrap:v1")
        let sealed = try AES.GCM.seal(master, using: wrap, authenticating: aad("jphinance.vault.v1", user))
        return (secret.withUnsafeBytes { code(Data($0)) }, master, CloudVaultRequest(
            p_salt: salt,
            p_nonce: sealed.nonce.withUnsafeBytes { Data($0) },
            p_wrapped_key: sealed.ciphertext + sealed.tag
        ))
    }

    static func unlock(user: String, envelope: CloudVault, code: String) throws -> Data {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 47, trimmed.hasPrefix(prefix),
              let bytes = Data(base64Encoded: trimmed.dropFirst(prefix.count)
                .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="),
              bytes.count == 32, Self.code(bytes) == trimmed,
              envelope.crypto_version == 1, let salt = envelope.salt, salt.count == 16,
              let nonce = envelope.nonce, let wrapped = envelope.wrapped_key, wrapped.count == 48 else {
            throw CloudError.recoveryCode
        }
        let wrap = derive(SymmetricKey(data: bytes), salt: salt, info: "jphinance:vault-wrap:v1")
        do {
            return try open(nonce: nonce, bytes: wrapped, key: wrap, aad: aad("jphinance.vault.v1", user))
        } catch {
            throw CloudError.recoveryCode
        }
    }

    init(data: Data) throws {
        guard data.count == 32 else { throw CloudError.recoveryCode }
        self.init(master: SymmetricKey(data: data))
    }

    func recordID(_ key: String) -> String {
        var bytes = Array(HMAC<SHA256>.authenticationCode(for: Data(key.utf8), using: identifier).prefix(16))
        bytes[6] = (bytes[6] & 15) | 64
        bytes[8] = (bytes[8] & 63) | 128
        let uuid = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                               bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        return uuid.uuidString.lowercased()
    }

    func seal(_ record: CloudRecord, user: String, recordID: String, operation: String) throws -> (Data, Data) {
        let plaintext = try JSONEncoder().encode(record)
        guard plaintext.count + 16 <= 65_536 else { throw CloudError.envelopeSize }
        let sealed = try AES.GCM.seal(plaintext, using: encryption,
                                      authenticating: Self.aad("jphinance.change.v1", user, recordID, operation))
        return (sealed.nonce.withUnsafeBytes { Data($0) }, sealed.ciphertext + sealed.tag)
    }

    func open(_ change: CloudChange, user: String) throws -> CloudRecord {
        guard let nonce = change.nonce, let ciphertext = change.ciphertext else { throw CloudError.protocolError }
        let plaintext = try Self.open(nonce: nonce, bytes: ciphertext, key: encryption,
                                      aad: Self.aad("jphinance.change.v1", user, change.record_id, change.operation_id))
        let record = try JSONDecoder().decode(CloudRecord.self, from: plaintext)
        guard recordID(record.key) == change.record_id.lowercased() else { throw CloudError.protocolError }
        return record
    }

    private static func open(nonce: Data, bytes: Data, key: SymmetricKey, aad: Data) throws -> Data {
        guard nonce.count == 12, bytes.count >= 16 else { throw CloudError.protocolError }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce),
                                        ciphertext: bytes.dropLast(16), tag: bytes.suffix(16))
        return try AES.GCM.open(box, using: key, authenticating: aad)
    }
}

struct CloudRecord: Codable {
    let key: String
    let value: Content
}
