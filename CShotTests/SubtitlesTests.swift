import Testing
import Foundation

struct SubtitlesTests {
    private func words(_ text: String, from start: Double = 0, each: Double = 0.3) -> [Word] {
        text.split(separator: " ").enumerated().map { Word(start: start + Double($0) * each, end: start + Double($0 + 1) * each, text: $1 + " ") }
    }

    @Test func splitsAtSentencesAndPauses() {
        let cues = Subtitles.cues(from: words("Hello there. Open settings") + words("then wait", from: 5))
        #expect(cues.map(\.text) == ["Hello there.", "Open settings", "then wait"])
        #expect(cues[2].start == 5)
    }

    @Test func longSentencesAreSplit() {
        let text = Array(repeating: "wordy", count: 30).joined(separator: " ")   // 180 characters
        let cues = Subtitles.cues(from: words(text, each: 0.2))
        #expect(cues.allSatisfy { $0.text.count <= 84 && $0.text.count > 40 })
        #expect(cues.map(\.text).joined(separator: " ") == text)

        // At the pause, not exactly halfway.
        let paused = words(Array(repeating: "wordy", count: 8).joined(separator: " "), each: 0.2)
            + words(Array(repeating: "after", count: 10).joined(separator: " "), from: 1.9, each: 0.2)
        #expect(Subtitles.cues(from: paused).map(\.start) == [0, 1.9])
    }

    @Test func followsCuts() {
        var clips = Clips(duration: 10)
        _ = clips.split(at: 4)
        _ = clips.split(at: 6)
        clips.setCut(true, 1)
        let s = Subtitles(cues: [Cue(start: 1, end: 2, text: "a"), Cue(start: 3, end: 5, text: "half"), Cue(start: 3.9, end: 5.9, text: "mostly cut"),
                                 Cue(start: 4.5, end: 5, text: "cut"), Cue(start: 7, end: 8, text: "b")])
        #expect(s.edited(clips) == [Cue(start: 1, end: 2, text: "a"), Cue(start: 3, end: 4, text: "half"), Cue(start: 5, end: 6, text: "b")])
    }

    @Test func punctuationMayNotChangeWords() {
        let w = words("hej och välkommen öppna först")
        #expect(Subtitles.punctuate(w, as: "Hej och välkommen. Öppna först!")?.map(\.text) == ["Hej ", "och ", "välkommen. ", "Öppna ", "först! "])
        #expect(Subtitles.punctuate(w, as: "Hej och välkommen. Öppna sedan!") == nil)
        #expect(Subtitles.punctuate(w, as: "Hej!") == nil)
    }

    @Test func fixesHalvedTimingOnly() {
        let halved = [Word(start: 10, end: 10, text: "Hej "), Word(start: 10, end: 12, text: "och "), Word(start: 14, end: 15, text: "då")]
        #expect(Subtitles.fixTiming(halved, from: 10, to: 20).map(\.end) == [10, 14, 20])
        #expect(Subtitles.fixTiming(halved, from: 10, to: 15) == halved)
        let short = [Word(start: 10, end: 11, text: "Ja")]   // silence after it
        #expect(Subtitles.fixTiming(short, from: 10, to: 12) == short)
    }

    @Test func srtRoundTrip() {
        let cues = [Cue(start: 0.5, end: 2.25, text: "Hello"), Cue(start: 3661.001, end: 3662, text: "Later")]
        let srt = Subtitles.srt(cues)
        #expect(srt.hasPrefix("1\n00:00:00,500 --> 00:00:02,250\nHello\n\n2\n01:01:01,001 --> "))
        #expect(Subtitles.cues(fromSRT: srt) == cues)
        #expect(Subtitles.cues(fromSRT: "1\r\n00:00:01,000 --> 00:00:02,000\r\nTwo\r\nlines\r\n\r\n") == [Cue(start: 1, end: 2, text: "Two lines")])
    }
}
