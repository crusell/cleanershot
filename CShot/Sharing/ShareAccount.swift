import Foundation
import Security
import UniformTypeIdentifiers

/// The user's own share Worker: its address (UserDefaults) and upload token (Keychain).
@Observable
final class ShareAccount {
    static let shared = ShareAccount()
    private(set) var endpoint: URL?
    /// False when the address is known but this Mac can't read the upload secret (e.g. a build signed by another
    /// team, or a restored Mac): sharing then needs a reconnect, not a full new setup.
    var hasSecret: Bool { token != nil }
    /// The upload token, cached from the Keychain.
    private var token: String?
    var isConfigured: Bool { endpoint != nil && hasSecret }
    var needsReconnect: Bool { endpoint != nil && !hasSecret }

    private static let endpointKey = "shareEndpoint"

    private init() {
        endpoint = UserDefaults.standard.url(forKey: Self.endpointKey)
        token = Keychain.share.read()
    }

    func connect(endpoint: URL, token: String) throws {
        try Keychain.share.write(token)
        UserDefaults.standard.set(endpoint, forKey: Self.endpointKey)
        self.endpoint = endpoint
        self.token = token
    }

    // MARK: Setup code (connect more Macs to the same Worker)

    private static let codePrefix = "cshot-share-1:"
    private struct CodePayload: Codable { let e: URL; let t: String }

    /// One string with the Worker address and upload secret, to paste into CleanerShot on another Mac.
    var setupCode: String? {
        guard let endpoint, let token,
              let json = try? JSONEncoder().encode(CodePayload(e: endpoint, t: token)) else { return nil }
        return Self.codePrefix + json.base64EncodedString()
    }

    /// Connects this Mac from a setup code, after checking the Worker accepts it.
    func connect(code: String) async throws -> URL {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(Self.codePrefix),
              let data = Data(base64Encoded: String(trimmed.dropFirst(Self.codePrefix.count))),
              let payload = try? JSONDecoder().decode(CodePayload.self, from: data),
              payload.e.scheme == "https" else { throw ShareError.badCode }
        guard await Self.ping(payload.e, token: payload.t) else { throw ShareError.unauthorized }
        try connect(endpoint: payload.e, token: payload.t)
        return payload.e
    }

    /// Forgets the Worker locally. Files already shared stay online until they expire or are deleted in Cloudflare.
    func disconnect() {
        Keychain.share.delete()
        UserDefaults.standard.removeObject(forKey: Self.endpointKey)
        endpoint = nil
        token = nil
    }

    /// Uploads a capture and returns its link. `expiresInDays` 0 means never.
    func upload(_ file: URL, expiresInDays days: Int) async throws -> URL {
        guard let endpoint, let token else { throw ShareError.notConfigured }
        var comps = URLComponents(url: endpoint.appending(path: "api/upload"), resolvingAgainstBaseURL: false)!
        let expires = days > 0 ? Int(Date.now.timeIntervalSince1970) + days * 86_400 : 0
        comps.queryItems = [URLQueryItem(name: "name", value: file.lastPathComponent),
                            URLQueryItem(name: "expires", value: String(expires))]
        var request = URLRequest(url: comps.url!)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream",
                         forHTTPHeaderField: "Content-Type")
        let (data, response) = try await Self.notLiveIfUnreachable(endpoint) { try await URLSession.shared.upload(for: request, fromFile: file) }
        try Self.check(response, data)
        struct Uploaded: Decodable { let url: URL }
        return try JSONDecoder().decode(Uploaded.self, from: data).url
    }

    func delete(_ link: URL) async throws {
        guard let endpoint, let token else { throw ShareError.notConfigured }
        // Only the Worker that made the link can delete it; another one would just report success.
        guard link.host() == endpoint.host() else { throw ShareError.otherWorker(link.host() ?? link.absoluteString) }
        var request = URLRequest(url: endpoint.appending(path: "api/\(link.lastPathComponent)"))
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await Self.notLiveIfUnreachable(endpoint) { try await URLSession.shared.data(for: request) }
        try Self.check(response, data)
    }

    /// A new address fails DNS or TLS until Cloudflare's changes have propagated; say so instead of a raw network error.
    private static func notLiveIfUnreachable<T>(_ endpoint: URL, _ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let e as URLError where [.cannotFindHost, .dnsLookupFailed, .secureConnectionFailed,
                                         .serverCertificateUntrusted, .serverCertificateHasUnknownRoot].contains(e.code) {
            throw ShareError.notLiveYet(endpoint.host() ?? endpoint.absoluteString)
        }
    }

    func isReachable() async -> Bool {
        guard let endpoint, let token else { return false }
        return await Self.ping(endpoint, token: token)
    }

    /// True if the Worker answers with this token.
    static func ping(_ endpoint: URL, token: String) async -> Bool {
        var request = URLRequest(url: endpoint.appending(path: "api/ping"), timeoutInterval: 10)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let response = try? await URLSession.shared.data(for: request).1
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private static func check(_ response: URLResponse, _ data: Data) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if status == 401 { throw ShareError.unauthorized }
            if status == 413 { throw ShareError.tooLarge }
            throw ShareError.server(status)
        }
    }
}

enum ShareError: LocalizedError {
    case notConfigured, unauthorized, tooLarge, badCode, server(Int), notLiveYet(String), otherWorker(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: "Sharing isn't set up yet."
        case .unauthorized: "Your share Worker rejected CleanerShot's token. Run the sharing setup again."
        case .notLiveYet(let host):
            "\(host) isn't reachable from this Mac yet. A new sharing address needs its DNS record and certificate to spread across the internet, which usually takes a few minutes and occasionally up to an hour. Settings › Sharing shows when it's live and can help clear this Mac's DNS cache."
        case .badCode: "That isn't a CleanerShot setup code. Copy it again from Settings › Sharing on the other Mac."
        case .tooLarge: "This file is too large for your Cloudflare plan (100 MB on Free)."
        case .otherWorker(let host):
            "This link was shared through \(host), which this Mac is no longer connected to. Delete it in that Cloudflare account."
        case .server(let code): "The share Worker returned an error (HTTP \(code))."
        }
    }
}

/// A secret, as a generic password in CleanerShot's own Keychain.
struct Keychain {
    static let share = Keychain(service: "com.cshot.app.share", account: "upload-token")
    static let eave = Keychain(service: "com.cshot.app.eave", account: "login")

    let service: String
    let account: String
    private var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account] }

    func write(_ secret: String) throws {
        delete()
        var item = query
        item[kSecValueData] = Data(secret.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    func read() -> String? {
        var q = query
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}
