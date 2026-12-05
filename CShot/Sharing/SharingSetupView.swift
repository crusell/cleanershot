import AppKit
import SwiftUI

/// The "Set Up Sharing" window: walks through Cloudflare signup and deploys the share Worker automatically.
final class SharingSetupWindow: NSObject, NSWindowDelegate {
    static let shared = SharingSetupWindow()
    private var window: NSWindow?

    func show() {
        NSApp.activate()
        if let window { window.makeKeyAndOrderFront(nil); return window.orderFrontRegardless() }
        let view = SharingSetupView(setup: SharingSetup()) { [weak self] in self?.window?.close() }
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 600),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = NSHostingView(rootView: view)
        w.center()
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        window = w
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

private struct SharingSetupView: View {
    @Bindable var setup: SharingSetup
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            GlassEffectContainer(spacing: 10) {
                VStack(spacing: 10) {
                    switch setup.phase {
                    case .token: accountStep; tokenStep; codeStep
                    case .choose: addressStep
                    case .replaceExisting: replaceStep
                    case .deploying, .failed: progress
                    case .done(let url): done(url)
                    }
                }
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(.horizontal, 36)
        .padding(.top, 40)
        .padding(.bottom, 28)
        .frame(width: 560, height: 600)
        .animation(.snappy, value: setup.phase)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "link.icloud").font(.system(size: 40, weight: .medium)).foregroundStyle(.tint)
            Text("Share links on your own domain").font(.title2.bold())
            Text("CShot puts a small Worker and an R2 bucket in your Cloudflare account. Your captures are stored there and shared from your domain. CShot never sees your Cloudflare password, and nothing passes through anyone else's servers.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Steps

    private var accountStep: some View {
        Card(number: 1, title: "A Cloudflare account",
             detail: "Free is enough. R2 asks for a payment method once, but the free tier covers 10 GB of storage.") {
            Link("Create Account", destination: URL(string: "https://dash.cloudflare.com/sign-up")!).buttonStyle(.glass)
        }
    }

    private var tokenStep: some View {
        Card(number: 2, title: "An API token for setup",
             detail: "Opens Cloudflare with the right permissions filled in. Click Continue to summary, then Create Token, and paste it here. It's used once and not stored.") {
            VStack(alignment: .trailing, spacing: 8) {
                Link("Create Token", destination: SharingSetup.tokenURL).buttonStyle(.glass)
            }
        } extra: {
            HStack {
                SecureField("Paste API token", text: $setup.token)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await setup.connect() } }
                Button("Connect") { Task { await setup.connect() } }
                    .buttonStyle(.glassProminent)
                    .disabled(setup.token.trimmingCharacters(in: .whitespaces).isEmpty || setup.busy)
            }
            if setup.busy { ProgressView().controlSize(.small) }
            if let error = setup.error { ErrorText(error) }
        }
    }

    private var codeStep: some View {
        Card(number: nil, title: "Already set up on another Mac?",
             detail: "Paste its setup code from Settings › Sharing › Copy Setup Code. No Cloudflare token needed.") {
            EmptyView()
        } extra: {
            HStack {
                SecureField("Paste setup code", text: $setup.code)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await setup.connect(code: setup.code) } }
                Button("Connect") { Task { await setup.connect(code: setup.code) } }
                    .buttonStyle(.glass)
                    .disabled(setup.code.trimmingCharacters(in: .whitespaces).isEmpty || setup.busy)
            }
        }
    }

    private var replaceStep: some View {
        Card(number: nil, title: "Sharing is already set up in this account",
             detail: "Another Mac probably set it up. To use it here too, go back and paste that Mac's setup code instead. Setting it up again gives the Worker a new secret, and other Macs then need the new setup code. Existing links keep working either way.") {
            Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.orange)
        }
    }

    private var addressStep: some View {
        Card(number: 3, title: "Choose the address for your links", detail: "Use a domain on Cloudflare, or a free workers.dev address.") {
            EmptyView()
        } extra: {
            Form {
                if setup.accounts.count > 1 {
                    Picker("Account", selection: $setup.account) {
                        ForEach(setup.accounts) { Text($0.name).tag(Optional($0)) }
                    }
                    .onChange(of: setup.account) { setup.zone = setup.zonesForAccount.first }
                }
                Picker("Domain", selection: $setup.zone) {
                    ForEach(setup.zonesForAccount) { Text($0.name).tag(Optional($0)) }
                    Text("workers.dev (no domain needed)").tag(CloudflareAPI.Zone?.none)
                }
                if setup.zone != nil {
                    TextField("Subdomain", text: $setup.subdomain, prompt: Text("share"))
                }
                LabeledContent("Links look like") {
                    Text(setup.addressPreview + "/Ab3xK9pQ").monospaced().textSelection(.enabled)
                }
            }
            .formStyle(.columns)
            if setup.zone != nil {
                Text("The subdomain must not be in use yet; Cloudflare creates its DNS record and certificate.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var progress: some View {
        Card(number: 4, title: "Setting up", detail: "Usually under a minute. A new domain can take a couple of minutes to go live.") {
            EmptyView()
        } extra: {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(SharingSetup.steps.indices, id: \.self) { i in
                    HStack(spacing: 10) {
                        StepIcon(state: setup.stepStates[i])
                        Text(SharingSetup.steps[i])
                    }
                }
                if let left = setup.waitLeft { waiting(left) }
                if case .failed(let message) = setup.phase { ErrorText(message) }
            }
        }
    }

    private func waiting(_ left: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: Double(SharingSetup.liveTimeout - left), total: Double(SharingSetup.liveTimeout))
            Text("Waiting for DNS and the HTTPS certificate… up to \(Duration.seconds(left).formatted(.time(pattern: .minuteSecond))) left")
                .font(.callout).monospacedDigit()
            Text("Cloudflare is publishing your new address. It's often live within a minute, but DNS can take longer to reach your Mac. If time runs out, setup is still saved.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 26)
        .padding(.top, 4)
    }

    private func done(_ url: URL) -> some View {
        Card(number: nil, title: "Sharing is ready", detail: "Use Copy Link on a capture in the drawer. Links open on \(url.host() ?? url.absoluteString).") {
            Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(.green)
        } extra: {
            if setup.notLiveYet {
                VStack(alignment: .leading, spacing: 8) {
                    Label("\(url.host() ?? "Your address") isn't reachable from this Mac yet", systemImage: "clock.badge.exclamationmark")
                        .font(.callout.weight(.semibold)).foregroundStyle(.orange)
                    Text("That's normal for a new address. Its DNS record and certificate have to spread across the internet, which usually takes a few minutes and occasionally up to an hour. Sharing is saved; Copy Link starts working as soon as the address is live.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Check Again") { Task { await setup.checkAgain() } }.buttonStyle(.glass).disabled(setup.checking)
                        if setup.checking { ProgressView().controlSize(.small) }
                    }
                }
            } else {
                Label("\(url.host() ?? "Your address") is live", systemImage: "checkmark.seal.fill")
                    .font(.callout).foregroundStyle(.green)
            }
            Text("You can delete the API token in Cloudflare now; CShot doesn't need it again. Choose how long links last in Settings › Sharing.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack {
            if case .choose = setup.phase {
                Button("Back") { setup.phase = .token }.buttonStyle(.glass)
            }
            if case .failed = setup.phase {
                Button("Back") { setup.phase = .choose }.buttonStyle(.glass)
            }
            if case .replaceExisting = setup.phase {
                Button("Use a Setup Code") { setup.phase = .token }.buttonStyle(.glass)
            }
            Spacer()
            switch setup.phase {
            case .choose:
                Button("Set Up Sharing") { Task { await setup.deploy() } }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            case .failed:
                Button("Try Again") { Task { await setup.deploy(replacing: true) } }.buttonStyle(.glassProminent)
            case .replaceExisting:
                Button("Set Up Again") { Task { await setup.deploy(replacing: true) } }.buttonStyle(.glass)
            case .done:
                Button("Done", action: close).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            default:
                Button("Cancel", action: close).buttonStyle(.glass).disabled(setup.phase == .deploying)
            }
        }
    }
}

private struct Card<Trailing: View, Extra: View>: View {
    let number: Int?
    let title: String
    let detail: String
    @ViewBuilder let trailing: Trailing
    @ViewBuilder var extra: Extra

    init(number: Int?, title: String, detail: String, @ViewBuilder trailing: () -> Trailing,
         @ViewBuilder extra: () -> Extra = { EmptyView() }) {
        self.number = number
        self.title = title
        self.detail = detail
        self.trailing = trailing()
        self.extra = extra()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                if let number {
                    Text("\(number)").font(.headline).frame(width: 28, height: 28)
                        .background(.tint.opacity(0.18), in: .circle)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                trailing
            }
            extra
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}

private struct StepIcon: View {
    let state: SharingSetup.StepState
    var body: some View {
        switch state {
        case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
        case .running: ProgressView().controlSize(.small).frame(width: 16)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}

private struct ErrorText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout).foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }
}
