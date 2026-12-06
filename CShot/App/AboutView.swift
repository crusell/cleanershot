import SwiftUI

/// "About CleanerShot": icon, version, author, license and a link to the source.
struct AboutView: View {
    private let info = Bundle.main.infoDictionary ?? [:]
    private var version: String { info["CFBundleShortVersionString"] as? String ?? "?" }
    private var build: String { info["CFBundleVersion"] as? String ?? "?" }

    var body: some View {
        VStack(spacing: 0) {
            // The designed logo itself, not the system's (possibly re-framed) app icon.
            Image("Logo")
                .resizable().interpolation(.high).frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                .accessibilityHidden(true)

            Text("CleanerShot")
                .font(.largeTitle.bold())
                .padding(.top, 14)
                .accessibilityAddTraits(.isHeader)

            Text("Version \(version) (\(build))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .glassEffect(.regular, in: .capsule)
                .padding(.top, 8)
                .accessibilityLabel("Version \(version), build \(build)")

            Text("A tiny, native screenshot and screen recorder for macOS.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)

            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Link(destination: URL(string: "https://github.com/crusell/cleanershot")!) {
                        Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityHint("Opens the source code in your browser")
                    Link(destination: URL(string: "https://github.com/crusell/cleanershot/blob/main/LICENSE")!) {
                        Label("License", systemImage: "doc.text")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityHint("Opens the MIT License in your browser")
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
            .padding(.top, 20)

            VStack(spacing: 2) {
                Text("Made by Cristoffer Crusell")
                Text("© 2026 · Released under the MIT License")
            }
            .font(.footnote).foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.top, 18)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 24)
        .frame(width: 340)
    }
}
