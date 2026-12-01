import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct BackupSettings: View {
    @EnvironmentObject private var store: Store
    @State private var choosingFile = false
    @State private var operation: BackupOperation?

    var body: some View {
        Panel {
            Label("Backup dos dados", systemImage: "externaldrive").font(.title3.bold())
            Text("Salve ou restaure seus dados com um arquivo protegido por senha, compatível com o Mac e o PWA.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Exportar backup") { operation = .export }
                Button("Importar backup") { choosingFile = true }
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let data = try file.read(upToCount: Backup.maxBytes + 1) ?? Data()
                guard data.count <= Backup.maxBytes else { throw BackupError.tooLarge }
                operation = .restore(data)
            } catch {
                store.message = (error as? BackupError)?.errorDescription ?? "Não foi possível ler o arquivo de backup."
            }
        }
        .sheet(item: $operation) { operation in
            BackupSheet(operation: operation).environmentObject(store)
        }
    }
}

private enum BackupOperation: Identifiable {
    case export, restore(Data)

    var isExport: Bool {
        if case .export = self { return true }
        return false
    }

    var id: Bool { isExport }
}

private struct BackupSheet: View {
    let operation: BackupOperation
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var decoded: Ledger?
    @State private var preview: BackupPlan?
    @State private var useBackup = false
    @State private var working = false
    @State private var error: String?

    private var canContinue: Bool {
        if let preview { return !preview.additions.isEmpty || (useBackup && !preview.conflicts.isEmpty) }
        if operation.isExport {
            return password.unicodeScalars.count >= Backup.minimumPasswordLength && password == confirmation
        }
        return !password.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(operation.isExport ? "Exportar backup" : "Importar backup").font(.title2.bold())
            if let preview {
                Text("Novos: \(preview.additions.count) · Iguais: \(preview.unchanged) · Conflitos: \(preview.conflicts.count)")
                if !preview.conflicts.isEmpty {
                    Picker("Registros em conflito", selection: $useBackup) {
                        Text("Manter os dados atuais").tag(false)
                        Text("Usar a versão do arquivo").tag(true)
                    }
                    Text("Usar a versão do arquivo pode excluir ou restaurar registros em conflito.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if preview.additions.isEmpty && (preview.conflicts.isEmpty || !useBackup) {
                    Text("Com a escolha atual, nenhum registro será alterado.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Text(operation.isExport
                     ? "Crie uma senha de pelo menos 8 caracteres e guarde-a para restaurar o backup."
                     : "Digite a senha usada para proteger o arquivo.")
                    .foregroundStyle(.secondary)
                SecureField("Senha do backup", text: $password).textFieldStyle(.roundedBorder)
                if operation.isExport {
                    SecureField("Confirme a senha", text: $confirmation).textFieldStyle(.roundedBorder)
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.disabled(working)
                Button(preview != nil ? "Importar dados" : operation.isExport ? "Salvar backup" : "Ver prévia") {
                    Task { await advance() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(working || !canContinue)
            }
        }
        .padding(24)
        .frame(width: 465)
        .interactiveDismissDisabled(working)
    }

    private func advance() async {
        guard !working, canContinue else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            if let decoded, let preview {
                let count = try store.importBackup(decoded, expected: preview, useBackup: useBackup)
                store.message = "Importação concluída. Registros alterados: \(count)."
                dismiss()
                return
            }
            let password = password
            switch operation {
            case .export:
                let rows = try store.backupSnapshot()
                let data = try await Task.detached(priority: .userInitiated) {
                    try Backup.encode(rows, password: password)
                }.value
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.json]
                panel.nameFieldStringValue = "Jphinance-backup-\(BookDate.stamp(Date())).json"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try data.write(to: url, options: .atomic)
                store.message = "Backup exportado."
                dismiss()
            case .restore(let data):
                let rows = try await Task.detached(priority: .userInitiated) {
                    try Backup.decode(data, password: password)
                }.value
                preview = BackupPlan(local: try store.backupSnapshot(), backup: rows)
                decoded = rows
                self.password = ""
            }
        } catch BackupError.changed {
            if let decoded { preview = BackupPlan(local: store.rows, backup: decoded) }
            useBackup = false
            error = BackupError.changed.errorDescription
        } catch {
            self.error = (error as? BackupError)?.errorDescription ?? "Não foi possível concluir a operação de backup."
        }
    }
}
