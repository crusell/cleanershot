import SwiftUI

/// "About CleanerShot": icon, version, author, license and a link to the source.
struct AboutView: View {
    private let info = Bundle.main.infoDictionary ?? [:]
    private var version: String {
        "Version \(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        VStack(spacing: 10) {
            // The designed logo itself, not the system's (possibly re-framed) app icon.
            Image("Logo")
                .resizable().interpolation(.high).frame(width: 128, height: 128)
                .accessibilityHidden(true)
            Text("CleanerShot").font(.title.bold())
            Text(version).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Text("A tiny, native screenshot and screen recorder for macOS.")
                .multilineTextAlignment(.center)
                .padding(.top, 4)
            VStack(spacing: 2) {
                Text("Made by Cristoffer Crusell")
                Text("© 2026 · Released under the MIT License")
            }
            .font(.callout).foregroundStyle(.secondary)
            HStack {
                Link("GitHub", destination: URL(string: "https://github.com/crusell/cleanershot")!)
                Text("·").foregroundStyle(.tertiary)
                Link("License", destination: URL(string: "https://github.com/crusell/cleanershot/blob/main/LICENSE")!)
            }
            .padding(.top, 6)
        }
        .padding(28)
        .frame(width: 340)
    }
}
