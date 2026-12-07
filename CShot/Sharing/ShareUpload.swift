import Foundation
import UniformTypeIdentifiers

/// Sends one file to the share Worker. Cloudflare refuses requests over 100 MB (on Free), so larger files go in parts.
nonisolated struct ShareUpload: Sendable {
    static let partSize = 16 << 20
    /// The most a single request may carry.
    static let requestLimit = 100_000_000

    let endpoint: URL
    let token: String
    let file: URL
    /// Unix time; 0 = never.
    let expires: Int
    /// 0...1, called off the main thread.
    let progress: @Sendable (Double) -> Void

    private struct Uploaded: Decodable { let url: URL }
    private struct Started: Decodable { let id: String, upload: String }
    private struct Part: Codable { let partNumber: Int, etag: String }

    /// Uploads and returns the link.
    @concurrent
    func run() async throws -> URL {
        let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0
        guard size > Self.partSize else { return try await whole() }
        do {
            return try await inParts(size)
        } catch ShareError.server(404) where size <= Self.requestLimit {
            return try await whole()   // a Worker from before 0.8.3 only takes whole files
        } catch ShareError.server(404) {
            throw ShareError.oldWorker
        }
    }

    private func whole() async throws -> URL {
        let sent = SentBytes { [progress] in progress(Double($0) / Double(max($1, 1))) }
        let (data, response) = try await URLSession.shared.upload(for: request("PUT", "api/upload", about), fromFile: file, delegate: sent)
        try ShareAccount.check(response, data)
        return try JSONDecoder().decode(Uploaded.self, from: data).url
    }

    private func inParts(_ size: Int) async throws -> URL {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let started: Started = try await send(request("POST", "api/multipart", about))
        let path = "api/multipart/\(started.id)", upload = URLQueryItem(name: "upload", value: started.upload)
        do {
            var parts: [Part] = [], done = 0
            while done < size {
                try Task.checkCancellation()
                guard let data = try handle.read(upToCount: Self.partSize), !data.isEmpty else { throw CocoaError(.fileReadUnknown) }
                let before = done
                let sent = SentBytes { [progress] bytes, _ in progress(Double(before + Int(bytes)) / Double(size)) }
                let put = request("PUT", path, [upload, URLQueryItem(name: "part", value: String(parts.count + 1))])
                parts.append(try await retrying { try await send(put, data, sent) })
                done += data.count
            }
            let uploaded: Uploaded = try await send(request("POST", path, [upload]), JSONEncoder().encode(parts))
            return uploaded.url
        } catch {
            // Also when cancelled, so in a task of its own. R2 itself drops unfinished uploads after a week.
            let abort = request("DELETE", path, [upload])
            Task { _ = try? await URLSession.shared.data(for: abort) }
            // Past the start the Worker does know about parts: a 404 here isn't an old Worker.
            if case ShareError.server(404) = error { throw ShareError.interrupted }
            throw error
        }
    }

    /// Three tries for a part that a shaky connection or a busy server dropped.
    private func retrying<T>(_ work: () async throws -> T) async throws -> T {
        for wait in [1, 4] {
            do {
                return try await work()
            } catch let e as URLError where e.code != .cancelled {
            } catch ShareError.server(let status) where status >= 500 || status == 429 {
            }
            try await Task.sleep(for: .seconds(wait))
        }
        return try await work()
    }

    private func send<T: Decodable>(_ request: URLRequest, _ body: Data = Data(), _ delegate: SentBytes? = nil) async throws -> T {
        let (data, response) = try await URLSession.shared.upload(for: request, from: body, delegate: delegate)
        try ShareAccount.check(response, data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private var about: [URLQueryItem] {
        [URLQueryItem(name: "name", value: file.lastPathComponent), URLQueryItem(name: "expires", value: String(expires))]
    }

    private func request(_ method: String, _ path: String, _ query: [URLQueryItem]) -> URLRequest {
        // Counts from the last byte sent, so it leaves the server time to store a big file.
        var request = URLRequest(url: endpoint.appending(path: path).appending(queryItems: query), timeoutInterval: 180)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream", forHTTPHeaderField: "Content-Type")
        return request
    }
}

nonisolated private final class SentBytes: NSObject, URLSessionTaskDelegate {
    private let report: @Sendable (_ sent: Int64, _ total: Int64) -> Void
    init(report: @escaping @Sendable (Int64, Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        report(totalBytesSent, totalBytesExpectedToSend)
    }
}
