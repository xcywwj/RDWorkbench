import Foundation

// 服务端 API 客户端：只做 HTTP + 信封解析，不持有 UI 状态。
// 所有接口返回 {code,message,data,requestId}，code!=0 视为业务错误。

enum RemoteError: LocalizedError {
    case badURL
    case http(Int)
    case business(Int, String)
    case emptyData

    var errorDescription: String? {
        switch self {
        case .badURL: return "服务端地址不合法"
        case .http(let code): return "HTTP \(code)"
        case .business(let code, let message): return "\(message)（\(code)）"
        case .emptyData: return "服务端返回空数据"
        }
    }
}

struct RemoteUser: Codable, Equatable {
    let id: Int64
    let username: String
    let nickname: String?
    let avatar: String?
    let orgId: Int64?
    let roles: [String]?
}

struct RemoteOrg: Codable, Identifiable, Equatable {
    let id: Int64
    let name: String
    let kind: String?
    let current: Bool?
}

struct RemoteLoginResult: Codable {
    let token: String
    let expiresIn: Int64?
    let user: RemoteUser
}

struct RemoteStats: Codable, Equatable {
    let documents: Int
    let chunks: Int
}

final class RemoteAPI {
    let baseURL: String
    let token: String?

    init(baseURL: String, token: String?) {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("/") { trimmed.removeLast() }
        self.baseURL = trimmed
        self.token = token
    }

    func login(username: String, password: String) async throws -> RemoteLoginResult {
        struct Body: Encodable {
            let username: String
            let password: String
            let clientType: String
            let deviceName: String
        }
        let body = try JSONEncoder().encode(Body(
            username: username,
            password: password,
            clientType: "mac",
            deviceName: "macOS 研发管理工作台"))
        return try await request("/api/v1/auth/login", method: "POST", body: body)
    }

    /// 本地单机版免登录：服务端自动以本机管理员登录，返回普通 token。
    func localLogin() async throws -> RemoteLoginResult {
        struct EmptyBody: Encodable {}
        let body = try JSONEncoder().encode(EmptyBody())
        return try await request("/api/v1/auth/local-login", method: "POST", body: body)
    }

    func me() async throws -> RemoteUser {
        try await request("/api/v1/auth/me")
    }

    func orgs() async throws -> [RemoteOrg] {
        try await request("/api/v1/orgs")
    }

    func kbStats() async throws -> RemoteStats {
        try await request("/api/v1/kb/stats")
    }

    func logout() async throws {
        try await requestNoContent("/api/v1/auth/logout", method: "POST")
    }

    /// 健康检查走 actuator，不包信封。
    func health() async throws -> Bool {
        guard let url = URL(string: baseURL + "/actuator/health") else { throw RemoteError.badURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return false
        }
        return String(data: data, encoding: .utf8)?.contains("\"UP\"") ?? false
    }

    // MARK: - 传输

    struct Envelope<T: Decodable>: Decodable {
        let code: Int
        let message: String
        let data: T?
    }

    struct NoContent: Decodable {}

    func request<T: Decodable>(_ path: String, method: String = "GET",
                               body: Data? = nil, timeout: TimeInterval = 20) async throws -> T {
        let data = try await send(path, method: method, body: body, timeout: timeout)
        let envelope = try JSONDecoder().decode(Envelope<T>.self, from: data)
        guard envelope.code == 0 else {
            throw RemoteError.business(envelope.code, envelope.message)
        }
        guard let payload = envelope.data else { throw RemoteError.emptyData }
        return payload
    }

    func requestNoContent(_ path: String, method: String = "POST",
                                  body: Data? = nil) async throws {
        let data = try await send(path, method: method, body: body)
        let envelope = try JSONDecoder().decode(Envelope<NoContent>.self, from: data)
        guard envelope.code == 0 else {
            throw RemoteError.business(envelope.code, envelope.message)
        }
    }

    private func send(_ path: String, method: String, body: Data?, timeout: TimeInterval = 20) async throws -> Data {
        guard let url = URL(string: baseURL + path) else { throw RemoteError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RemoteError.http(0) }
        guard (200..<300).contains(http.statusCode) else { throw RemoteError.http(http.statusCode) }
        return data
    }
}
