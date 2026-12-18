import Foundation

/// Screen frames, audio packets, camera samples and clicks share host time.
/// An event delivered out of order across a pause must not leak paused material.
struct Timeline {
    private(set) var start: Double?
    private(set) var pausedAt: Double?
    private var skipped = 0.0
    private var lastResume = 0.0
    var paused: Bool { pausedAt != nil }

    mutating func begin(at time: Double) {
        guard start == nil else { return }
        start = time
        lastResume = time
    }

    mutating func pause(at time: Double) {
        guard start != nil, !paused else { return }
        pausedAt = max(time, lastResume)
    }

    mutating func resume(at time: Double) {
        guard let pause = pausedAt else { return }
        skipped += max(0, time - pause)
        pausedAt = nil
        lastResume = max(time, pause)
    }

    func elapsed(at time: Double) -> Double {
        guard let start else { return 0 }
        return max(0, (pausedAt ?? time) - start - skipped)
    }

    func stamp(_ time: Double) -> Double? {
        guard start != nil, !paused, time >= lastResume else { return nil }
        return elapsed(at: time)
    }
}

/// Some devices timestamp against a device-relative clock. Rebase those once,
/// retaining the original packet spacing instead of using callback arrival time.
struct PacketClock {
    private var offset: Double?
    mutating func host(_ time: Double, arrived: Double) -> Double {
        guard time.isFinite else { return arrived }
        if offset == nil || abs(time + (offset ?? 0) - arrived) > 3 {
            offset = abs(time - arrived) < 3 ? 0 : arrived - time
        }
        return time + (offset ?? 0)
    }
}
