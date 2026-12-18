import Foundation

/// Eave's time estimate for an unfinished job. Minutes while queued, seconds once processing.
nonisolated struct EaveETA: Decodable, Equatable, Sendable {
    var queue_position: Int?
    var ready_in_min: Double?
    var ready_in_max: Double?   // nil for the last, open-ended interval
    var seconds_left: Double?
    var waiting_for_worker: Bool?
}

/// Turns Eave's estimates into a status line and how much is done, 0...1 (nil when it can't tell).
nonisolated struct EaveProgress {
    private var started: Double?   // when the job was first seen processing with an estimate
    private var done = 0.0

    /// `now` in seconds on any clock that only goes forward.
    mutating func update(status: String, eta: EaveETA?, now: Double) -> (text: String, fraction: Double?) {
        if eta?.waiting_for_worker == true { return ("Waiting for an Eave worker…", nil) }
        if status == "processing", let left = eta?.seconds_left {
            let started = started ?? now
            self.started = started
            let elapsed = now - started
            // Never backwards, and never full before the job is.
            done = max(done, min(elapsed / max(elapsed + left, 1), 0.99))
            let text = left <= 0 ? "almost done" : left < 60 ? "less than a minute left" : left <= 60 ? "about a minute left" : "about \(Int((left / 60).rounded(.up))) minutes left"
            return ("Transcribing with Eave, \(text)", done)
        }
        if status == "queued", let low = eta?.ready_in_min {
            let when = eta?.ready_in_max.map { "\(Int(low))–\(Int($0)) minutes" } ?? "\(Int(low))+ minutes"
            return ("In Eave's queue, ready in \(when)", nil)
        }
        return ("Transcribing with Eave…", started == nil ? nil : done)
    }
}

