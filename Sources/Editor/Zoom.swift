import CoreGraphics
import Foundation

struct Framing: Equatable {
    var scale: Double = 1
    var x: Double = 0
    var y: Double = 0

    /// x and y are the top-left of a viewport in normalized source coordinates.
    static func focused(on point: ZoomPoint, at scale: Double) -> Framing {
        let width = 1 / scale
        func origin(_ v: Double) -> Double { max(0, min(1 - width, v - width / 2)) }
        return Framing(scale: scale, x: origin(point.x), y: origin(point.y))
    }

    func interpolated(to end: Framing, at fraction: Double) -> Framing {
        let u = min(1, max(0, fraction))
        let ease = min(1, max(0, u * u * u * (u * (u * 6 - 15) + 10)))
        func mix(_ a: Double, _ b: Double) -> Double { (1 - ease) * a + ease * b }
        // Interpolate visible widths, so a zoom on an edge never reveals black.
        return Framing(scale: 1 / mix(1 / scale, 1 / end.scale), x: mix(x, end.x), y: mix(y, end.y))
    }

    func sourcePoint(x: Double, y: Double) -> CGPoint { CGPoint(x: self.x + x / scale, y: self.y + y / scale) }
    func screenPoint(_ point: ZoomPoint) -> CGPoint { CGPoint(x: (point.x - x) * scale, y: (point.y - y) * scale) }
}

struct ZoomCurve {
    private struct Key {
        let time: Double
        let framing: Framing
    }
    private var keys: [Key] = []
    private var points: [ZoomPoint] = []
    private let showRing: Bool

    init(_ edits: EditRecipe) {
        showRing = edits.showRing
        guard edits.zoomEnabled else { return }
        points = edits.points.filter(\.valid).sorted { $0.time < $1.time }
        var stops: [ZoomPoint] = []
        for p in points {
            // Anchor each burst to its first click. Moving the anchor with every
            // tap would defer the zoom indefinitely during rapid clicking.
            if let last = stops.last, p.time - last.time < (p.manual ? 0.32 : 0.52) {
                if p.manual { stops[stops.count - 1] = p }
            } else {
                stops.append(p)
            }
        }
        // Lead into clicks, pan between nearby clicks and settle back to full
        // frame only after a long enough gap. Don't pulse on a double-click.
        for (index, p) in stops.enumerated() {
            let focus = Framing.focused(on: p, at: edits.magnification)
            let end = p.time + 0.13
            let gap = edits.hold + 1.3
            if index == 0 || p.time - stops[index - 1].time > gap {
                keys.append(Key(time: p.time - 0.55, framing: Framing()))
            } else if let previous = keys.last {
                keys.append(Key(time: max(previous.time, end - 0.65), framing: previous.framing))
            }
            keys.append(Key(time: end, framing: focus))
            if index == stops.count - 1 || stops[index + 1].time - p.time > gap {
                keys.append(Key(time: p.time + edits.hold, framing: focus))
                keys.append(Key(time: p.time + edits.hold + 0.72, framing: Framing()))
            }
        }
    }

    private func next<T>(in list: [T], after time: Double, _ key: (T) -> Double) -> Int {
        var lo = 0
        var hi = list.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if key(list[mid]) <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    func framing(at time: Double) -> Framing {
        let i = next(in: keys, after: time) { $0.time }
        guard i > 0, i < keys.count else { return Framing() }
        let a = keys[i - 1]
        let b = keys[i]
        return a.framing.interpolated(to: b.framing, at: (time - a.time) / (b.time - a.time))
    }

    func ring(at time: Double) -> (point: ZoomPoint, progress: Double)? {
        guard showRing else { return nil }
        let i = next(in: points, after: time) { $0.time }
        guard i > 0 else { return nil }
        let progress = (time - points[i - 1].time) / 0.52
        return progress < 1 ? (points[i - 1], progress) : nil
    }
}
