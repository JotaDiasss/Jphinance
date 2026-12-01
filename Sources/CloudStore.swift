import Foundation
import Security
import SQLite3

struct CloudCredentials: Codable {
    var session: CloudSession
    let master: Data

    private static func query(for origin: URL) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Jphinance.Cloud.v1",
            kSecAttrAccount as String: origin.absoluteString
        ]
    }

    static func read(origin: URL) throws -> CloudCredentials? {
        var query = query(for: origin)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw CloudError.storage }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func save(origin: URL) throws {
        let query = Self.query(for: origin)
        let data = try JSONEncoder().encode(self)
        let values: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query.merging(values) { _, value in value } as CFDictionary, nil) == errSecSuccess else {
                throw CloudError.storage
            }
        } else if status != errSecSuccess {
            throw CloudError.storage
        }
    }

    static func remove(origin: URL) throws {
        let status = SecItemDelete(query(for: origin) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CloudError.storage }
    }
}

final class CloudStore {
    private let database: OpaquePointer
    private let account: String
    private var revision: Int64?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL, origin: URL, user: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            throw CloudError.storage
        }
        if sqlite3_busy_timeout(handle, 5000) != SQLITE_OK ||
            sqlite3_exec(handle, "create table if not exists cloud_state (account text primary key, revision integer not null, payload blob not null)",
                         nil, nil, nil) != SQLITE_OK {
            sqlite3_close(handle)
            throw CloudError.storage
        }
        database = handle
        account = origin.absoluteString + "|" + user
    }

    deinit { sqlite3_close(database) }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CloudError.storage
        }
        guard sqlite3_bind_text(statement, 1, account, -1, transient) == SQLITE_OK else {
            sqlite3_finalize(statement)
            throw CloudError.storage
        }
        return statement
    }

    func load() throws -> CloudState {
        let statement = try prepare("select revision, payload from cloud_state where account = ?")
        defer { sqlite3_finalize(statement) }
        switch sqlite3_step(statement) {
        case SQLITE_DONE:
            revision = nil
            return CloudState()
        case SQLITE_ROW:
            let count = Int(sqlite3_column_bytes(statement, 1))
            guard let bytes = sqlite3_column_blob(statement, 1), count > 0 else { throw CloudError.storage }
            let state = try JSONDecoder().decode(CloudState.self, from: Data(bytes: bytes, count: count))
            revision = sqlite3_column_int64(statement, 0)
            return state
        default:
            throw CloudError.storage
        }
    }

    func save(_ state: CloudState) throws {
        let payload = try JSONEncoder().encode(state)
        let sql = revision == nil
            ? "insert into cloud_state (account, payload, revision) values (?, ?, 1) on conflict (account) do nothing"
            : "update cloud_state set payload = ?2, revision = revision + 1 where account = ?1 and revision = ?3"
        // Bind the account and payload in the same order in both statements.
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        let bound = payload.withUnsafeBytes { bytes in
            sqlite3_bind_blob64(statement, 2, bytes.baseAddress, UInt64(bytes.count), transient)
        }
        guard bound == SQLITE_OK else { throw CloudError.storage }
        if let revision, sqlite3_bind_int64(statement, 3, revision) != SQLITE_OK { throw CloudError.storage }
        guard sqlite3_step(statement) == SQLITE_DONE, sqlite3_changes(database) == 1 else { throw CloudError.storage }
        revision = (revision ?? 0) + 1
    }
}
