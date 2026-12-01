import Foundation

struct CloudVaultRequest: Encodable {
    let p_salt: Data
    let p_nonce: Data
    let p_wrapped_key: Data
}

struct CloudVault: Codable {
    let status: String
    let created: Bool?
    let crypto_version: Int?
    let salt: Data?
    let nonce: Data?
    let wrapped_key: Data?
}

struct CloudChange: Codable {
    let version: Int
    let operation_id: String
    let record_id: String
    let deleted: Bool
    let nonce: Data?
    let ciphertext: Data?
}

struct CloudPage: Decodable {
    let changes: [CloudChange]
    let next_cursor: Int
    let has_more: Bool
}

struct CloudPush: Codable {
    let p_operation_id: String
    let p_record_id: String
    let p_base_version: Int
    let p_deleted: Bool
    let p_nonce: Data?
    let p_ciphertext: Data?
    let p_expected_cursor: Int?
}

struct CloudPushReply: Decodable {
    let status: String
    let version: Int?
    let current: CloudChange?
}

struct CloudSession: Codable {
    let user: String
    let email: String
    let access: String
    let refresh: String
    let expires: Double

    fileprivate init(_ reply: CloudAuthReply) {
        user = reply.user.id.uuidString.lowercased()
        email = reply.user.email
        access = reply.access_token
        refresh = reply.refresh_token
        expires = reply.expires_at ?? Date().timeIntervalSince1970 + reply.expires_in
    }
}

private struct AuthFailure: Decodable {
    let error_code: String?
    let code: String?
}

private struct CloudAuthReply: Decodable {
    struct User: Decodable {
        let id: UUID
        let email: String
    }
    let user: User
    let access_token: String
    let refresh_token: String
    let expires_in: Double
    let expires_at: Double?
}

private final class NoCloudRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum CloudEmailError: LocalizedError {
    case invalidLink, emailMismatch, emailNotConfirmed, deliveryUnavailable, expiredLink, invalidCredentials

    var errorDescription: String? {
        switch self {
        case .invalidLink: return "Use o código ou o link original do e-mail do Jphinance."
        case .emailMismatch: return "O e-mail da verificação é diferente do informado."
        case .emailNotConfirmed: return "Confirme seu e-mail antes de entrar."
        case .deliveryUnavailable: return "Este e-mail não pode receber mensagens do piloto. Use o e-mail da sua conta Supabase."
        case .expiredLink: return "O link ou código expirou ou já foi usado. Peça um novo e-mail."
        case .invalidCredentials: return "Confira o e-mail e a senha ou use a recuperação de senha."
        }
    }
}

struct CloudAPI {
    let origin: URL
    let key: String

    static func bundled(_ bundle: Bundle = .main) -> CloudAPI? {
        guard let url = bundle.object(forInfoDictionaryKey: "JphinanceSupabaseURL") as? String,
              let key = bundle.object(forInfoDictionaryKey: "JphinanceSupabasePublishableKey") as? String else { return nil }
        return try? CloudAPI(url: url, key: key)
    }

    init(url: String, key: String) throws {
        guard let url = URLComponents(string: url), let origin = url.url,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(url.host ?? "")),
              url.host?.isEmpty == false, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["", "/"].contains(url.path), key.hasPrefix("sb_publishable_") else { throw CloudError.configuration }
        self.origin = origin
        self.key = key
    }

    private func data<T: Encodable>(_ path: String, body: T, token: String? = nil, method: String = "POST") async throws -> Data {
        guard let url = URL(string: path, relativeTo: origin)?.absoluteURL else { throw CloudError.configuration }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "apikey")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(body)
        let (bytes, response) = try await URLSession.shared.data(for: request, delegate: NoCloudRedirects())
        guard let response = response as? HTTPURLResponse, response.url == url else { throw CloudError.protocolError }
        guard (200...299).contains(response.statusCode) else {
            if path.hasPrefix("/auth/v1/") {
                let failure = try? JSONDecoder().decode(AuthFailure.self, from: bytes)
                switch failure?.error_code ?? failure?.code {
                case "email_not_confirmed": throw CloudEmailError.emailNotConfirmed
                case "email_address_not_authorized": throw CloudEmailError.deliveryUnavailable
                case "otp_expired": throw CloudEmailError.expiredLink
                case "invalid_credentials": throw CloudEmailError.invalidCredentials
                default: break
                }
            }
            throw CloudError.http(response.statusCode)
        }
        return bytes
    }

    private func auth(_ path: String, _ body: [String: String]) async throws -> CloudSession {
        let result = try await data("/auth/v1/" + path, body: body)
        return CloudSession(try JSONDecoder().decode(CloudAuthReply.self, from: result))
    }

    func signUp(email: String, password: String) async throws {
        _ = try await data("/auth/v1/signup", body: ["email": email, "password": password])
    }

    func signIn(email: String, password: String) async throws -> CloudSession {
        try await auth("token?grant_type=password", ["email": email, "password": password])
    }

    private func verifyEmail(email: String, input: String, recovery: Bool) async throws -> CloudSession {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = recovery ? "recovery" : "email"
        let request: [String: String]
        if text.range(of: #"^[0-9]{6,10}$"#, options: .regularExpression) != nil {
            request = ["email": email, "token": text, "type": type]
        } else {
            let allowed = recovery ? ["recovery"] : ["email", "signup"]
            guard let url = URLComponents(string: text), url.scheme == origin.scheme,
                  url.host?.lowercased() == origin.host?.lowercased(),
                  (url.port ?? 443) == (origin.port ?? 443), url.user == nil, url.password == nil,
                  url.fragment == nil, url.path == "/auth/v1/verify", let query = url.queryItems,
                  let token = query.first(where: { $0.name == "token" })?.value,
                  query.filter({ $0.name == "token" }).count == 1,
                  token.range(of: #"^[A-Za-z0-9_-]{16,256}$"#, options: .regularExpression) != nil,
                  let linkType = query.first(where: { $0.name == "type" })?.value,
                  query.filter({ $0.name == "type" }).count == 1, allowed.contains(linkType) else {
                throw CloudEmailError.invalidLink
            }
            request = ["token_hash": token, "type": linkType]
        }
        let proof = try await auth("verify", request)
        guard proof.email.caseInsensitiveCompare(email) == .orderedSame else { throw CloudEmailError.emailMismatch }
        return proof
    }

    func confirm(email: String, token: String) async throws -> CloudSession {
        try await verifyEmail(email: email, input: token, recovery: false)
    }

    func recover(email: String) async throws {
        _ = try await data("/auth/v1/recover", body: ["email": email])
    }

    func verifyRecovery(email: String, token: String) async throws -> CloudSession {
        try await verifyEmail(email: email, input: token, recovery: true)
    }

    func updatePassword(_ password: String, with recovery: CloudSession) async throws {
        _ = try await data("/auth/v1/user", body: ["password": password], token: recovery.access, method: "PUT")
    }

    func refresh(_ token: String) async throws -> CloudSession {
        try await auth("token?grant_type=refresh_token", ["refresh_token": token])
    }

    func signOut(_ token: String) async throws {
        _ = try await data("/auth/v1/logout?scope=local", body: [String: String](), token: token)
    }

    func vault(_ token: String, envelope: CloudVaultRequest? = nil) async throws -> CloudVault {
        let result: Data
        if let envelope {
            result = try await data("/rest/v1/rpc/jphinance_vault", body: envelope, token: token)
        } else {
            result = try await data("/rest/v1/rpc/jphinance_vault", body: [String: String](), token: token)
        }
        return try JSONDecoder().decode(CloudVault.self, from: result)
    }

    func pull(_ token: String, cursor: Int) async throws -> CloudPage {
        let result = try await data("/rest/v1/rpc/jphinance_pull", body: ["p_after_cursor": cursor], token: token)
        return try JSONDecoder().decode(CloudPage.self, from: result)
    }

    func push(_ token: String, operation: CloudPush) async throws -> CloudPushReply {
        let result = try await data("/rest/v1/rpc/jphinance_push", body: operation, token: token)
        return try JSONDecoder().decode(CloudPushReply.self, from: result)
    }
}
