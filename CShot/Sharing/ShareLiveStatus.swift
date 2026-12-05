import AppKit
import SwiftUI

/// Keeps checking whether the share address answers, and why not: Cloudflare hasn't published the DNS record yet,
/// or it has, but this Mac's DNS (or a VPN such as Tailscale) still remembers the old "doesn't exist" answer.
@Observable
final class ShareLiveStatus {
    enum State: Equatable { case checking, notPublished, staleOnThisMac, live }

    private(set) var state = State.checking
    /// Seconds until the next automatic check.
    private(set) var nextCheck = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    private static let interval = 10

    /// Checks now and then every few seconds until the address is live (or `stop()`).
    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.check()
                if self.state == .live { break }
                for left in stride(from: Self.interval, to: 0, by: -1) where !Task.isCancelled {
                    self.nextCheck = left
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            self?.task = nil
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func checkNow() {
        stop()
        state = .checking
        start()
    }

    private func check() async {
        guard let host = ShareAccount.shared.endpoint?.host() else { return }
        async let reachable = ShareAccount.shared.isReachable()
        async let published = Self.publiclyResolves(host)
        state = await reachable ? .live : await published ? .staleOnThisMac : .notPublished
    }

    /// Asks Cloudflare's public DNS-over-HTTPS resolver, bypassing this Mac's DNS cache.
    private static func publiclyResolves(_ host: String) async -> Bool {
        var c = URLComponents(string: "https://cloudflare-dns.com/dns-query")!
        c.queryItems = [URLQueryItem(name: "name", value: host), URLQueryItem(name: "type", value: "A")]
        var request = URLRequest(url: c.url!, timeoutInterval: 10)
        request.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        struct Answer: Decodable { let Status: Int; let Answer: [AnyAnswer]? }
        struct AnyAnswer: Decodable {}
        guard let data = try? await URLSession.shared.data(for: request).0,
              let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return false }
        return answer.Status == 0 && !(answer.Answer ?? []).isEmpty
    }

    static let flushCommand = "sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder"

    /// A sandboxed app can't flush DNS itself (it needs admin rights): copy the command and open Terminal.
    static func copyFlushCommand() {
        Library.copyText(flushCommand)
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
        HUD.toast("Command copied. Paste it in Terminal", symbol: "terminal")
    }
}

/// Status row for the share address that updates itself while visible.
struct ShareLiveStatusView: View {
    let host: String
    @State private var status = ShareLiveStatus()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                icon.font(.title2).frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout.weight(.semibold))
                    if status.state != .live, status.state != .checking {
                        Text("Checking again in \(status.nextCheck) s").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer()
                if status.state != .live {
                    Button("Check Now") { status.checkNow() }.buttonStyle(.glass).controlSize(.small)
                        .disabled(status.state == .checking)
                }
            }
            if let detail { Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if status.state == .staleOnThisMac {
                Button("Clear DNS Cache…", systemImage: "terminal") { ShareLiveStatus.copyFlushCommand() }
                    .buttonStyle(.glass).controlSize(.small)
                    .help(ShareLiveStatus.flushCommand)
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.35), value: status.state)
        .onAppear { status.start() }
        .onDisappear { status.stop() }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var icon: some View {
        switch status.state {
        case .checking: ProgressView().controlSize(.small)
        case .live:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                .symbolEffect(.bounce, value: status.state)
                .transition(.scale.combined(with: .opacity))
        case .notPublished: Image(systemName: "clock.arrow.circlepath").foregroundStyle(.orange)
        case .staleOnThisMac: Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
        }
    }

    private var title: String {
        switch status.state {
        case .checking: "Checking \(host)…"
        case .live: "\(host) is live"
        case .notPublished: "Waiting for Cloudflare to publish \(host)"
        case .staleOnThisMac: "\(host) is live, but this Mac can't see it yet"
        }
    }

    private var detail: String? {
        switch status.state {
        case .checking, .live: nil
        case .notPublished:
            "The DNS record and certificate are still being created. This usually takes a few minutes, occasionally up to an hour."
        case .staleOnThisMac:
            "The internet already knows the address, but this Mac's DNS still remembers the old answer. Clearing the cache usually fixes it. Using Tailscale or another VPN? Reconnect it, since it keeps its own DNS cache."
        }
    }
}
