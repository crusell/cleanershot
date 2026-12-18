import Testing

struct EaveProgressTests {
    @Test func queuedShowsTheIntervalWithoutABar() {
        var p = EaveProgress()
        let r = p.update(status: "queued", eta: EaveETA(queue_position: 2, ready_in_min: 10, ready_in_max: 20), now: 0)
        #expect(r.text == "In Eave's queue, ready in 10–20 minutes")
        #expect(r.fraction == nil)
        #expect(p.update(status: "queued", eta: EaveETA(ready_in_min: 30), now: 3).text == "In Eave's queue, ready in 30+ minutes")
    }

    @Test func waitingForAWorkerHasNoBar() {
        var p = EaveProgress()
        #expect(p.update(status: "queued", eta: EaveETA(waiting_for_worker: true), now: 0).fraction == nil)
    }

    @Test func processingFillsFromTimeLeft() {
        var p = EaveProgress()
        #expect(p.update(status: "processing", eta: EaveETA(seconds_left: 90), now: 100).fraction == 0)
        let half = p.update(status: "processing", eta: EaveETA(seconds_left: 60), now: 160)
        #expect(half.fraction == 0.5)
        #expect(half.text == "Transcribing with Eave, about a minute left")
        #expect(p.update(status: "processing", eta: EaveETA(seconds_left: 61), now: 161).text == "Transcribing with Eave, about 2 minutes left")
    }

    @Test func neverGoesBackOrFillsUp() {
        var p = EaveProgress()
        _ = p.update(status: "processing", eta: EaveETA(seconds_left: 10), now: 0)
        let ahead = p.update(status: "processing", eta: EaveETA(seconds_left: 10), now: 30)   // 0.75
        let behind = p.update(status: "processing", eta: EaveETA(seconds_left: 300), now: 33)  // the estimate grew
        #expect(behind.fraction == ahead.fraction)
        let over = p.update(status: "processing", eta: EaveETA(seconds_left: 0), now: 400)
        #expect(over.fraction == 0.99)
        #expect(over.text == "Transcribing with Eave, almost done")
    }

    @Test func withoutAnEstimateItSaysSo() {
        var p = EaveProgress()
        let r = p.update(status: "processing", eta: nil, now: 0)
        #expect(r.text == "Transcribing with Eave…")
        #expect(r.fraction == nil)
    }
}
