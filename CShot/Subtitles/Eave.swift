import Foundation

/// An Eave transcription server, with the user's own key. Everything is typed in by the user and kept in the Keychain.
@Observable
final class EaveAccount {
    static let shared = EaveAccount()
    private(set) var login: EaveLogin?

    private init() { login = Keychain.eave.read().flatMap { try? JSONDecoder().decode(EaveLogin.self, from: Data($0.utf8)) } }

    /// Checks that the server accepts `login`, then keeps it.
    func connect(_ login: EaveLogin) async throws {
        try await login.check()
        try Keychain.eave.write(String(decoding: JSONEncoder().encode(login), as: UTF8.self))
        self.login = login
    }

    func disconnect() {
        Keychain.eave.delete()
        login = nil
    }
}

nonisolated struct EaveLogin: Codable, Equatable, Sendable {
    var server: URL
    var key: String
    /// Cloudflare Access service token, for servers behind it.
    var accessID = ""
    var accessSecret = ""

    static let languages = ["sv", "en", "da", "no", "de", "fr", "es", "fi", "pl"]

    /// "example.com" or "https://example.com/..." as a server address; https only.
    static func server(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text.contains("://") ? text : "https://" + text),
              parts.scheme == "https", let host = parts.host, !host.isEmpty else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = host
        url.port = parts.port
        return url.url
    }

    func check() async throws { _ = try await send(request("me")) }

    /// Uploads `audio`, waits for the subtitles and deletes the job again. `translation` is one of `languages`, or nil.
    @concurrent
    func transcribe(_ audio: URL, language: String, translation: String?, status: @MainActor @Sendable (String, Double?) -> Void) async throws -> [Cue] {
        await status("Uploading to Eave…", nil)
        let code = Locale(identifier: language).language.languageCode?.identifier ?? ""
        let spoken = code == "nb" ? "no" : code
        var fields = [("language", Self.languages.contains(spoken) ? spoken : "auto"), ("enable_srt", "true"), ("enable_summary", "false"),
                      ("enable_diarization", "false"), ("upload_destination", "none"), ("display_name", "CleanerShot subtitles")]
        if let translation, translation != spoken { fields.append(("srt_target_languages", translation)) }

        struct Queued: Decodable { let job_id: String }
        let job = try await decode(Queued.self, upload(audio, fields)).job_id
        // Not part of this task, so it also happens when the user cancels.
        defer { Task.detached { _ = try? await send(request("jobs/\(job)", method: "DELETE")) } }

        struct Job: Decodable { let status: String; let error: String?; let eta: EaveETA? }
        await status("Transcribing with Eave…", nil)
        var failures = 0, progress = EaveProgress()
        while true {
            try await Task.sleep(for: .seconds(3))
            let state: Job
            do { state = try await decode(Job.self, send(request("jobs/\(job)"))) }
            catch let error as URLError where error.code != .cancelled && failures < 20 {   // the network can drop out for a while
                failures += 1
                continue
            }
            failures = 0
            if state.status == "completed" { break }
            if state.status == "failed" || state.status == "cancelled" { throw SubtitleError.eave(state.error ?? "Eave couldn't transcribe this recording.") }
            let shown = progress.update(status: state.status, eta: state.eta, now: ProcessInfo.processInfo.systemUptime)
            await status(shown.text, shown.fraction)
        }
        struct Result: Decodable { let srt_text: String?; let translated_srts: [String: String]? }
        let result = try await decode(Result.self, send(request("jobs/\(job)/result")))
        if let translation, translation != spoken {
            guard let srt = result.translated_srts?[translation] else { throw SubtitleError.eave("Eave couldn't translate the subtitles.") }
            return Subtitles.cues(fromSRT: srt)
        }
        return Subtitles.cues(fromSRT: result.srt_text ?? "")
    }

    private func request(_ path: String, method: String = "GET") -> URLRequest {
        var r = URLRequest(url: server.appending(path: "api/v1/\(path)"))
        r.httpMethod = method
        r.setValue(key, forHTTPHeaderField: "X-API-Key")
        if !accessID.isEmpty {
            r.setValue(accessID, forHTTPHeaderField: "CF-Access-Client-Id")
            r.setValue(accessSecret, forHTTPHeaderField: "CF-Access-Client-Secret")
        }
        return r
    }

    private func upload(_ audio: URL, _ fields: [(String, String)]) async throws -> Data {
        let boundary = UUID().uuidString
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"audio_file\"; filename=\"recording.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
        body.append(try Data(contentsOf: audio))   // about 20 MB an hour
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var r = request("upload", method: "POST")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 600
        r.httpBody = body
        return try await send(r)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirects())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) { return data }
        // Cloudflare Access sends a request it doesn't know to its sign-in page.
        if (300..<400).contains(status) { throw SubtitleError.eave("Eave needs a valid Cloudflare Access client ID and secret.") }
        struct Failure: Decodable { struct Detail: Decodable { let message: String }; let detail: Detail?; let error: Detail? }
        let failure = try? JSONDecoder().decode(Failure.self, from: data)
        throw SubtitleError.eave(failure?.detail?.message ?? failure?.error?.message ?? "Eave returned an error (HTTP \(status)).")
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(EaveAnswer<T>.self, from: data).data }
        catch { throw SubtitleError.eave("Eave sent an answer CleanerShot doesn't understand.") }
    }
}

nonisolated private struct EaveAnswer<T: Decodable>: Decodable { let data: T }

/// A redirect would carry the key to another address.
nonisolated private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}

nonisolated enum SubtitleError: LocalizedError {
    case language, noSpeech, notConnected, eave(String)
    var errorDescription: String? {
        switch self {
        case .language: "This Mac can't transcribe that language."
        case .noSpeech: "No speech found in this recording."
        case .notConnected: "Connect to Eave in Settings › Subtitles first."
        case .eave(let message): message
        }
    }
}
