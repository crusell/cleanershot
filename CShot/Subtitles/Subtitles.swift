import Foundation

/// One line (or two) of subtitles, in seconds of the original recording.
nonisolated struct Cue: Codable, Equatable, Sendable {
    var start: Double
    var end: Double
    var text: String
}

/// A transcribed word. `text` keeps the spaces around it, so languages without spaces work too.
nonisolated struct Word: Equatable, Sendable {
    var start: Double
    var end: Double
    var text: String
}

/// A recording's subtitles, kept in an extended attribute like its cuts.
nonisolated struct Subtitles: Codable, Equatable, Sendable {
    var cues: [Cue] = []
    /// Drawn into the video; otherwise they're only for saving as .srt.
    var inVideo = true

    private static let attribute = "com.cshot.subtitles.v1"
    private static let longest = 84, longestTime = 7.0   // two lines of 42 characters
    private static let pause = 0.5

    /// In edited time, for the video with `clips` left out. A cue that is mostly cut goes away.
    func edited(_ clips: Clips) -> [Cue] {
        cues.compactMap { cue in
            let start = clips.nearestEdited(cue.start), end = clips.nearestEdited(cue.end)
            let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard end > start, end - start >= (cue.end - cue.start) / 2, !text.isEmpty else { return nil }
            return Cue(start: start, end: end, text: text)
        }
    }

    // MARK: From words

    /// Splits at sentence ends and pauses, and long sentences into parts.
    static func cues(from words: [Word]) -> [Cue] {
        var sentences: [[Word]] = []
        for word in words {
            if let last = sentences.last?.last, !endsSentence(last.text), word.start - last.end < pause {
                sentences[sentences.count - 1].append(word)
            } else {
                sentences.append([word])
            }
        }
        var cues = sentences.flatMap(split)
        // Short ones stay up for a second, if there's room.
        for i in cues.indices {
            let limit = i + 1 < cues.count ? cues[i + 1].start : .infinity
            cues[i].end = max(cues[i].end, min(cues[i].start + 1, limit))
        }
        return cues
    }

    /// Halves a long sentence until its parts fit, at the clearest pause around the middle.
    private static func split(_ words: [Word]) -> [Cue] {
        let length = words.reduce(0) { $0 + $1.text.count }
        guard length > longest || words[words.count - 1].end - words[0].start > longestTime, words.count > 1 else {
            let text = words.map(\.text).joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return text.isEmpty ? [] : [Cue(start: words[0].start, end: words[words.count - 1].end, text: text)]
        }
        var best = (index: 1, score: -Double.infinity), before = 0
        for i in 1..<words.count {
            before += words[i - 1].text.count
            let offCenter = abs(Double(before) / Double(length) - 0.5)
            let score = (words[i].start - words[i - 1].end) - offCenter * (offCenter > 0.3 ? 10 : 0.5)
            if score > best.score { best = (i, score) }
        }
        return split(Array(words[..<best.index])) + split(Array(words[best.index...]))
    }

    private static func endsSentence(_ text: String) -> Bool {
        text.last { !$0.isWhitespace }.map { ".?!…。？！".contains($0) } ?? false
    }

    /// Apple's dictation model sometimes (macOS 26.7) times the words of a result at double speed, so they end halfway
    /// through it. Those results also start with a word of no length; only with both signs are the words stretched.
    static func fixTiming(_ words: [Word], from start: Double, to end: Double) -> [Word] {
        guard let first = words.first, let last = words.last, first.start == first.end,
              (0.4...0.55).contains((last.end - start) / (end - start)) else { return words }
        return words.map { Word(start: start + ($0.start - start) * 2, end: min(start + ($0.end - start) * 2, end), text: $0.text) }
    }

    /// `words` written the way `text` has them (punctuation, capitals), or nil when `text` changed any of the words.
    static func punctuate(_ words: [Word], as text: String) -> [Word]? {
        func plain(_ s: some StringProtocol) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let new = text.split(whereSeparator: \.isWhitespace)
        guard new.count == words.count, zip(new, words).allSatisfy({ plain($0) == plain($1.text) }) else { return nil }
        return zip(new, words).map { Word(start: $1.start, end: $1.end, text: $0 + " ") }
    }

    // MARK: SRT

    static func srt(_ cues: [Cue]) -> String {
        func stamp(_ t: Double) -> String {
            let ms = Int((t * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
        }
        return cues.enumerated().map { "\($0 + 1)\n\(stamp($1.start)) --> \(stamp($1.end))\n\($1.text)\n" }.joined(separator: "\n")
    }

    static func cues(fromSRT srt: String) -> [Cue] {
        func seconds(_ s: Substring) -> Double? {
            let p = s.trimmingCharacters(in: .whitespaces).replacing(",", with: ".").split(separator: ":").compactMap { Double($0) }
            return p.count == 3 && p.allSatisfy(\.isFinite) ? p[0] * 3600 + p[1] * 60 + p[2] : nil
        }
        return srt.replacing("\r\n", with: "\n").split(separator: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let times = lines[i].split(separator: "-->")
            let text = lines[(i + 1)...].joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard times.count == 2, let start = seconds(times[0]), let end = seconds(times[1]), end > start, !text.isEmpty else { return nil }
            return Cue(start: start, end: end, text: text)
        }
    }

    // MARK: Saved with the recording

    func save(to url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        ExtendedAttribute.write(data, Self.attribute, to: url)
    }

    static func load(from url: URL) -> Subtitles {
        ExtendedAttribute.read(attribute, from: url).flatMap { try? JSONDecoder().decode(Subtitles.self, from: $0) } ?? Subtitles()
    }
}
