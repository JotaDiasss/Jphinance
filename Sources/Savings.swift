import SwiftUI

// Existing clients preserve integer ledger entries; only the exact key "budget" is the monthly budget.
// Each deposit has its own key so concurrent deposits merge independently.
struct SavingsDeposit: Identifiable {
    let id: String
    let box: String
    let day: Int
    let cents: Int

    static func key(box: String, date: Date) -> String {
        let name = Data(box.precomposedStringWithCanonicalMapping.utf8).base64EncodedString()
        return "savings.v1:\(UUID().uuidString):\(BookDate.stamp(date)):\(name)"
    }

    init?(key: String, entry: Entry) {
        guard key.hasPrefix("savings.v1:"), case .budget(let amount) = entry.value, amount != 0 else { return nil }
        let parts = key.split(separator: ":")
        guard parts.count == 4, UUID(uuidString: String(parts[1])) != nil,
              let day = Int(parts[2]), (1...12).contains(day / 100 % 100), (1...31).contains(day % 100),
              let bytes = Data(base64Encoded: String(parts[3])), let name = String(data: bytes, encoding: .utf8),
              !name.isEmpty else { return nil }
        self.id = key; self.box = name; self.day = day; self.cents = amount
    }
}

private struct SavingsBalances {
    let groups: [String: [SavingsDeposit]]
    let names: [String]
    let total: Int

    init(rows: Ledger) {
        let deposits = rows.compactMap { SavingsDeposit(key: $0.key, entry: $0.value) }.sorted {
            $0.day == $1.day ? $0.id < $1.id : $0.day > $1.day
        }
        let grouped = Dictionary(grouping: deposits, by: \.box)
        groups = grouped
        names = grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        total = deposits.reduce(0) { $0 + $1.cents }
    }
}

struct SavingsSummary: View {
    let open: () -> Void
    @EnvironmentObject private var store: Store
    var body: some View {
        let balances = SavingsBalances(rows: store.rows)
        return Panel {
            Label("Caixinhas", systemImage: "archivebox").font(.headline).foregroundStyle(Color.mintLeaf)
            VStack(alignment: .leading, spacing: 3) {
                Text("Total guardado").font(.caption).foregroundStyle(.secondary)
                Text(money(balances.total)).font(.title2.bold().monospacedDigit())
            }
            ForEach(balances.names.prefix(3), id: \.self) { name in
                HStack {
                    Text(name).lineLimit(2)
                    Spacer()
                    Text(money(balances.groups[name, default: []].reduce(0) { $0 + $1.cents })).monospacedDigit()
                }
            }
            Button("Abrir caixinhas", action: open)
        }
    }
}

enum FundAction: String, Identifiable {
    case deposit = "Guardar dinheiro", withdraw = "Retirar dinheiro"
    var id: Self { self }
}

enum FundDestination { case newBox, box(String), goal }

struct FundActions: View {
    let balance: Int
    let deposit: () -> Void
    let withdraw: () -> Void
    let edit: () -> Void
    let remove: () -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            Button(action: deposit) {
                Text("Guardar dinheiro").frame(maxWidth: .infinity).frame(height: 30)
            }
            Button(action: withdraw) {
                Text("Retirar dinheiro").frame(maxWidth: .infinity).frame(height: 30)
            }.disabled(balance <= 0)
            Button(action: edit) {
                Text("Editar").frame(maxWidth: .infinity).frame(height: 30)
            }
            Button(role: .destructive, action: remove) {
                Text("Excluir").foregroundStyle(.red).frame(maxWidth: .infinity).frame(height: 30)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .buttonStyle(FinanceButtonStyle())
    }
}

private enum BoxSheet: Identifiable {
    case movement(FundAction, String?), rename(String)
    var id: String {
        switch self {
        case let .movement(action, name): return action.rawValue + (name ?? "")
        case let .rename(name): return "editar:" + name
        }
    }
}

struct SavingsPage: View {
    @EnvironmentObject private var store: Store
    @State private var sheet: BoxSheet?
    @State private var pendingDelete: String?

    var body: some View {
        let balances = SavingsBalances(rows: store.rows)
        VStack(alignment: .leading, spacing: 18) {
            Panel {
                Label("Total guardado", systemImage: "archivebox.fill").foregroundStyle(Color.mintLeaf)
                Text(money(balances.total)).font(.system(size: 36, weight: .semibold, design: .rounded)).monospacedDigit()
                Button { sheet = .movement(.deposit, nil) } label: { Label("Nova caixinha", systemImage: "plus") }
                    .buttonStyle(FinanceButtonStyle(appearance: .primary))
            }
            if balances.names.isEmpty {
                Text("Registre um valor para começar sua primeira caixinha.").foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), alignment: .top)], spacing: 18) {
                ForEach(balances.names, id: \.self) { name in
                    boxCard(name, items: balances.groups[name, default: []])
                }
            }
        }
        .sheet(item: $sheet) { route in
            switch route {
            case let .movement(action, name):
                MovementEditor(action: action, destination: name.map(FundDestination.box) ?? .newBox)
                    .environmentObject(store)
            case let .rename(name): BoxNameEditor(original: name).environmentObject(store)
            }
        }
        .confirmationDialog("Excluir caixinha?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { name in
            Button("Excluir caixinha", role: .destructive) {
                let items = SavingsBalances(rows: store.rows).groups[name, default: []]
                store.set(items.map { ($0.id, Content.deleted) })
            }
            Button("Cancelar", role: .cancel) {}
        } message: { name in Text("A caixinha \(name) e seu histórico serão excluídos.") }
    }

    private func boxCard(_ name: String, items: [SavingsDeposit]) -> some View {
        let balance = items.reduce(0) { $0 + $1.cents }
        return Panel {
            Label(name, systemImage: "archivebox")
                .font(.headline).lineLimit(1).help(name)
            Text(money(balance))
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Divider()
            FundActions(balance: balance, deposit: { sheet = .movement(.deposit, name) },
                        withdraw: { sheet = .movement(.withdraw, name) },
                        edit: { sheet = .rename(name) }, remove: { pendingDelete = name })
            DisclosureGroup("Histórico") {
                ForEach(items) { item in
                    HStack {
                        Text(BookDate.date(in: item.day / 100, day: item.day % 100), format: .dateTime.day().month(.wide).year())
                        Spacer()
                        Text(money(item.cents)).monospacedDigit()
                    }
                }
            }
        }
    }
}

struct MovementEditor: View {
    let action: FundAction
    let destination: FundDestination
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var amount = "0,00"
    @State private var day = Date()
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(action.rawValue).font(.title2.bold())
            switch destination {
            case .newBox: TextField("Nome da caixinha", text: $name)
            case let .box(box): Text(box).foregroundStyle(.secondary)
            case .goal: Text(store.goal?.title ?? "Meta").foregroundStyle(.secondary)
            }
            BankAmountField("Valor (R$)", text: $amount)
            if case .goal = destination {} else {
                LedgerDateField(date: $day, dueDay: .constant(1), monthlyDay: false)
            }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action == .deposit ? "Guardar" : "Retirar", action: save)
                    .keyboardShortcut(.defaultAction).buttonStyle(FinanceButtonStyle(appearance: .primary))
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(minWidth: 360)
    }

    private func save() {
        guard let value = amountInCents(amount), value > 0 else { error = "Informe um valor maior que zero."; return }
        let delta = action == .deposit ? value : -value
        let ok: Bool
        switch destination {
        case .goal:
            guard var goal = store.goal else { error = "Esta meta foi excluída."; return }
            guard action != .withdraw || value <= goal.saved else { error = "Saldo insuficiente."; return }
            guard goal.saved <= Int.max - value || action == .withdraw else { error = "Valor muito alto."; return }
            goal.saved += delta
            ok = store.set("goal", .goal(goal))
        case .newBox, .box:
            let balances = SavingsBalances(rows: store.rows)
            let box: String
            if case let .box(existing) = destination {
                guard let items = balances.groups[existing] else { error = "Esta caixinha foi excluída."; return }
                guard action != .withdraw || value <= items.reduce(0, { $0 + $1.cents }) else { error = "Saldo insuficiente."; return }
                box = existing
            } else {
                box = name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
                guard !box.isEmpty, box.count <= 64 else { error = "Use um nome de até 64 caracteres."; return }
                guard !balances.names.contains(where: { $0.caseInsensitiveCompare(box) == .orderedSame }) else {
                    error = "Já existe uma caixinha com esse nome."; return
                }
            }
            ok = store.set(SavingsDeposit.key(box: box, date: day), .budget(delta))
        }
        if ok { dismiss() } else { error = "Não foi possível salvar a alteração." }
    }
}

private struct BoxNameEditor: View {
    let original: String
    @State private var name: String
    @State private var error = ""
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    init(original: String) { self.original = original; _name = State(initialValue: original) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Editar caixinha").font(.title2.bold())
            TextField("Nome da caixinha", text: $name)
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Salvar") { save() }.keyboardShortcut(.defaultAction)
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(minWidth: 360)
    }

    private func save() {
        let newName = name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !newName.isEmpty, newName.count <= 64 else { error = "Use um nome de até 64 caracteres."; return }
        let balances = SavingsBalances(rows: store.rows)
        guard let items = balances.groups[original] else { error = "Esta caixinha foi excluída."; return }
        if newName == original { dismiss(); return }
        guard !balances.names.contains(where: { $0 != original && $0.caseInsensitiveCompare(newName) == .orderedSame }) else {
            error = "Já existe uma caixinha com esse nome."; return
        }
        let suffix = Data(newName.utf8).base64EncodedString()
        var changes: [(String, Content)] = []
        for item in items {
            let prefix = item.id.split(separator: ":").dropLast().joined(separator: ":")
            changes.append((item.id, .deleted))
            changes.append((prefix + ":" + suffix, .budget(item.cents)))
        }
        if store.set(changes) { dismiss() } else { error = "Não foi possível editar a caixinha." }
    }
}
