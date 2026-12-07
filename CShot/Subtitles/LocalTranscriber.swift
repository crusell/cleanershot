import AVFoundation
import FoundationModels
import Speech

/// Transcribes on this Mac with Apple's speech models. Nothing is sent anywhere.
nonisolated enum LocalTranscriber {
    /// Everything either model understands.
    static func languages() async -> [Locale] {
        var all: [String: Locale] = [:]
        for l in await DictationTranscriber.supportedLocales + SpeechTranscriber.supportedLocales { all[l.identifier(.bcp47)] = l }
        return Array(all.values)
    }

    /// The user's own language if it's supported, else US English.
    static func defaultLanguage() async -> String {
        for id in Locale.preferredLanguages {
            if let l = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: id)) { return l.identifier(.bcp47) }
        }
        return "en-US"
    }

    @concurrent
    static func transcribe(_ audio: URL, language: String, status: @MainActor @Sendable (String) -> Void) async throws -> [Cue] {
        let locale = Locale(identifier: language)
        // The newer model is better, but knows fewer languages and Macs.
        // (supportedLocale(equivalentTo:) also names languages it doesn't have, such as Swedish.)
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
           await SpeechTranscriber.supportedLocales.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) {
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            try await install(module, locale, status)
            return Subtitles.cues(from: try await run(module, on: audio) { $0.text })
        }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: locale) else { throw SubtitleError.language }
        let module = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [],
                                          attributeOptions: [.audioTimeRange])
        try await install(module, locale, status)
        let words = try await run(module, on: audio) { $0.text }
        return Subtitles.cues(from: try await punctuate(words, locale, status))
    }

    private static func install(_ module: any SpeechModule, _ locale: Locale, _ status: @MainActor @Sendable (String) -> Void) async throws {
        // macOS lets an app hold on to a few languages only.
        let held = await AssetInventory.reservedLocales
        if held.count >= AssetInventory.maximumReservedLocales, !held.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) {
            await AssetInventory.release(reservedLocale: held[0])
        }
        try await AssetInventory.reserve(locale: locale)
        // There's a request even when the language is already here, and running that one can fail.
        if await AssetInventory.status(forModules: [module]) != .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            await status("Downloading the language from Apple…")
            try await request.downloadAndInstall()
        }
        await status("Transcribing on this Mac…")
    }

    private static func run<M: SpeechModule>(_ module: M, on audio: URL, text: @escaping @Sendable (M.Result) -> AttributedString) async throws -> [Word] {
        let analyzer = SpeechAnalyzer(modules: [module])
        async let words = {
            var words: [Word] = []
            for try await result in module.results {
                let text = text(result)
                var part: [Word] = []
                for run in text.runs {
                    let piece = String(text[run.range].characters)
                    if let time = run.audioTimeRange {
                        part.append(Word(start: time.start.seconds, end: time.end.seconds, text: piece))
                    } else if !part.isEmpty {
                        part[part.count - 1].text += piece
                    }
                }
                if !part.isEmpty { part[part.count - 1].text += " " }
                words += Subtitles.fixTiming(part, from: result.range.start.seconds, to: result.range.end.seconds)
            }
            return words
        }()
        try await withTaskCancellationHandler {
            if let end = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: audio)) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
        try Task.checkCancellation()
        return try await words
    }

    /// The dictation model leaves out most punctuation. Apple Intelligence adds it, when it's on; the words stay as they were heard.
    private static func punctuate(_ words: [Word], _ locale: Locale, _ status: @MainActor @Sendable (String) -> Void) async throws -> [Word] {
        let model = SystemLanguageModel.default
        guard model.isAvailable, model.supportsLocale(locale) else { return words }
        await status("Adding punctuation…")
        var result: [Word] = []
        for start in stride(from: 0, to: words.count, by: 60) {
            try Task.checkCancellation()
            let part = Array(words[start..<min(start + 60, words.count)])
            let session = LanguageModelSession(instructions: """
                You add punctuation and capital letters to transcribed speech. Keep every word, in the same language and order. \
                Never add, remove, translate or answer anything. Reply with only the text.
                """)
            let reply = try? await session.respond(to: part.map(\.text).joined(), options: GenerationOptions(samplingMode: .greedy)).content
            result += reply.flatMap { Subtitles.punctuate(part, as: $0) } ?? part
        }
        return result
    }
}
