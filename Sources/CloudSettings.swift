import SwiftUI

struct CloudSettings: View {
    let api: CloudAPI
    @EnvironmentObject private var store: Store
    @State private var sheet: AccountStep?
    @State private var draft: Draft?
    @State private var proposal: (code: String, master: Data, request: CloudVaultRequest)?
    @State private var notice: String?

    private struct Draft {
        let session: CloudSession
        var vault: CloudVault
    }

    var body: some View {
        SettingsCard("Conta", icon: "person.crop.circle") {
            if let draft {
                Text(draft.session.email).fontWeight(.medium).textSelection(.enabled)
                if let notice { Text(notice).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                SettingsActions {
                    Button(draft.vault.status == "setup_required" ? "Criar cofre" : "Desbloquear cofre") {
                        prepareVault(draft)
                    }
                    .buttonStyle(SettingsButtonStyle(primary: true))
                    Button("Cancelar entrada") {
                        self.draft = nil
                        proposal = nil
                        notice = nil
                    }
                }
            } else if let cloud = store.cloud {
                Text(cloud.session.email).fontWeight(.medium).textSelection(.enabled)
                Spacer(minLength: 0)
                SettingsActions {
                    Button("Renovar sessão") { sheet = .login }
                    Button("Sair da conta") {
                        Task {
                            do { try await store.endCloud() }
                            catch { store.message = error.localizedDescription }
                        }
                    }
                }
            } else {
                Text("Entre para usar o mesmo cofre no Mac e no iPhone.")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                SettingsActions {
                    Button("Entrar") { sheet = .login }
                        .buttonStyle(SettingsButtonStyle(primary: true))
                    Button("Criar conta") { sheet = .signup }
                    Button("Confirmar e-mail") { sheet = .confirm }
                    Button("Esqueci minha senha") { sheet = .recover }
                }
            }
        }
        .sheet(item: $sheet) { step in
            CloudAccountForm(api: api, start: step, email: store.cloud?.session.email ?? "",
                             recoveryCode: proposal?.code, open: open, finishVault: finishVault)
        }
    }

    private func prepareVault(_ draft: Draft) {
        if draft.vault.status == "setup_required" {
            do {
                if proposal == nil { proposal = try CloudKeys.create(user: draft.session.user) }
                sheet = .createVault
            } catch { store.message = error.localizedDescription }
        } else {
            sheet = .unlock
        }
    }

    private func open(_ session: CloudSession) async throws {
        if let current = store.cloud {
            guard current.session.user == session.user else { throw CloudError.session }
            try current.renew(session)
            Task { await store.sync() }
            return
        }
        let vault = try await api.vault(session.access)
        guard ["ready", "setup_required"].contains(vault.status) else { throw CloudError.protocolError }
        notice = nil
        draft = Draft(session: session, vault: vault)
    }

    private func finishVault(_ step: AccountStep, code: String) async throws {
        guard let draft else { throw CloudError.session }
        let master: Data
        if step == .createVault {
            guard let proposal else { throw CloudError.session }
            let reply = try await api.vault(draft.session.access, envelope: proposal.request)
            guard reply.status == "ready" else { throw CloudError.protocolError }
            guard reply.salt == proposal.request.p_salt, reply.nonce == proposal.request.p_nonce,
                  reply.wrapped_key == proposal.request.p_wrapped_key else {
                self.draft?.vault = reply
                self.proposal = nil
                notice = "Outro aparelho criou o cofre. Use o código dele para desbloquear."
                return
            }
            master = proposal.master
        } else {
            master = try CloudKeys.unlock(user: draft.session.user, envelope: draft.vault, code: code)
        }
        try store.startCloud(draft.session, master: master)
        self.draft = nil
        self.proposal = nil
        notice = nil
    }
}

private enum AccountStep: String, Identifiable {
    case login, signup, confirm, recover, reset, resetComplete, unlock, createVault

    var id: String { rawValue }

    var title: String {
        switch self {
        case .login: return "Entrar no Jphinance"
        case .signup: return "Criar conta"
        case .confirm: return "Confirme seu e-mail"
        case .recover: return "Recuperar senha"
        case .reset: return "Escolha uma nova senha"
        case .resetComplete: return "Senha redefinida"
        case .unlock: return "Desbloquear cofre"
        case .createVault: return "Código de recuperação"
        }
    }

    var icon: String {
        switch self {
        case .login: return "person.crop.circle"
        case .signup: return "person.crop.circle.badge.plus"
        case .confirm, .recover: return "envelope"
        case .reset: return "lock.rotation"
        case .resetComplete: return "checkmark.circle"
        case .unlock: return "lock.open"
        case .createVault: return "key"
        }
    }

    var action: String {
        switch self {
        case .login, .resetComplete: return "Entrar"
        case .signup: return "Criar conta"
        case .confirm: return "Confirmar e-mail"
        case .recover: return "Enviar e-mail"
        case .reset: return "Salvar nova senha"
        case .unlock: return "Desbloquear"
        case .createVault: return "Guardei o código"
        }
    }
}

private struct CloudAccountForm: View {
    let api: CloudAPI
    let recoveryCode: String?
    let open: (CloudSession) async throws -> Void
    let finishVault: (AccountStep, String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var step: AccountStep
    @State private var email: String
    @State private var password = ""
    @State private var confirmation = ""
    @State private var code = ""
    @State private var sentVerificationEmail = false
    @State private var recoveryProof: CloudSession?
    @State private var working = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case email, password, confirmation, code }

    init(api: CloudAPI, start: AccountStep, email: String, recoveryCode: String?,
         open: @escaping (CloudSession) async throws -> Void,
         finishVault: @escaping (AccountStep, String) async throws -> Void) {
        self.api = api
        self.recoveryCode = recoveryCode
        self.open = open
        self.finishVault = finishVault
        _step = State(initialValue: start)
        _email = State(initialValue: email)
    }

    private var emailAddress: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var proofText: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var emailIsValid: Bool { emailAddress.contains("@") && !emailAddress.contains(where: \.isWhitespace) }
    private var passwordIsValid: Bool { password.count >= 8 && password == confirmation }

    private var canSubmit: Bool {
        switch step {
        case .login: return emailIsValid && !password.isEmpty
        case .signup: return emailIsValid && passwordIsValid
        case .confirm: return emailIsValid && !proofText.isEmpty
        case .recover: return emailIsValid
        case .reset: return emailIsValid && passwordIsValid && (recoveryProof != nil || !proofText.isEmpty)
        case .resetComplete: return true
        case .unlock: return !proofText.isEmpty
        case .createVault: return recoveryCode != nil
        }
    }

    private var subtitle: String {
        switch step {
        case .login: return "Abra seu cofre e continue de onde parou."
        case .signup: return "Use seu e-mail para criar um cofre que você possa abrir nos dois aparelhos."
        case .confirm:
            return sentVerificationEmail
                ? "Se a conta for nova, você receberá um e-mail em \(emailAddress). Clique em ‘Confirm email address’, volte aqui e entre. Se já confirmou a conta, nenhum novo e-mail será enviado; escolha ‘Já confirmei meu e-mail’ e use a senha do primeiro cadastro."
                : "Se você já clicou no botão do e-mail, escolha ‘Já confirmei meu e-mail’ e entre com sua senha."
        case .recover: return "Informe o e-mail da conta para pedir um link ou código de recuperação."
        case .reset:
            return recoveryProof == nil
                ? "Se \(emailAddress) estiver cadastrado, você receberá o e-mail de recuperação."
                : "E-mail verificado. Agora você pode salvar a nova senha."
        case .resetComplete: return "Entre com a nova senha para abrir sua conta."
        case .unlock: return "Digite o código que guardou quando criou o cofre."
        case .createVault: return "Guarde este código. Você vai precisar dele para abrir o cofre em outro aparelho."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                fields
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .disabled(working)
            footer
        }
        .padding(26)
        .frame(width: 474)
        .interactiveDismissDisabled(working)
        .onAppear { focusInput() }
        .onChange(of: step) { _ in focusInput() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: step.icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.mintLeaf)
                .frame(width: 46, height: 46)
                .background(Color.mintLeaf.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                if step == .recover || step == .reset {
                    Text(step == .recover ? "Etapa 1 de 2 · Solicitar e-mail" : "Etapa 2 de 2 · Redefinir senha")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.mintLeaf)
                }
                Text(step.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var fields: some View {
        switch step {
        case .login:
            emailField
            AccountPasswordField(title: "Senha", text: $password).focused($focus, equals: .password)
            formLink("Esqueci minha senha") { go(to: .recover) }
        case .signup:
            emailField
            newPasswordFields
        case .confirm:
            if !sentVerificationEmail { emailField }
            emailProofField
            formLink("Já confirmei meu e-mail") { go(to: .login) }
        case .recover:
            emailField
            formLink("Já tenho o e-mail de recuperação") { go(to: .reset) }.disabled(!emailIsValid)
        case .reset:
            if recoveryProof == nil { emailProofField }
            newPasswordFields
        case .unlock:
            AccountInput("Código de recuperação do cofre") {
                SecureField("JP1-…", text: $code)
                    .accessibilityLabel("Código de recuperação do cofre")
                    .focused($focus, equals: .code)
            }
        case .createVault:
            if let recoveryCode {
                Text(recoveryCode)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            }
        case .resetComplete:
            EmptyView()
        }
    }

    private var emailField: some View {
        AccountInput("E-mail") {
            TextField("", text: $email, prompt: Text("voce@exemplo.com").foregroundColor(.secondary))
                .accessibilityLabel("E-mail")
                .focused($focus, equals: .email)
        }
    }

    private var emailProofField: some View {
        VStack(alignment: .leading, spacing: 7) {
            AccountInput("Código ou link do e-mail") {
                SecureField("Cole ou digite aqui", text: $code)
                    .accessibilityLabel("Código ou link do e-mail")
                    .focused($focus, equals: .code)
            }
            Text("Se recebeu apenas um botão, clique nele para confirmar e depois volte para entrar. Para confirmar aqui, copie o endereço original do botão antes de abri-lo.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var newPasswordFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            AccountPasswordField(title: step == .reset ? "Nova senha" : "Senha", text: $password)
                .focused($focus, equals: .password)
            AccountPasswordField(title: "Confirme a senha", text: $confirmation)
                .focused($focus, equals: .confirmation)
            if !confirmation.isEmpty && password != confirmation {
                Text("As senhas precisam ser iguais.").font(.caption).foregroundStyle(.orange)
            } else {
                Text("Use pelo menos 8 caracteres.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if step == .reset {
                Button("Voltar") { go(to: .recover) }
                    .frame(width: 84)
                    .disabled(working)
            }
            Spacer(minLength: 0)
            if working { ProgressView().controlSize(.small).accessibilityLabel("Processando") }
            Button(step == .resetComplete ? "Fechar" : "Cancelar", role: .cancel) { dismiss() }
                .frame(width: 92)
                .disabled(working)
            Button(step.action) { submit() }
                .buttonStyle(SettingsButtonStyle(primary: true))
                .frame(width: 156)
                .keyboardShortcut(.defaultAction)
                .disabled(working || !canSubmit)
        }
        .buttonStyle(SettingsButtonStyle())
    }

    private func formLink(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(Color.mintLeaf)
        }
        .buttonStyle(.link)
    }

    private func focusInput() {
        switch step {
        case .login, .signup, .recover: focus = .email
        case .confirm: focus = sentVerificationEmail ? .code : .email
        case .reset: focus = recoveryProof != nil ? .password : .code
        case .unlock: focus = .code
        case .resetComplete, .createVault: focus = nil
        }
    }

    private func go(to next: AccountStep) {
        password = ""
        confirmation = ""
        code = ""
        recoveryProof = nil
        error = nil
        step = next
    }

    private func submit() {
        guard canSubmit, !working else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                switch step {
                case .login:
                    try await open(api.signIn(email: emailAddress, password: password))
                    dismiss()
                case .signup:
                    try await api.signUp(email: emailAddress, password: password)
                    email = emailAddress
                    sentVerificationEmail = true
                    go(to: .confirm)
                case .confirm:
                    try await open(api.confirm(email: emailAddress, token: proofText))
                    dismiss()
                case .recover:
                    try await api.recover(email: emailAddress)
                    email = emailAddress
                    go(to: .reset)
                case .reset:
                    if recoveryProof == nil {
                        recoveryProof = try await api.verifyRecovery(email: emailAddress, token: proofText)
                        code = ""
                    }
                    guard let recoveryProof else { throw CloudError.session }
                    do {
                        try await api.updatePassword(password, with: recoveryProof)
                    } catch CloudError.http(let status) where status == 401 || status == 403 {
                        self.recoveryProof = nil
                        focus = .code
                        self.error = "A verificação expirou. Volte e solicite um novo e-mail."
                        return
                    }
                    go(to: .resetComplete)
                case .resetComplete:
                    go(to: .login)
                case .unlock, .createVault:
                    try await finishVault(step, proofText)
                    dismiss()
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct AccountInput<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.semibold))
            content.textFieldStyle(.plain)
                .padding(.horizontal, 11)
                .frame(height: 37)
                .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.11))
                        .allowsHitTesting(false)
                }
        }
    }
}

private struct AccountPasswordField: View {
    let title: String
    @Binding var text: String
    @State private var visible = false

    private var fieldName: String {
        title == "Confirme a senha" ? "confirmação da senha" : title.lowercased()
    }

    var body: some View {
        AccountInput(title) {
            HStack(spacing: 8) {
                Group {
                    if visible { TextField("Digite a senha", text: $text) }
                    else { SecureField("Digite a senha", text: $text) }
                }
                .accessibilityLabel(title)
                Button {
                    visible.toggle()
                } label: {
                    Image(systemName: visible ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(visible ? "Ocultar " + fieldName : "Mostrar " + fieldName)
            }
        }
    }
}

struct CloudSyncSettings: View {
    @EnvironmentObject private var store: Store
    @ObservedObject var cloud: CloudSync

    var body: some View {
        Text(store.status).foregroundStyle(.secondary)
        if !cloud.state.queue.isEmpty { Text("Alterações pendentes: \(cloud.state.queue.count)").font(.callout) }
        let conflicts = cloud.state.queue.filter { $0.conflict != nil }
        if !conflicts.isEmpty {
            DisclosureGroup("Revisar conflitos (\(conflicts.count))") {
                ForEach(conflicts) { pending in
                    Divider()
                    Text(describe(pending.value)).font(.headline)
                    Text(pending.conflict == .balance ? "Saldo insuficiente após sincronizar os outros aparelhos."
                         : "Na conta: " + describe(cloud.state.heads[pending.record]?.value))
                    SettingsActions {
                        Button("Usar versão da conta") { resolve(pending.record, local: false) }
                        if pending.conflict != .balance {
                            Button("Enviar minha versão") { resolve(pending.record, local: true) }
                        }
                    }
                }
            }
        }
        Spacer(minLength: 0)
        SettingsActions {
            Button("Sincronizar agora") { Task { await store.sync() } }.disabled(cloud.syncing)
            Button("Copiar dados locais") {
                Task {
                    do {
                        let count = try await store.copyLocalToCloud()
                        store.message = "Registros locais novos preparados para sincronização: \(count)."
                    } catch { store.message = error.localizedDescription }
                }
            }
            .disabled(cloud.syncing)
        }
    }

    private func resolve(_ record: String, local: Bool) {
        do {
            try cloud.resolve(record: record, useLocal: local)
            Task { await store.sync() }
        } catch { store.message = error.localizedDescription }
    }

    private func describe(_ content: Content?) -> String {
        switch content {
        case .expense(let expense): return expense.title + " · " + money(expense.cents)
        case .goal(let goal): return goal.title + " · " + money(goal.saved)
        case .budget(let cents): return money(cents)
        case .deleted, nil: return "Registro excluído"
        }
    }
}
