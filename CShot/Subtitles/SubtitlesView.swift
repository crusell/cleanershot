import SwiftUI

/// Where subtitles are made.
enum SubtitleEngine: String, CaseIterable {
    case mac, eave
    var title: String { self == .mac ? "This Mac" : "Eave" }
}

/// Engine and language, used in Settings and in the video editor.
struct SubtitleOptions: View {
    @Bindable private var settings = Settings.shared
    @State private var languages: [(id: String, name: String)] = []

    var body: some View {
        Picker("Transcribe with", selection: $settings.subtitleEngine) {
            ForEach(SubtitleEngine.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        Picker("Spoken language", selection: $settings.subtitleLanguage) {
            ForEach(languages, id: \.id) { Text($0.name).tag($0.id) }
        }
        .task {
            if settings.subtitleLanguage.isEmpty { settings.subtitleLanguage = await LocalTranscriber.defaultLanguage() }
            languages = await LocalTranscriber.languages().map { ($0.identifier(.bcp47), name($0.identifier)) }
                .sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
        }
        if settings.subtitleEngine == .eave {
            Picker("Translate to", selection: $settings.subtitleTranslation) {
                Text("Don't translate").tag("")
                ForEach(EaveLogin.languages, id: \.self) { Text(name($0)).tag($0) }
            }
        }
    }

    private func name(_ id: String) -> String { Locale.current.localizedString(forIdentifier: id) ?? id }
}

/// Settings › Subtitles.
struct SubtitleSettings: View {
    @Bindable private var settings = Settings.shared
    private let account = EaveAccount.shared
    @State private var server = ""
    @State private var key = ""
    @State private var accessID = ""
    @State private var accessSecret = ""
    @State private var connecting = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                SubtitleOptions()
            } footer: {
                note(settings.subtitleEngine == .mac
                     ? "Uses Apple's speech models. The sound never leaves this Mac. A new language is downloaded from Apple the first time. Where Apple's model leaves out punctuation, Apple Intelligence adds it if it's on."
                     : "Sends the recording's sound, without the parts you've deleted, to your Eave server. CleanerShot deletes it there once the subtitles are ready.")
            }
            if settings.subtitleEngine == .eave { eave }
            Section {} footer: { note("Make subtitles in the video editor: choose Edit & Export on a recording with sound, then Subtitles…") }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var eave: some View {
        if let login = account.login {
            Section("Eave") {
                LabeledContent("Connected to", value: login.server.host() ?? "")
                Button("Disconnect", role: .destructive) { account.disconnect() }
            }
        } else {
            Section {
                TextField("Server", text: $server, prompt: Text("eave.example.com"))
                SecureField("API key", text: $key)
                TextField("Access client ID", text: $accessID)
                SecureField("Access client secret", text: $accessSecret)
                HStack {
                    if let error { Text(error).font(.callout).foregroundStyle(.red) }
                    Spacer()
                    if connecting { ProgressView().controlSize(.small) }
                    Button("Connect") { connect() }.disabled(server.isEmpty || key.isEmpty || connecting)
                }
            } header: {
                Text("Eave")
            } footer: {
                note("Copy these from the API keys page in Eave. They're kept in your Keychain.")
            }
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.secondary) }

    private func connect() {
        guard let url = EaveLogin.server(server) else { error = "That isn't a valid https address."; return }
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let login = EaveLogin(server: url, key: clean(key), accessID: clean(accessID), accessSecret: clean(accessSecret))
        connecting = true
        error = nil
        Task {
            do {
                try await account.connect(login)
                (server, key, accessID, accessSecret) = ("", "", "", "")
            } catch { self.error = error.localizedDescription }
            connecting = false
        }
    }
}

/// The video editor's popover: make subtitles, then correct them.
struct SubtitlesView: View {
    @Bindable var model: VideoEditorModel

    var body: some View {
        if model.subtitles.cues.isEmpty || model.isTranscribing { create } else { edit }
    }

    private var create: some View {
        Form {
            Section { SubtitleOptions() }.disabled(model.isTranscribing)
            Section {
                HStack {
                    if let progress = model.subtitleProgress, model.isTranscribing { ProgressView(value: progress).frame(width: 80) }
                    else if model.isTranscribing { ProgressView().controlSize(.small) }
                    Text(model.subtitleStatus).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    if model.isTranscribing { Button("Cancel") { model.cancelSubtitles() } }
                    else { Button("Create Subtitles") { model.createSubtitles() }.buttonStyle(.glassProminent) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 400, height: 250)
    }

    private var edit: some View {
        VStack(spacing: 10) {
            Toggle("Show in the video", isOn: $model.subtitles.inVideo).frame(maxWidth: .infinity, alignment: .leading)
            ScrollView {
                LazyVStack(spacing: 6) {
                    // Each row has its own cue: SwiftUI can redraw a row after its cue is gone from the list.
                    ForEach(Array(model.subtitles.cues.enumerated()), id: \.offset) { i, cue in
                        HStack(alignment: .firstTextBaseline) {
                            Button(Duration.seconds(cue.start).formatted(.time(pattern: .minuteSecond))) {
                                model.seek(cue.start + 0.01)
                            }
                            .buttonStyle(.link).monospacedDigit().help("Go to this moment")
                            TextField("Left out", text: text(i), axis: .vertical).textFieldStyle(.roundedBorder)
                        }
                    }
                }
            }
            HStack {
                Button("Remove", role: .destructive) { model.subtitles = Subtitles() }.help("Remove the subtitles, to make new ones")
                Spacer()
                Button("Save .srt…") { model.saveSRT() }
            }
        }
        .padding(14)
        .frame(width: 440, height: 420)
    }

    private func text(_ i: Int) -> Binding<String> {
        Binding { model.subtitles.cues.indices.contains(i) ? model.subtitles.cues[i].text : "" }
            set: { if model.subtitles.cues.indices.contains(i) { model.subtitles.cues[i].text = $0 } }
    }
}
