//
//  ProfilePath.swift
//  What a profile cut actually does once the offset is known: which way round it
//  runs, where it leaves material standing, and how it enters and leaves the wall.
//
//  These are operations on `InputCurve`, which is why they live here beside it —
//  and because this package has a test suite while the app target does not.  The
//  *policy* stays in the app: nothing here knows what a tool side or a cut
//  direction is, only which way round the loop should wind and which side the
//  waste is on.
//
//  Travel direction is the whole of climb versus conventional.  With a right-hand
//  cutter the work has to be on the right of travel for the tooth to enter at full
//  chip thickness, so climb milling runs *clockwise* around the outside of a part
//  and *counter-clockwise* around the inside of a hole.  Getting it backwards does
//  not fail — it cuts the part with a worse finish and more deflection, and in
//  aluminium it is the difference between a clean wall and a rubbing, squealing
//  cutter.
//

import Foundation

extension Point2D: Equatable {
    public static func == (a: Point2D, b: Point2D) -> Bool { a.x == b.x && a.y == b.y }
}

// MARK: - A cut at one depth

/// A point on a cut path.  Z varies along the path only where a tab lifts it.
public struct PathPoint: Sendable, Equatable {
    public let x, y, z: Double
    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
    public var xy: Point2D { Point2D(x, y) }
}

/// One span of a cut path.  Arcs survive wherever they can: a controller cuts G2/G3
/// exactly, and a chord fan is both longer to send and rougher to follow.
public enum PathMove: Sendable, Equatable {
    case line(to: PathPoint)
    /// `centre` is absolute, as `InputCurve.Vertex` carries it.
    case arc(to: PathPoint, centre: Point2D, ccw: Bool)

    public var end: PathPoint {
        switch self {
        case .line(let p), .arc(let p, _, _): return p
        }
    }
}

/// A closed cut at one depth: where to plunge, then the moves in order.
public struct CutPath: Sendable {
    /// Where the tool goes down.  With a lead-in this is off the wall, in the waste.
    public let start: PathPoint
    public let moves: [PathMove]
    public init(start: PathPoint, moves: [PathMove]) { self.start = start; self.moves = moves }
}

/// Material left standing so a through cut does not release the part.
///
/// `position` is a fraction of the path length **in travel order**, so reversing the
/// cut direction mirrors where the tabs land — they are positions on a path, not
/// landmarks on the part.
public struct TabSpec: Sendable, Equatable {
    /// 0…1 along the path; values outside wrap.
    public var position: Double
    /// Length of the full-height plateau, along the path.
    public var width: Double
    /// Length of the ramp up and the ramp down, each, outside the plateau.
    public var rampLength: Double
    /// Absolute Z of the tab's top.  A tab is measured from the bottom of the cut,
    /// not from the layer being cut, so this is the same for every layer and the
    /// layers above it simply never reach it.
    public var topZ: Double

    public init(position: Double, width: Double, rampLength: Double, topZ: Double) {
        self.position = position
        self.width = width
        self.rampLength = rampLength
        self.topZ = topZ
    }
}

/// A tangential arc onto or off the wall.  `free` is the end away from the profile —
/// where the tool plunges for a lead-in, or ends up for a lead-out.
public struct LeadArc: Sendable, Equatable {
    public let free: Point2D
    public let centre: Point2D
    public let ccw: Bool
}

// MARK: - Direction, tangents, length

public extension InputCurve {

    /// The same loop wound the requested way.  See the file header: this is the only
    /// thing that distinguishes climb from conventional.
    func oriented(counterClockwise: Bool) -> InputCurve {
        isCCW == counterClockwise ? self : reversed()
    }

    /// Unit tangent leaving the start point, in travel order.
    var startTangent: Point2D? {
        guard vertices.count >= 2 else { return nil }
        let p = Point2D(vertices[0].x, vertices[0].y)
        return Self.tangent(of: vertices[1], from: p, at: p)
    }

    /// Unit tangent arriving at the last point, in travel order.
    var endTangent: Point2D? {
        guard vertices.count >= 2 else { return nil }
        let seg = vertices[vertices.count - 1]
        let from = Point2D(vertices[vertices.count - 2].x, vertices[vertices.count - 2].y)
        return Self.tangent(of: seg, from: from, at: Point2D(seg.x, seg.y))
    }

    /// Path length, arcs measured along the sweep rather than across the chord.
    var pathLength: Double {
        guard vertices.count >= 2 else { return 0 }
        var total = 0.0
        var cur = Point2D(vertices[0].x, vertices[0].y)
        for v in vertices.dropFirst() {
            let end = Point2D(v.x, v.y)
            if v.type == 0 {
                total += (end - cur).length
            } else {
                let c = Point2D(v.cx, v.cy)
                let r = (cur - c).length
                total += r * Self.sweep(from: cur, to: end, centre: c, ccw: v.type == 1)
            }
            cur = end
        }
        return total
    }

    // MARK: Internals

    /// Tangent of one segment at the point `at`, which must be the segment's start or end.
    private static func tangent(of seg: Vertex, from start: Point2D, at p: Point2D) -> Point2D? {
        if seg.type == 0 {
            let d = Point2D(seg.x, seg.y) - start
            return d.length > 0 ? Point2D(d.x / d.length, d.y / d.length) : nil
        }
        let radial = p - Point2D(seg.cx, seg.cy)
        guard radial.length > 0 else { return nil }
        // Velocity on a circle is the radius turned a quarter turn the way it sweeps.
        let t = seg.type == 1 ? Point2D(-radial.y, radial.x) : Point2D(radial.y, -radial.x)
        return Point2D(t.x / t.length, t.y / t.length)
    }

    /// Positive sweep angle from one point to another about a centre.
    private static func sweep(from a: Point2D, to b: Point2D, centre c: Point2D, ccw: Bool) -> Double {
        let a0 = atan2(a.y - c.y, a.x - c.x)
        let a1 = atan2(b.y - c.y, b.x - c.x)
        var s = ccw ? a1 - a0 : a0 - a1
        while s <= 0 { s += 2 * .pi }
        return s
    }
}

// MARK: - Tabs

public extension InputCurve {

    /// Walk the loop at `floorZ`, rising to each tab's top across it and ramping
    /// either side.  The run starts and ends at the curve's start point.
    ///
    /// Arcs are flattened here, because a tab cuts across whatever span it lands on
    /// and a partial arc at a changing Z is not an arc a controller can take.  Only
    /// the layers that actually reach below a tab top need this; the layers above
    /// keep their arcs.  `accuracy` is a maximum chord length.
    func tabbedPoints(tabs: [TabSpec], floorZ: Double,
                      accuracy: Double = 0.25) -> [PathPoint] {
        var pts = linearized(accuracy: accuracy).vertices.map { Point2D($0.x, $0.y) }
        guard pts.count >= 2 else { return pts.map { PathPoint(x: $0.x, y: $0.y, z: floorZ) } }
        // Close the run, so arc length runs the whole way round and a tab may sit on
        // the seam.
        if pts[0] != pts[pts.count - 1] { pts.append(pts[0]) }

        var s: [Double] = [0]
        for i in 1..<pts.count { s.append(s[i - 1] + (pts[i] - pts[i - 1]).length) }
        let total = s[s.count - 1]
        guard total > 0 else { return pts.map { PathPoint(x: $0.x, y: $0.y, z: floorZ) } }

        let live = tabs.filter { ($0.width > 0 || $0.rampLength > 0) && $0.topZ > floorZ }
        guard !live.isEmpty else {
            return zip(pts, s).map { PathPoint(x: $0.0.x, y: $0.0.y, z: floorZ) }
        }

        // Sample wherever a tab's shape has a corner, so the plateau and the ramps
        // come out as straight runs rather than whatever the flattening happened to
        // land on.
        var cuts: [Double] = []
        for t in live {
            let centre = (t.position - t.position.rounded(.down)) * total
            let half = min(t.width / 2, total / 2)
            for d in [half, half + t.rampLength] where d > 0 {
                cuts.append(wrap(centre - d, total))
                cuts.append(wrap(centre + d, total))
            }
            cuts.append(centre)
        }

        var samples: [(Point2D, Double)] = Array(zip(pts, s))
        for c in cuts.sorted() {
            guard let i = (1..<pts.count).first(where: { s[$0] >= c }) else { continue }
            let span = s[i] - s[i - 1]
            guard span > 1e-12 else { continue }
            let f = (c - s[i - 1]) / span
            guard f > 1e-9, f < 1 - 1e-9 else { continue }
            let p = Point2D(pts[i - 1].x + (pts[i].x - pts[i - 1].x) * f,
                            pts[i - 1].y + (pts[i].y - pts[i - 1].y) * f)
            samples.append((p, c))
        }
        samples.sort { $0.1 < $1.1 }

        return samples.map { (p, at) in
            PathPoint(x: p.x, y: p.y, z: Self.tabZ(at: at, total: total, tabs: live, floorZ: floorZ))
        }
    }

    /// Z at arc length `at`: the floor, except over a tab.  Overlapping tabs merge,
    /// since the tool can only take the highest of them.
    private static func tabZ(at: Double, total: Double, tabs: [TabSpec],
                             floorZ: Double) -> Double {
        var z = floorZ
        for t in tabs {
            let centre = (t.position - t.position.rounded(.down)) * total
            // Distance the short way round, so a tab on the seam works like any other.
            let raw = abs(at - centre)
            let d = min(raw, total - raw)
            let half = min(t.width / 2, total / 2)
            let here: Double
            if d <= half {
                here = t.topZ
            } else if t.rampLength > 0, d <= half + t.rampLength {
                here = floorZ + (t.topZ - floorZ) * (1 - (d - half) / t.rampLength)
            } else {
                here = floorZ
            }
            z = max(z, here)
        }
        return z
    }
}

private func wrap(_ v: Double, _ total: Double) -> Double {
    let m = v.truncatingRemainder(dividingBy: total)
    return m < 0 ? m + total : m
}

// MARK: - Leads

public extension InputCurve {

    /// A tangential arc onto the wall (`atStart`) or off it.
    ///
    /// The arc swings into the waste, so the plunge happens clear of the finished
    /// wall and the cutter arrives already moving along it — no dwell mark where it
    /// went down, and no full-radial-width bite on entry.
    ///
    /// `wasteOnLeft` is the side of travel the waste is on, which the caller knows
    /// from the tool side and the winding: outside a part the waste is the curve's
    /// exterior, inside a hole it is the interior.
    func lead(radius: Double, sweep: Double = .pi / 2,
              wasteOnLeft: Bool, atStart: Bool) -> LeadArc? {
        guard radius > 0, sweep > 0, vertices.count >= 2 else { return nil }
        guard let t = atStart ? startTangent : endTangent else { return nil }
        let anchor = atStart
            ? Point2D(vertices[0].x, vertices[0].y)
            : Point2D(vertices[vertices.count - 1].x, vertices[vertices.count - 1].y)

        // Left of travel is the tangent turned a quarter turn counter-clockwise.
        let left = Point2D(-t.y, t.x)
        let n = wasteOnLeft ? left : Point2D(-left.x, -left.y)
        let centre = Point2D(anchor.x + radius * n.x, anchor.y + radius * n.y)

        // Curving towards the waste means turning that way: left-hand waste is a CCW
        // arc.  A lead-in winds *backwards* from the anchor to find where to start.
        let ccw = wasteOnLeft
        let turn = (ccw ? sweep : -sweep) * (atStart ? -1 : 1)
        let r = Point2D(anchor.x - centre.x, anchor.y - centre.y)
        let free = Point2D(centre.x + r.x * cos(turn) - r.y * sin(turn),
                           centre.y + r.x * sin(turn) + r.y * cos(turn))
        return LeadArc(free: free, centre: centre, ccw: ccw)
    }
}

// MARK: - The whole cut

public extension InputCurve {

    /// One depth of a profile cut: leads, tabs and all.
    ///
    /// - A tab affects only the layers that cut below its top; above that the layer
    ///   keeps its arcs.
    /// - A lead radius of `nil` means no lead; the cut plunges on the wall.
    func cutPath(floorZ: Double,
                 tabs: [TabSpec] = [],
                 leadInRadius: Double? = nil, leadOutRadius: Double? = nil,
                 wasteOnLeft: Bool = false,
                 accuracy: Double = 0.25) -> CutPath? {
        guard vertices.count >= 2 else { return nil }

        var moves: [PathMove] = []
        var start = PathPoint(x: vertices[0].x, y: vertices[0].y, z: floorZ)
        if tabs.contains(where: { $0.topZ > floorZ + 1e-9 }) {
            let pts = tabbedPoints(tabs: tabs, floorZ: floorZ, accuracy: accuracy)
            guard pts.count >= 2 else { return nil }
            // A tab may sit on the seam, which lifts the start point too.
            start = pts[0]
            moves = pts.dropFirst().map { .line(to: $0) }
        } else {
            for v in vertices.dropFirst() {
                let p = PathPoint(x: v.x, y: v.y, z: floorZ)
                moves.append(v.type == 0
                             ? .line(to: p)
                             : .arc(to: p, centre: Point2D(v.cx, v.cy), ccw: v.type == 1))
            }
            // Close the loop if the curve did not repeat its start point.
            if let last = moves.last?.end, last.xy != start.xy { moves.append(.line(to: start)) }
        }
        guard !moves.isEmpty else { return nil }

        if let r = leadInRadius, let lead = lead(radius: r, wasteOnLeft: wasteOnLeft, atStart: true) {
            moves.insert(.arc(to: start, centre: lead.centre, ccw: lead.ccw), at: 0)
            // The lead runs at the depth the cut starts at — which a tab on the seam
            // may have lifted.
            start = PathPoint(x: lead.free.x, y: lead.free.y, z: start.z)
        }
        if let r = leadOutRadius, let lead = lead(radius: r, wasteOnLeft: wasteOnLeft, atStart: false) {
            let end = moves[moves.count - 1].end
            moves.append(.arc(to: PathPoint(x: lead.free.x, y: lead.free.y, z: end.z),
                              centre: lead.centre, ccw: lead.ccw))
        }
        return CutPath(start: start, moves: moves)
    }
}
