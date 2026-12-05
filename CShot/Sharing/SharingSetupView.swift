import AppKit
import SwiftUI

/// The "Set Up Sharing" window: walks through Cloudflare signup and deploys the share Worker automatically.
final class SharingSetupWindow: NSObject, NSWindowDelegate {
    static let shared = SharingSetupWindow()
    private var window: NSWindow?

    func show() {
        NSApp.activate()
        if let window { window.makeKeyAndOrderFront(nil); return window.orderFrontRegardless() }
        let setup = SharingSetup()
        let view = SharingSetupView(setup: setup) { [weak self] in self?.window?.close() }
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: SharingSetupView.width, height: SharingSetupView.fullHeight),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.level = .floating   // stays above other windows while you hop to the browser and back
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.contentView = NSHostingView(rootView: view)
        w.center()
        Task { @MainActor [weak w] in
            for await compact in Observations({ setup.compact }) { w.map { Self.resize($0, compact: compact) } }
        }
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        window = w
    }

    func windowWillClose(_ notification: Notification) { window = nil }

    /// Shrinks to a slim bar (or back), keeping the top edge where it is.
    private static func resize(_ w: NSWindow, compact: Bool) {
        let height: CGFloat = compact ? SharingSetupView.compactHeight : SharingSetupView.fullHeight
        var frame = w.frameRect(forContentRect: CGRect(origin: .zero, size: CGSize(width: SharingSetupView.width, height: height)))
        frame.origin = CGPoint(x: w.frame.minX, y: w.frame.maxY - frame.height)
        w.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

struct SharingSetupView: View {
    static let width: CGFloat = 500
    /// 520 pt, or less on short screens (the steps then scroll).
    static var fullHeight: CGFloat { min(520, (NSScreen.main?.visibleFrame.height ?? 800) - 60) }
    static let compactHeight: CGFloat = 64
    @Bindable var setup: SharingSetup
    let close: () -> Void

    var body: some View {
        if setup.compact { compactBar } else { full }
    }

    /// Slim bar: what step you're on, and a button to expand again.
    private var compactBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "link.icloud").font(.title3).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text("Sharing setup").font(.callout.weight(.semibold))
                Text(phaseSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Expand", systemImage: "arrow.up.left.and.arrow.down.right") { setup.compact = false }
                .labelStyle(.iconOnly).buttonStyle(.glass).help("Show the full setup")
        }
        .padding(.horizontal, 16)
        .padding(.top, 22)   // clear the traffic lights in the transparent title bar
        .frame(width: Self.width, height: Self.compactHeight, alignment: .leading)
    }

    private var phaseSummary: String {
        switch setup.phase {
        case .token: "Step 1–2: paste your Cloudflare API token"
        case .choose: "Step 3: choose the address for your links"
        case .replaceExisting: "Already set up in this account"
        case .deploying: setup.waitLeft.map { "Waiting for DNS… \($0) s" } ?? "Setting up…"
        case .done(let url): "Ready on \(url.host() ?? "")"
        case .failed: "Something went wrong. Expand for details."
        case .removing: "Removing from Cloudflare…"
        case .removed: "Removed from Cloudflare"
        }
    }

    private var full: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ScrollView {
            GlassEffectContainer(spacing: 8) {
                VStack(spacing: 8) {
                    switch setup.phase {
                    case .token: accountStep; tokenStep; codeStep
                    case .choose: addressStep
                    case .replaceExisting: replaceStep
                    case .removing: removeProgress
                    case .removed: removedCard
                    case .deploying, .failed: progress
                    case .done(let url): done(url)
                    }
                }
            }
            }
            .scrollIndicators(.automatic)
            footer
        }
        .padding(.horizontal, 22)
        .padding(.top, 30)
        .padding(.bottom, 16)
        .frame(width: Self.width, height: Self.fullHeight)
        .overlay(alignment: .topTrailing) {
            Button("Make Smaller", systemImage: "arrow.down.right.and.arrow.up.left") { setup.compact = true }
                .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.small)
                .help("Shrink to a small bar while you work in other windows")
                .padding(14)
        }
        .animation(.snappy, value: setup.phase)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: "link.icloud").font(.system(size: 28, weight: .medium)).foregroundStyle(.tint)
            Text("Share links on your own domain").font(.title3.bold())
            Text("CShot puts a small Worker and an R2 bucket in your Cloudflare account. Your captures are stored there and shared from your domain. CShot never sees your Cloudflare password, and nothing passes through anyone else's servers.")
                .font(.callout).foregroundStyle(.secondary)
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
        Card(number: nil, title: "CShot sharing already exists in this account",
             detail: "Reconnect to keep using it from this Mac: the same bucket and domain, and every link keeps working. Other Macs then need a new setup code. Or paste another Mac's setup code instead.") {
            Image(systemName: "arrow.triangle.2.circlepath").font(.title2).foregroundStyle(.tint)
        } extra: {
            Button("Remove Everything from Cloudflare…", role: .destructive) { confirmRemove() }
                .buttonStyle(.borderless).font(.callout)
        }
    }

    private var removeProgress: some View {
        Card(number: nil, title: "Removing from Cloudflare", detail: "Deleting what CShot created in your account.") {
            EmptyView()
        } extra: {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(SharingSetup.removeSteps.indices, id: \.self) { i in
                    HStack(spacing: 10) { StepIcon(state: setup.removeStates[i]); Text(SharingSetup.removeSteps[i]) }
                }
            }
        }
    }

    private var removedCard: some View {
        Card(number: nil, title: "Removed", detail: "The Worker, domain, shared files and bucket are gone, and this Mac is disconnected. You can delete the API token in Cloudflare too.") {
            Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(.green)
        }
    }

    private func confirmRemove() {
        let alert = NSAlert()
        alert.messageText = "Remove CShot sharing from Cloudflare?"
        alert.informativeText = "This deletes the share Worker, detaches its domain, and deletes the bucket with every shared file. All links stop working. This can't be undone."
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Remove Everything").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { Task { await setup.removeEverything() } }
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
            Button("Remove CShot Sharing from This Account…", role: .destructive) { confirmRemove() }
                .buttonStyle(.borderless).font(.caption)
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
            ShareLiveStatusView(host: url.host() ?? url.absoluteString)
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
                Button("Reconnect This Mac") { Task { await setup.deploy(replacing: true) } }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            case .removed:
                Button("Done", action: close).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            case .done:
                Button("Done", action: close).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            default:
                Button("Cancel", action: close).buttonStyle(.glass).disabled(setup.phase == .deploying || setup.phase == .removing)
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
        .padding(.horizontal, 12).padding(.vertical, 10)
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
        case .stillWaiting: Image(systemName: "clock.fill").foregroundStyle(.orange)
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
