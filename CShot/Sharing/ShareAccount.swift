import Foundation
import Security
import UniformTypeIdentifiers

/// The user's own share Worker: its address (UserDefaults) and upload token (Keychain).
@Observable
final class ShareAccount {
    static let shared = ShareAccount()
    private(set) var endpoint: URL?
    var isConfigured: Bool { endpoint != nil }

    private static let endpointKey = "shareEndpoint"

    private init() {
        endpoint = UserDefaults.standard.url(forKey: Self.endpointKey)
        if endpoint != nil, Keychain.read() == nil { endpoint = nil }
    }

    func connect(endpoint: URL, token: String) throws {
        try Keychain.write(token)
        UserDefaults.standard.set(endpoint, forKey: Self.endpointKey)
        self.endpoint = endpoint
    }

    /// Forgets the Worker locally. Files already shared stay online until they expire or are deleted in Cloudflare.
    func disconnect() {
        Keychain.delete()
        UserDefaults.standard.removeObject(forKey: Self.endpointKey)
        endpoint = nil
    }

    /// Uploads a capture and returns its link. `expiresInDays` 0 means never.
    func upload(_ file: URL, expiresInDays days: Int) async throws -> URL {
        guard let endpoint, let token = Keychain.read() else { throw ShareError.notConfigured }
        var comps = URLComponents(url: endpoint.appending(path: "api/upload"), resolvingAgainstBaseURL: false)!
        let expires = days > 0 ? Int(Date.now.timeIntervalSince1970) + days * 86_400 : 0
        comps.queryItems = [URLQueryItem(name: "name", value: file.lastPathComponent),
                            URLQueryItem(name: "expires", value: String(expires))]
        var request = URLRequest(url: comps.url!)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream",
                         forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.upload(for: request, fromFile: file)
        try Self.check(response, data)
        struct Uploaded: Decodable { let url: URL }
        return try JSONDecoder().decode(Uploaded.self, from: data).url
    }

    func delete(_ link: URL) async throws {
        guard let endpoint, let token = Keychain.read() else { throw ShareError.notConfigured }
        var request = URLRequest(url: endpoint.appending(path: "api/\(link.lastPathComponent)"))
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.check(response, data)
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
    case notConfigured, unauthorized, tooLarge, server(Int)
    var errorDescription: String? {
        switch self {
        case .notConfigured: "Sharing isn't set up yet."
        case .unauthorized: "Your share Worker rejected CShot's token. Run the sharing setup again."
        case .tooLarge: "This file is too large for your Cloudflare plan (100 MB on Free)."
        case .server(let code): "The share Worker returned an error (HTTP \(code))."
        }
    }
}

/// The upload token, as a generic password in CShot's own Keychain.
enum Keychain {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword,
                                                 kSecAttrService: "com.cshot.app.share",
                                                 kSecAttrAccount: "upload-token"]

    static func write(_ secret: String) throws {
        delete()
        var item = query
        item[kSecValueData] = Data(secret.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func read() -> String? {
        var q = query
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}
