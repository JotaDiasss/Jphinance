import Foundation
import SwiftUI

struct CloudHead: Codable {
    let version: Int
    let key: String?
    let value: Content
    let lastDeletion: Int
}

struct CloudOperation: Codable, Identifiable {
    var id = UUID().uuidString.lowercased()
    let record: String
    let key: String
    let value: Content
    var goalDelta: Int?
    var base: Int?
    var dependsOn: String?
    var request: CloudPush?
    var sentValue: Content?
    var conflict: Conflict?

    enum Conflict: String, Codable { case version, balance }
}

struct CloudState: Codable {
    var cursor = 0
    var caughtUp = false
    var heads: [String: CloudHead] = [:]
    var queue: [CloudOperation] = []

    func rows(includePending: Bool = true) -> Ledger {
        var rows: Ledger = [:]
        for head in heads.values {
            if let key = head.key { rows[key] = Entry(clock: head.version, device: "cloud", value: head.value) }
        }
        if includePending {
            for (index, op) in queue.enumerated() where op.conflict != .balance {
                rows[op.key] = Entry(clock: cursor + index + 1, device: "local", value: op.value)
            }
        }
        return rows
    }

    mutating func append(record: String, key: String, value: Content, delta: Int? = nil) {
        let previous = queue.last { $0.record == record }
        queue.append(CloudOperation(record: record, key: key, value: value, goalDelta: delta,
                                    base: previous == nil ? heads[record]?.version ?? 0 : nil, dependsOn: previous?.id))
    }

    mutating func advance(record id: String, version: Int, content: CloudRecord?, operation: CloudOperation?,
                          deletion: Bool) {
        let previous = heads[id]
        if (previous?.version ?? 0) < version {
            heads[id] = CloudHead(version: version, key: content?.key ?? previous?.key ?? operation?.key,
                                  value: content?.value ?? .deleted, lastDeletion: deletion ? version : previous?.lastDeletion ?? 0)
        } else if deletion, let previous, previous.lastDeletion < version {
            heads[id] = CloudHead(version: previous.version, key: previous.key, value: previous.value, lastDeletion: version)
        }
        if let operation {
            queue.removeAll { $0.id == operation.id }
            for index in queue.indices where queue[index].dependsOn == operation.id {
                queue[index].dependsOn = nil
                queue[index].base = version
            }
        }
    }

    mutating func resolve(record: String, useLocal: Bool) throws {
        let related = queue.filter { $0.record == record }
        guard let conflict = related.first(where: { $0.conflict != nil }), let last = related.last else { return }
        if useLocal && conflict.conflict == .balance { throw CloudError.protocolError }
        queue.removeAll { $0.record == record }
        if useLocal { append(record: record, key: last.key, value: last.value) }
    }
}

@MainActor final class CloudSync: ObservableObject {
    @Published private(set) var state: CloudState
    @Published private(set) var session: CloudSession
    @Published private(set) var syncing = false
    var onRows: ((Ledger) -> Void)?

    private let api: CloudAPI
    private let cache: CloudStore
    private let keys: CloudKeys
    private let master: Data
    private var stopped = false

    init(api: CloudAPI, credentials: CloudCredentials, file: URL) throws {
        self.api = api
        cache = try CloudStore(url: file, origin: api.origin, user: credentials.session.user)
        state = try cache.load()
        keys = try CloudKeys(data: credentials.master)
        master = credentials.master
        session = credentials.session
    }

    private func save(_ next: CloudState) throws {
        guard !stopped else { throw CloudError.session }
        try cache.save(next)
        state = next
        onRows?(state.rows())
    }

    func replaceRows(_ next: Ledger, delta: Int? = nil) throws {
        let previous = state.rows()
        var updated = state
        // A migration or import can contain prior deposits and withdrawals.
        let keys = next.keys.sorted { left, right in
            let a = SavingsDeposit(key: left, entry: next[left]!)
            let b = SavingsDeposit(key: right, entry: next[right]!)
            if (a != nil) != (b != nil) { return a == nil }
            if let a, let b {
                if a.day != b.day { return a.day < b.day }
                if (a.cents > 0) != (b.cents > 0) { return a.cents > 0 }
            }
            return left < right
        }
        for key in keys {
            guard let entry = next[key], previous[key]?.value != entry.value else { continue }
            let record = self.keys.recordID(key)
            if entry.value != .deleted {
                let bytes = try JSONEncoder().encode(CloudRecord(key: key, value: entry.value))
                guard bytes.count + 16 <= 65_536 else { throw CloudError.envelopeSize }
            }
            updated.append(record: record, key: key, value: entry.value, delta: key == "goal" ? delta : nil)
        }
        if updated.queue.count != state.queue.count { try save(updated) }
    }

    func resolve(record: String, useLocal: Bool) throws {
        var next = state
        try next.resolve(record: record, useLocal: useLocal)
        try save(next)
    }

    func copyLocal(_ local: Ledger) throws -> Int {
        guard state.caughtUp else { throw CloudError.protocolError }
        let pending = Set(state.queue.map(\.record))
        var rows = state.rows()
        var count = 0
        for (key, entry) in local {
            let record = keys.recordID(key)
            if state.heads[record] == nil && !pending.contains(record) {
                rows[key] = entry
                count += 1
            }
        }
        try replaceRows(rows)
        return count
    }

    func renew(_ session: CloudSession) throws {
        guard self.session.user == session.user, !stopped else { throw CloudError.session }
        try CloudCredentials(session: session, master: master).save(origin: api.origin)
        self.session = session
    }

    func stop() throws {
        try CloudCredentials.remove(origin: api.origin)
        stopped = true
    }

    private func token() async throws -> String {
        if session.expires > Date().timeIntervalSince1970 + 60 { return session.access }
        let refresh = session.refresh
        let renewed = try await api.refresh(refresh)
        if refresh == session.refresh { try renew(renewed) }
        return session.access
    }

    private func pull(_ token: String) async throws -> Bool {
        for _ in 0..<40 {
            let cursor = state.cursor
            let page = try await api.pull(token, cursor: cursor)
            guard page.next_cursor == cursor + page.changes.count, !page.has_more || !page.changes.isEmpty else {
                throw CloudError.protocolError
            }
            var next = state
            for (index, change) in page.changes.enumerated() {
                guard change.version == cursor + index + 1 else { throw CloudError.protocolError }
                let op = next.queue.first { $0.id == change.operation_id }
                let record = change.deleted ? nil : try keys.open(change, user: session.user)
                next.advance(record: change.record_id, version: change.version, content: record, operation: op,
                             deletion: change.deleted)
            }
            next.cursor = page.next_cursor
            next.caughtUp = !page.has_more
            if !page.changes.isEmpty || state.caughtUp != next.caughtUp { try save(next) }
            if !page.has_more { return true }
        }
        return false
    }

    private func prepare(_ index: Int) throws {
        let op = state.queue[index]
        guard op.request == nil, let base = op.base else { return }
        var next = state
        var proposed = op.value
        var expected: Int?
        var version = base

        if let delta = op.goalDelta {
            if case .goal(var current)? = state.heads[op.record]?.value, case .goal(var original) = op.value,
               (state.heads[op.record]?.lastDeletion ?? 0) <= base {
                // A concurrent change to the target or deadline needs a choice. Additions to the same goal can merge.
                let saved = current.saved
                original.saved = 0
                current.saved = 0
                if current != original {
                    next.queue[index].conflict = .version
                } else {
                    let (balance, overflow) = saved.addingReportingOverflow(delta)
                    if overflow || balance < 0 {
                        next.queue[index].conflict = .balance
                    } else {
                        current.saved = balance
                        proposed = .goal(current)
                        version = state.heads[op.record]?.version ?? base
                        expected = state.cursor
                    }
                }
            } else {
                next.queue[index].conflict = .version
            }
        } else if case .budget(let cents) = op.value, cents < 0,
                  let movement = SavingsDeposit(key: op.key, entry: Entry(clock: 0, device: "", value: op.value)) {
            let balance = state.rows(includePending: false).compactMap { SavingsDeposit(key: $0.key, entry: $0.value) }
                .filter { $0.box == movement.box }.reduce(0) { $0 + $1.cents }
            if cents == Int.min || balance < -cents { next.queue[index].conflict = .balance }
            else { expected = state.cursor }
        }
        if next.queue[index].conflict == nil {
            let packet = proposed == .deleted ? nil : try keys.seal(
                CloudRecord(key: op.key, value: proposed), user: session.user, recordID: op.record, operation: op.id
            )
            next.queue[index].request = CloudPush(
                p_operation_id: op.id, p_record_id: op.record, p_base_version: version, p_deleted: proposed == .deleted,
                p_nonce: packet?.0, p_ciphertext: packet?.1, p_expected_cursor: expected
            )
            next.queue[index].sentValue = proposed
        }
        try save(next)
    }

    private func send(_ id: String, token: String) async throws -> Bool {
        guard let index = state.queue.firstIndex(where: { $0.id == id }) else { return true }
        try prepare(index)
        let op = state.queue[index]
        guard let request = op.request, let sent = op.sentValue else { return true }
        let response = try await api.push(token, operation: request)
        guard let index = state.queue.firstIndex(where: { $0.id == id }) else { return true }
        var next = state
        switch response.status {
        case "applied":
            guard let version = response.version, version > 0 else { throw CloudError.protocolError }
            next.advance(record: op.record, version: version, content: CloudRecord(key: op.key, value: sent),
                         operation: op, deletion: sent == .deleted)
        case "refresh_required":
            next.queue[index].request = nil
            next.queue[index].sentValue = nil
        case "conflict":
            if let current = response.current {
                guard current.record_id == op.record else { throw CloudError.protocolError }
                let record = current.deleted ? nil : try keys.open(current, user: session.user)
                next.advance(record: op.record, version: current.version, content: record, operation: nil,
                             deletion: current.deleted)
            } else {
                next.heads.removeValue(forKey: op.record)
            }
            next.queue[index].conflict = .version
        default: throw CloudError.protocolError
        }
        try save(next)
        if response.status == "conflict" { return true }
        return try await pull(token)
    }

    func synchronize() async throws {
        guard !syncing, !stopped else { return }
        syncing = true
        defer { syncing = false }
        let token = try await token()
        guard try await pull(token) else { return }
        for _ in 0..<200 where !Task.isCancelled && !stopped {
            guard let next = state.queue.first(where: { $0.conflict == nil && $0.dependsOn == nil }),
                  try await send(next.id, token: token) else { break }
        }
    }
}
