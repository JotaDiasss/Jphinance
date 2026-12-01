import Foundation
import SwiftUI
import CryptoKit
import Security

enum StoreError: Error { case invalid, denied, conflict, storage }
struct Blob: Codable { let iv: Data; let data: Data }
struct RequestBody: Encodable { let token: String; let op: String; var rev: Int?; var blob: Blob? }
struct Reply: Decodable { let rev: Int?; let blob: Blob?; let conflict: Bool? }
struct SyncConnection: Codable { let secret: Data; let endpoint: URL }
enum KeyStore {
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Jphinance.Sync.v1", kSecAttrAccount as String: "personal"]
    }
    static func read() -> Data? {
        var q = query; q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }
    static func save(_ data: Data) throws {
        let fields: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query.merging(fields) { _, v in v } as CFDictionary, nil) == errSecSuccess else { throw StoreError.storage }
        } else if status != errSecSuccess { throw StoreError.storage }
    }
}
@MainActor final class Store: ObservableObject {
    @Published private(set) var rows: Ledger = [:]
    @Published var status = "Somente neste aparelho"
    @Published var message: String?
    @Published private(set) var connected = false
    @Published private(set) var cloud: CloudSync?
    let cloudAPI = CloudAPI.bundled()
    private let file: URL
    private let device = UUID().uuidString
    private var key: Data?
    private var endpoint: URL?
    private var syncing = false
    private var pending = false
    private var pairing = false
    private var failedLoad = false
    private static let host = Bundle.main.object(forInfoDictionaryKey: "JphinanceSyncHost") as? String ?? ""
    init() {
        file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Jphinance", isDirectory: true).appendingPathComponent("ledger.json")
        let saved = KeyStore.read()
        if let saved, let connection = try? JSONDecoder().decode(SyncConnection.self, from: saved) {
            key = connection.secret
            endpoint = connection.endpoint
        } else {
            key = saved
            endpoint = URL(string: "https://" + Self.host + "/sync")
        }
        connected = key != nil
        if FileManager.default.fileExists(atPath: file.path) {
            do { rows = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file)) }
            catch { failedLoad = true; message = "Não foi possível abrir os dados salvos." }
        }
        if connected { status = "Aguardando sincronização" }
        if let api = cloudAPI {
            do {
                if let credentials = try CloudCredentials.read(origin: api.origin) {
                    try openCloud(credentials, remember: false)
                }
            } catch {
                message = "Não foi possível abrir os dados da conta neste aparelho."
            }
        }
    }

    private func openCloud(_ credentials: CloudCredentials, remember: Bool) throws {
        guard let api = cloudAPI else { throw CloudError.configuration }
        let cacheURL = file.deletingLastPathComponent().appendingPathComponent("cloud.sqlite3")
        let account = try CloudSync(api: api, credentials: credentials, file: cacheURL)
        if remember { try credentials.save(origin: api.origin) }
        account.onRows = { [weak self, weak account] rows in
            if let self, self.cloud === account { self.rows = rows }
        }
        rows = account.state.rows()
        cloud = account
        status = "Aguardando sincronização"
    }

    func startCloud(_ session: CloudSession, master: Data) throws {
        try openCloud(CloudCredentials(session: session, master: master), remember: true)
        Task { await sync() }
    }

    func endCloud() async throws {
        guard let cloud, let api = cloudAPI else { return }
        try cloud.stop()
        self.cloud = nil
        do {
            rows = FileManager.default.fileExists(atPath: file.path)
                ? try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file)) : [:]
            failedLoad = false
        } catch {
            rows = [:]
            failedLoad = true
            message = "Não foi possível abrir os dados locais."
        }
        status = connected ? "Aguardando sincronização" : "Somente neste aparelho"
        try? await api.signOut(cloud.session.access)
    }

    func copyLocalToCloud() async throws -> Int {
        guard let cloud, !cloud.syncing else { throw CloudError.protocolError }
        try await cloud.synchronize()
        guard self.cloud === cloud, !failedLoad else { throw CloudError.storage }
        let local = FileManager.default.fileExists(atPath: file.path)
            ? try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file)) : [:]
        let count = try cloud.copyLocal(local)
        Task { await sync() }
        return count
    }
    private var expenses: [Expense] {
        rows.values.compactMap { entry in
            guard case .expense(let item) = entry.value else { return nil }
            return item
        }
    }
    func entries(in date: Date) -> [Expense] {
        let month = BookDate.month(date)
        return expenses.compactMap { $0.occurrence(in: month) }.sorted(by: Self.displayOrder)
    }
    private static func displayOrder(_ a: Expense, _ b: Expense) -> Bool {
        let first = BookDate.stamp(a.date), second = BookDate.stamp(b.date)
        if first != second { return first > second }
        if a.title != b.title { return a.title < b.title }
        return a.id.uuidString < b.id.uuidString
    }
    var activeMonthly: [Expense] {
        let now = BookDate.month(Date())
        return expenses.compactMap { root -> Expense? in
            guard let start = root.monthlyRates?.first?.start else { return nil }
            return root.occurrence(in: max(now, start))
        }.sorted { a, b in
            let da = BookDate.cal.component(.day, from: a.date)
            let db = BookDate.cal.component(.day, from: b.date)
            return da == db ? a.title < b.title : da < db
        }
    }
    var latestEntries: [Expense] {
        let today = Date()
        let current = BookDate.month(today)
        var recent: [Expense] = []
        for root in expenses {
            if !root.repeatsMonthly {
                let month = root.civilDay.map { $0 / 100 } ?? BookDate.month(root.date)
                if let item = root.occurrence(in: month) { recent.append(item) }
                continue
            }
            let last = min(current, root.endsBefore ?? current)
            let boundary = BookDate.date(in: last, day: 1)
            for offset in 0...4 {
                let month = BookDate.month(BookDate.shift(boundary, by: -offset))
                if let item = root.occurrence(in: month), BookDate.stamp(item.date) <= BookDate.stamp(today) {
                    recent.append(item)
                }
            }
        }
        return Array(recent.sorted(by: Self.displayOrder).prefix(4))
    }
    @discardableResult func removeExpense(_ item: Expense) -> Bool {
        guard case .expense(var source)? = rows[item.id.uuidString]?.value else { return false }
        if source.repeatsMonthly {
            source.endsBefore = min(source.endsBefore ?? Int.max, BookDate.month(Date()))
            return set(item.id.uuidString, .expense(source))
        }
        return set(item.id.uuidString, .deleted)
    }
    func updateMonthly(_ item: Expense, title: String, cents: Int, day: Int, category: Category) -> Bool {
        guard case .expense(var source)? = rows[item.id.uuidString]?.value,
              let first = source.monthlyRates?.first, source.endsBefore == nil else { return false }
        let month = max(first.start, BookDate.month(Date()))
        source.revise(MonthlyRate(category: category, start: month, title: title, cents: cents, day: day))
        return set(source.id.uuidString, .expense(source))
    }
    var budget: Int { if case let .budget(v)? = rows["budget"]?.value { return v }; return 0 }
    var goal: Goal? { if case let .goal(v)? = rows["goal"]?.value { return v }; return nil }
    private func persist(_ next: Ledger, delta: Int? = nil) throws {
        if let cloud { try cloud.replaceRows(next, delta: delta); return }
        guard !failedLoad else { throw StoreError.storage }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(next)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: .atomic)
        #endif
        rows = next
    }
    @discardableResult func set(_ id: String, _ value: Content, delta: Int? = nil) -> Bool {
        set([(id, value)], delta: delta)
    }
    @discardableResult func set(_ changes: [(String, Content)], delta: Int? = nil) -> Bool {
        var next = rows
        var clock = rows.values.map { $0.clock }.max() ?? 0
        for (id, value) in changes {
            clock += 1
            next[id] = Entry(clock: clock, device: device, value: value)
        }
        do { try persist(next, delta: delta); Task { await sync() }; return true }
        catch { message = "Não foi possível salvar a alteração neste aparelho."; return false }
    }
    func backupSnapshot() throws -> Ledger {
        guard !failedLoad || cloud != nil else { throw BackupError.unavailable }
        return rows
    }

    func importBackup(_ backup: Ledger, expected: BackupPlan, useBackup: Bool) throws -> Int {
        guard !failedLoad || cloud != nil else { throw BackupError.unavailable }
        let plan = BackupPlan(local: rows, backup: backup)
        guard plan == expected else { throw BackupError.changed }
        let changes = plan.changes(useBackup: useBackup)
        guard !changes.isEmpty else { return 0 }
        var next = rows
        var clock = max(rows.values.map(\.clock).max() ?? 0, backup.values.map(\.clock).max() ?? 0)
        guard clock >= 0, clock < Backup.maxRevision - changes.count else { throw BackupError.invalid }
        for (id, value) in changes {
            clock += 1
            next[id] = Entry(clock: clock, device: device, value: value)
        }
        try persist(next)
        Task { await sync() }
        return changes.count
    }

    static func derive(_ data: Data, _ purpose: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: data), salt: Data("Jphinance 1".utf8), info: Data(purpose.utf8), outputByteCount: 32)
    }
    private func request(_ op: String, _ secret: Data, rev: Int? = nil, blob: Blob? = nil, endpoint override: URL? = nil) async throws -> Reply {
        guard let url = override ?? endpoint else { throw StoreError.invalid }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"; req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let token = Self.derive(secret, "login").withUnsafeBytes { Data($0).base64EncodedString() }
        req.httpBody = try JSONEncoder().encode(RequestBody(token: token, op: op, rev: rev, blob: blob))
        let (data, raw) = try await URLSession.shared.data(for: req)
        guard let response = raw as? HTTPURLResponse else { throw StoreError.invalid }
        if response.statusCode == 403 { throw StoreError.denied }
        guard response.statusCode == 200 else { throw StoreError.invalid }
        return try JSONDecoder().decode(Reply.self, from: data)
    }
    func pair(_ text: String) async -> Bool {
        guard !pairing, cloud == nil else { return false }
        pairing = true
        defer { pairing = false }
        while syncing {
            do { try await Task.sleep(nanoseconds: 100_000_000) }
            catch { return false }
        }
        guard let u = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), u.host?.isEmpty == false, u.scheme?.lowercased() == "https", u.user == nil, u.password == nil, u.query == nil, u.path == "/parear", let f = u.fragment, f.count == 43,
              let data = Data(base64Encoded: f.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="), data.count == 32 else {
            message = "Cole o link privado completo do Jphinance."; return false
        }
        var server = u
        server.path = "/sync"
        server.fragment = nil
        guard let nextEndpoint = server.url else {
            message = "O endereço do servidor no link é inválido."
            return false
        }
        do {
            let reply = try await request("get", data, endpoint: nextEndpoint)
            guard reply.rev != nil else { throw StoreError.invalid }
            if let blob = reply.blob {
                guard blob.data.count >= 16 else { throw StoreError.invalid }
                let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: blob.iv), ciphertext: blob.data.dropLast(16), tag: blob.data.suffix(16))
                _ = try JSONDecoder().decode(Ledger.self, from: AES.GCM.open(box, using: Self.derive(data, "vault")))
            }
            let connection = SyncConnection(secret: data, endpoint: nextEndpoint)
            try KeyStore.save(JSONEncoder().encode(connection))
            key = data
            endpoint = nextEndpoint
            connected = true
            pairing = false
            await sync()
            return true
        } catch { message = "Não foi possível conectar. Confira o link e a internet."; return false }
    }
    func sync() async {
        if let cloud {
            guard !cloud.syncing else { return }
            status = "Sincronizando…"
            do {
                try await cloud.synchronize()
                guard self.cloud === cloud else { return }
                if cloud.state.queue.contains(where: { $0.conflict != nil }) {
                    status = "Alterações para revisar"
                } else {
                    status = cloud.state.queue.isEmpty ? "Sincronizado" : "Sincronização pendente"
                }
            } catch {
                guard self.cloud === cloud else { return }
                if case CloudError.http(401) = error {
                    status = "Entre novamente na sua conta."
                } else {
                    status = "Salvo no aparelho · sincronização pendente"
                }
            }
            return
        }
        guard let key, !failedLoad, !pairing else { return }
        if syncing { pending = true; return }
        syncing = true; defer { syncing = false }
        status = "Sincronizando…"
        do {
            repeat {
                pending = false
                let remote = try await request("get", key)
                guard let rev = remote.rev else { throw StoreError.invalid }
                let aes = Self.derive(key, "vault")
                var other: Ledger = [:]
                if let b = remote.blob {
                    guard b.data.count >= 16 else { throw StoreError.invalid }
                    let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: b.iv), ciphertext: b.data.dropLast(16), tag: b.data.suffix(16))
                    other = try JSONDecoder().decode(Ledger.self, from: AES.GCM.open(box, using: aes))
                }
                let combined = rows.merging(other) { a, b in
                    a.clock == b.clock ? (a.device >= b.device ? a : b) : (a.clock > b.clock ? a : b)
                }
                guard cloud == nil else { return }
                if combined != rows { try persist(combined) }
                if combined != other {
                    let sealed = try AES.GCM.seal(JSONEncoder().encode(combined), using: aes)
                    let packet = Blob(iv: sealed.nonce.withUnsafeBytes { Data($0) }, data: sealed.ciphertext + sealed.tag)
                    let result = try await request("put", key, rev: rev, blob: packet)
                    if result.conflict == true { pending = true }
                    else if result.rev != rev + 1 { throw StoreError.invalid }
                }
            } while pending && !Task.isCancelled && cloud == nil
            if cloud == nil { status = "Sincronizado" }
        } catch {
            if cloud == nil { status = "Salvo localmente · sincronização pendente" }
        }
    }
}
