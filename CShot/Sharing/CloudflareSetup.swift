import Foundation
import Security

/// Minimal Cloudflare API client used once, by the setup guide, to deploy the share Worker into the user's account.
/// The API token lives only in memory; afterwards CleanerShot keeps just the Worker URL and its own upload token.
struct CloudflareAPI {
    let token: String
    private static let base = URL(string: "https://api.cloudflare.com/client/v4/")!

    struct Account: Decodable, Identifiable, Hashable { let id: String; let name: String }
    struct Zone: Decodable, Identifiable, Hashable { let id: String; let name: String; let account: Account }

    struct Failure: LocalizedError {
        let codes: [Int]
        let message: String
        var errorDescription: String? { message }
    }

    private struct Envelope<T: Decodable>: Decodable {
        struct Message: Decodable { let code: Int; let message: String }
        let success: Bool
        let errors: [Message]
        let result: T?
    }
    private struct Ignored: Decodable {}

    func verify() async throws {
        struct Status: Decodable { let status: String }
        let s: Status = try await call("GET", "user/tokens/verify")
        guard s.status == "active" else { throw Failure(codes: [], message: "This API token is \(s.status).") }
    }

    func accounts() async throws -> [Account] { try await call("GET", "accounts?per_page=50") }
    func zones() async throws -> [Zone] { try await call("GET", "zones?per_page=50&status=active") }

    func bucketExists(_ name: String, account: String) async throws -> Bool {
        struct List: Decodable { struct Bucket: Decodable { let name: String }; let buckets: [Bucket] }
        let list: List = try await call("GET", "accounts/\(account)/r2/buckets?name_contains=\(name)&per_page=1000")
        return list.buckets.contains { $0.name == name }
    }

    /// Creates the bucket, or reuses it (with all its shared files) if it already exists.
    func createBucket(_ name: String, account: String) async throws {
        if try await bucketExists(name, account: account) { return }
        do {
            let _: Ignored = try await call("POST", "accounts/\(account)/r2/buckets", json: ["name": name])
        } catch let f as Failure where f.codes.contains(10073) {}
    }

    // MARK: Removal

    /// Detaches every custom domain that points at the Worker.
    func detachDomains(worker: String, account: String) async throws {
        struct Domain: Decodable { let id: String }
        let domains: [Domain] = try await call("GET", "accounts/\(account)/workers/domains?service=\(worker)")
        for d in domains {
            let _: Ignored = try await call("DELETE", "accounts/\(account)/workers/domains/\(d.id)")
        }
    }

    func deleteWorker(_ name: String, account: String) async throws {
        guard try await workerExists(name, account: account) else { return }
        let _: Ignored = try await call("DELETE", "accounts/\(account)/workers/scripts/\(name)?force=true")
    }

    /// Deletes every object, then the bucket (R2 only deletes empty buckets).
    func deleteBucket(_ name: String, account: String) async throws {
        guard try await bucketExists(name, account: account) else { return }
        struct Object: Decodable { let key: String }
        while true {
            let objects: [Object] = try await call("GET", "accounts/\(account)/r2/buckets/\(name)/objects?per_page=1000")
            if objects.isEmpty { break }
            // The API deletes one object per call: run a few at a time.
            try await withThrowingTaskGroup(of: Void.self) { group in
                for (i, o) in objects.enumerated() {
                    if i >= 8 { try await group.next() }
                    let path = "accounts/\(account)/r2/buckets/\(name)/objects/"
                        + (o.key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? o.key)
                    group.addTask { [self] in try await delete(path) }
                }
                try await group.waitForAll()
            }
        }
        let _: Ignored = try await call("DELETE", "accounts/\(account)/r2/buckets/\(name)")
    }

    private func delete(_ path: String) async throws { let _: Ignored = try await call("DELETE", path) }

    func deployWorker(_ name: String, account: String, script: Data, bucket: String, uploadToken: String) async throws {
        let metadata: [String: Any] = [
            "main_module": "worker.js",
            "compatibility_date": "2025-09-01",
            "bindings": [
                ["type": "r2_bucket", "name": "BUCKET", "bucket_name": bucket],
                ["type": "secret_text", "name": "UPLOAD_TOKEN", "text": uploadToken],
            ],
        ]
        let boundary = "cshot-\(UUID().uuidString)"
        var body = Data()
        func part(_ headers: String, _ content: Data) {
            body.append(Data("--\(boundary)\r\n\(headers)\r\n\r\n".utf8))
            body.append(content)
            body.append(Data("\r\n".utf8))
        }
        part("Content-Disposition: form-data; name=\"metadata\"\r\nContent-Type: application/json",
             try JSONSerialization.data(withJSONObject: metadata))
        part("Content-Disposition: form-data; name=\"worker.js\"; filename=\"worker.js\"\r\nContent-Type: application/javascript+module",
             script)
        body.append(Data("--\(boundary)--\r\n".utf8))
        let _: Ignored = try await call("PUT", "accounts/\(account)/workers/scripts/\(name)", body: body,
                                        contentType: "multipart/form-data; boundary=\(boundary)")
    }

    func workerExists(_ name: String, account: String) async throws -> Bool {
        struct Script: Decodable { let id: String }
        let scripts: [Script] = try await call("GET", "accounts/\(account)/workers/scripts")
        return scripts.contains { $0.id == name }
    }

    func schedule(_ name: String, account: String, cron: String) async throws {
        let _: Ignored = try await call("PUT", "accounts/\(account)/workers/scripts/\(name)/schedules",
                                        body: try JSONSerialization.data(withJSONObject: [["cron": cron]]))
    }

    func attachDomain(_ hostname: String, zone: Zone, worker: String) async throws {
        let _: Ignored = try await call("PUT", "accounts/\(zone.account.id)/workers/domains",
                                        json: ["hostname": hostname, "service": worker, "zone_id": zone.id])
    }

    /// Turns on `<worker>.<account subdomain>.workers.dev` and returns its URL.
    func enableWorkersDev(_ worker: String, account: String) async throws -> URL {
        struct Sub: Decodable { let subdomain: String }
        let sub: Sub
        do {
            sub = try await call("GET", "accounts/\(account)/workers/subdomain")
        } catch {
            throw Failure(codes: [], message: "Your account has no workers.dev name yet. Open Workers & Pages in the Cloudflare dashboard once to choose one, then try again.")
        }
        let _: Ignored = try await call("POST", "accounts/\(account)/workers/scripts/\(worker)/subdomain", json: ["enabled": true])
        return URL(string: "https://\(worker).\(sub.subdomain).workers.dev")!
    }

    // MARK: Transport

    private func call<T: Decodable>(_ method: String, _ path: String, json: [String: Any]) async throws -> T {
        try await call(method, path, body: try JSONSerialization.data(withJSONObject: json))
    }

    private func call<T: Decodable>(_ method: String, _ path: String, body: Data? = nil,
                                    contentType: String = "application/json") async throws -> T {
        var request = URLRequest(url: URL(string: path, relativeTo: Self.base)!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let envelope = try? JSONDecoder().decode(Envelope<T>.self, from: data) else {
            throw Failure(codes: [], message: "Unexpected response from Cloudflare.")
        }
        guard envelope.success, let result = envelope.result ?? (Ignored() as? T) else {
            let message = envelope.errors.map(\.message).joined(separator: " ")
            throw Failure(codes: envelope.errors.map(\.code), message: message.isEmpty ? "Cloudflare refused the request." : message)
        }
        return result
    }
}

/// Drives the setup guide: token → account/domain choice → deploy → test.
@Observable
final class SharingSetup {
    enum Phase: Equatable { case token, choose, replaceExisting, deploying, done(URL), failed(String), removing, removed }
    enum StepState { case pending, running, done, failed, stillWaiting }

    static let workerName = "cshot-share"
    static let bucketName = "cshot-share"
    struct Step { let title: String; var state = StepState.pending }
    private static let deploySteps = ["Create R2 bucket", "Deploy share Worker", "Schedule cleanup of expired links",
                                      "Connect address", "Wait for the address to go live"]
    private static let removeSteps = ["Detach domain", "Delete share Worker", "Delete shared files and bucket"]
    /// How long the last step waits for DNS + certificate before finishing anyway.
    static let liveTimeout = 120

    /// Opens Cloudflare's "create token" page with exactly the permissions the setup needs.
    static let tokenURL: URL = {
        let perms = [("account_settings", "read"), ("workers_scripts", "edit"), ("workers_r2", "edit"),
                     ("zone", "read"), ("workers_routes", "edit"), ("dns", "edit")]
            .map { #"{"key":"\#($0.0)","type":"\#($0.1)"}"# }.joined(separator: ",")
        var c = URLComponents(string: "https://dash.cloudflare.com/profile/api-tokens")!
        c.queryItems = [URLQueryItem(name: "permissionGroupKeys", value: "[\(perms)]"),
                        URLQueryItem(name: "accountId", value: "*"),
                        URLQueryItem(name: "zoneId", value: "all"),
                        URLQueryItem(name: "name", value: "CleanerShot sharing setup")]
        return c.url!
    }()

    var phase = Phase.token
    var token = ""
    var busy = false
    var error: String?
    var accounts: [CloudflareAPI.Account] = []
    var zones: [CloudflareAPI.Zone] = []
    var account: CloudflareAPI.Account?
    /// nil = workers.dev
    var zone: CloudflareAPI.Zone?
    var subdomain = "share"
    /// Progress of the deploy or removal that's running (or last ran).
    private(set) var steps: [Step] = []
    /// The last run was a removal, so Try Again removes rather than deploys.
    private(set) var lastRunRemoved = false
    @ObservationIgnored private var current = 0
    /// Seconds left while waiting for the new address to answer; nil when not waiting.
    var waitLeft: Int?
    var code = ""
    /// Collapsed to a small bar so other windows are reachable; the window follows this.
    var compact = false

    var zonesForAccount: [CloudflareAPI.Zone] { zones.filter { $0.account.id == account?.id } }

    var hostname: String? {
        guard let zone else { return nil }
        let sub = subdomain.trimmingCharacters(in: .whitespaces).lowercased()
        return sub.isEmpty ? zone.name : "\(sub).\(zone.name)"
    }

    var addressPreview: String {
        hostname.map { "https://\($0)" } ?? "https://\(Self.workerName).<your-name>.workers.dev"
    }

    private var api: CloudflareAPI { CloudflareAPI(token: token.trimmingCharacters(in: .whitespacesAndNewlines)) }

    func connect() async {
        let api = api
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await api.verify()
            async let a = api.accounts()
            async let z = api.zones()
            (accounts, zones) = try await (a, z)
            guard let first = accounts.first else { throw CloudflareAPI.Failure(codes: [], message: "This token can't see any Cloudflare account.") }
            account = first
            zone = zonesForAccount.first
            phase = .choose
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Connects this Mac to a Worker another Mac already set up.
    func connectWithCode() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            phase = .done(try await ShareAccount.shared.connect(code: code))
            self.code = ""
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// When this Mac is already connected to the chosen address, the Worker keeps its secret: other Macs stay connected.
    var keptSecret: String? {
        let account = ShareAccount.shared
        if let hostname { return account.secret(for: hostname) }
        guard let host = account.endpoint?.host(), host.hasPrefix("\(Self.workerName)."), host.hasSuffix(".workers.dev") else { return nil }
        return account.secret(for: host)
    }

    /// Deploys the Worker. If one already exists, asks first: unless this Mac has its secret, redeploying gives it a
    /// new one, which disconnects other Macs until they get the new setup code.
    func deploy(replacing: Bool = false) async {
        guard let account else { return }
        let api = api
        if !replacing, (try? await api.workerExists(Self.workerName, account: account.id)) == true {
            phase = .replaceExisting
            return
        }
        let uploadToken = keptSecret ?? Self.randomToken()
        begin(Self.deploySteps, removing: false)
        phase = .deploying
        do {
            guard let script = Bundle.main.url(forResource: "worker", withExtension: "js").flatMap({ try? Data(contentsOf: $0) })
            else { throw CloudflareAPI.Failure(codes: [], message: "The Worker script is missing from the app.") }
            try await run { try await api.createBucket(Self.bucketName, account: account.id) }
            try await run { try await api.deployWorker(Self.workerName, account: account.id, script: script,
                                                       bucket: Self.bucketName, uploadToken: uploadToken) }
            try await run { try await api.schedule(Self.workerName, account: account.id, cron: "17 3 * * *") }
            let endpoint: URL = try await run {
                if let zone, let hostname {
                    try await api.attachDomain(hostname, zone: zone, worker: Self.workerName)
                    return URL(string: "https://\(hostname)")!
                }
                return try await api.enableWorkersDev(Self.workerName, account: account.id)
            }
            // New hostnames need DNS and a certificate: try every 5 s, with a visible countdown.
            steps[current].state = .running
            var live = false
            for elapsed in 0..<Self.liveTimeout where !live {
                waitLeft = Self.liveTimeout - elapsed
                if elapsed % 5 == 0 { live = await ShareAccount.ping(endpoint, token: uploadToken) }
                if !live { try? await Task.sleep(for: .seconds(1)) }
            }
            waitLeft = nil
            steps[current].state = live ? .done : .stillWaiting   // not an error: DNS is still spreading
            try ShareAccount.shared.connect(endpoint: endpoint, token: uploadToken)
            token = ""   // the Cloudflare token isn't needed any more
            phase = .done(endpoint)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Removes everything CleanerShot created in the account: domain, Worker, files and bucket. Links stop working.
    func removeEverything() async {
        guard let account else { return }
        let api = api
        begin(Self.removeSteps, removing: true)
        phase = .removing
        do {
            try await run { try await api.detachDomains(worker: Self.workerName, account: account.id) }
            try await run { try await api.deleteWorker(Self.workerName, account: account.id) }
            try await run { try await api.deleteBucket(Self.bucketName, account: account.id) }
            ShareAccount.shared.disconnect()
            phase = .removed
        } catch {
            phase = .failed("Couldn't finish removing: \(error.localizedDescription)")
        }
    }

    private func begin(_ titles: [String], removing: Bool) {
        steps = titles.map { Step(title: $0) }
        current = 0
        lastRunRemoved = removing
    }

    /// Runs the current step, marking it running, then done (moving on) or failed.
    private func run<T>(_ work: () async throws -> T) async throws -> T {
        steps[current].state = .running
        do {
            let value = try await work()
            steps[current].state = .done
            current += 1
            return value
        } catch {
            steps[current].state = .failed
            throw error
        }
    }

    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
