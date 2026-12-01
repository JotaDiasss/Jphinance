import CommonCrypto
import CryptoKit
import Foundation

enum BackupError: LocalizedError {
    case invalid, unsupported, password, tooLarge, changed, unavailable

    var errorDescription: String? {
        switch self {
        case .invalid: return "O arquivo não é um backup válido do Jphinance."
        case .unsupported: return "Esta versão do Jphinance não consegue abrir este formato de backup."
        case .password: return "A senha está incorreta ou o arquivo foi alterado."
        case .tooLarge: return "O backup excede o limite de 32 MB."
        case .changed: return "Os dados locais mudaram. Confira a prévia atualizada antes de importar."
        case .unavailable: return "Não foi possível acessar os dados locais."
        }
    }
}

enum Backup {
    static let maxBytes = 32 * 1024 * 1024
    static let minimumPasswordLength = 8
    static let maxRevision = 9_007_199_254_740_991
    private static let identifier = "jphinance.backup"
    private static let version = 1

    private struct Header: Decodable {
        let format: String
        let version: Int
    }

    private struct File: Codable {
        var format = Backup.identifier
        var version = Backup.version
        let salt: Data
        let iv: Data
        let data: Data
    }

    private static func key(password: String, salt: Data) throws -> SymmetricKey {
        let password = Array(password.precomposedStringWithCanonicalMapping.utf8)
        var result = [UInt8](repeating: 0, count: 32)
        let count = result.count
        let status = salt.withUnsafeBytes { bytes in
            password.withUnsafeBytes { passwordBytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes.baseAddress?.assumingMemoryBound(to: CChar.self),
                                     passwordBytes.count, bytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                                     bytes.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &result, count)
            }
        }
        guard status == kCCSuccess else { throw BackupError.invalid }
        return SymmetricKey(data: result)
    }

    static func encode(_ rows: Ledger, password: String) throws -> Data {
        try validate(rows)
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let sealed = try AES.GCM.seal(JSONEncoder().encode(rows), using: key(password: password, salt: salt))
        let file = File(salt: salt, iv: sealed.nonce.withUnsafeBytes { Data($0) }, data: sealed.ciphertext + sealed.tag)
        let data = try JSONEncoder().encode(file)
        guard data.count <= maxBytes else { throw BackupError.tooLarge }
        return data
    }

    static func decode(_ data: Data, password: String) throws -> Ledger {
        guard data.count <= maxBytes else { throw BackupError.tooLarge }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.format == identifier else {
            throw BackupError.invalid
        }
        guard header.version == version else { throw BackupError.unsupported }
        guard let file = try? decoder.decode(File.self, from: data),
              file.salt.count == 16, file.iv.count == 12, file.data.count >= 16 else {
            throw BackupError.invalid
        }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: file.iv),
                                        ciphertext: file.data.dropLast(16), tag: file.data.suffix(16))
        let key = try key(password: password, salt: file.salt)
        guard let plaintext = try? AES.GCM.open(box, using: key) else { throw BackupError.password }
        guard let rows = try? decoder.decode(Ledger.self, from: plaintext) else { throw BackupError.invalid }
        try validate(rows)
        return rows
    }

    private static func validate(_ rows: Ledger) throws {
        let moneyRange = -maxRevision...maxRevision
        for (id, entry) in rows {
            guard (0...maxRevision).contains(entry.clock), !entry.device.isEmpty else { throw BackupError.invalid }
            let isMovement = movementKey(id)
            let isExpense = UUID(uuidString: id) != nil
            guard id == "budget" || id == "goal" || isMovement || isExpense else { throw BackupError.invalid }
            switch entry.value {
            case .budget(let cents):
                guard moneyRange.contains(cents), id == "budget" || (isMovement && cents != 0) else { throw BackupError.invalid }
            case .goal(let goal):
                guard id == "goal", moneyRange.contains(goal.target), moneyRange.contains(goal.saved),
                      validDate(goal.deadline) else { throw BackupError.invalid }
            case .expense(let expense):
                guard id == expense.id.uuidString, moneyRange.contains(expense.cents), validDate(expense.date),
                      expense.civilDay.map(validDay) ?? true, expense.endsBefore.map(validMonth) ?? true,
                      (expense.monthlyRates ?? []).allSatisfy({ validMonth($0.start) && (1...31).contains($0.day) && moneyRange.contains($0.cents) }) else {
                    throw BackupError.invalid
                }
            case .deleted: break
            }
        }
    }

    private static func validDate(_ date: Date) -> Bool {
        abs(date.timeIntervalSince1970) <= 8_640_000_000_000
    }

    private static func validMonth(_ month: Int) -> Bool {
        (1...9999).contains(month / 100) && (1...12).contains(month % 100)
    }

    private static func validDay(_ day: Int) -> Bool {
        guard validMonth(day / 100), (1...31).contains(day % 100) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: day / 10000, month: day / 100 % 100, day: day % 100)
        return components.isValidDate(in: calendar)
    }

    private static func movementKey(_ id: String) -> Bool {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "savings.v1", UUID(uuidString: String(parts[1])) != nil,
              let day = Int(parts[2]), validDay(day), let bytes = Data(base64Encoded: String(parts[3])),
              let name = String(data: bytes, encoding: .utf8) else { return false }
        return !name.isEmpty
    }
}

struct BackupPlan: Equatable {
    let additions: [String: Content]
    let conflicts: [String: Content]
    let currentConflicts: [String: Content]
    let unchanged: Int

    init(local: Ledger, backup: Ledger) {
        var additions: [String: Content] = [:]
        var conflicts: [String: Content] = [:]
        var currentConflicts: [String: Content] = [:]
        var unchanged = 0
        let localMovements = Self.movements(in: local)
        let backupMovements = Self.movements(in: backup)
        let renamedMovements = Set(backupMovements.keys.filter { movement in
            guard let localKeys = localMovements[movement], let backupKeys = backupMovements[movement] else { return false }
            let localActive = Set(localKeys.filter { local[$0]?.value != .deleted })
            let backupActive = Set(backupKeys.filter { backup[$0]?.value != .deleted })
            return localActive != backupActive
        })
        for (id, incoming) in backup {
            if Self.movementID(id).map(renamedMovements.contains) == true {
                if local[id]?.value == incoming.value {
                    unchanged += 1
                } else {
                    conflicts[id] = incoming.value
                }
                if let existing = local[id] { currentConflicts[id] = existing.value }
            } else if let existing = local[id] {
                if existing.value == incoming.value {
                    unchanged += 1
                } else {
                    conflicts[id] = incoming.value
                    currentConflicts[id] = existing.value
                }
            } else {
                additions[id] = incoming.value
            }
        }
        for movement in renamedMovements {
            for id in localMovements[movement, default: []] where backup[id] == nil {
                if let existing = local[id], existing.value != .deleted {
                    conflicts[id] = .deleted
                    currentConflicts[id] = existing.value
                }
            }
        }
        self.additions = additions
        self.conflicts = conflicts
        self.currentConflicts = currentConflicts
        self.unchanged = unchanged
    }

    private static func movementID(_ key: String) -> Substring? {
        guard key.hasPrefix("savings.v1:") else { return nil }
        return key.split(separator: ":", maxSplits: 2).dropFirst().first
    }

    private static func movements(in rows: Ledger) -> [Substring: [String]] {
        var groups: [Substring: [String]] = [:]
        for key in rows.keys {
            if let movement = movementID(key) { groups[movement, default: []].append(key) }
        }
        return groups
    }

    func changes(useBackup: Bool) -> [(String, Content)] {
        let changes = useBackup ? additions.merging(conflicts) { _, incoming in incoming } : additions
        return changes.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}
