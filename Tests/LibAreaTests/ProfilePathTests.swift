//
//  ProfilePathTests.swift
//  Travel direction, tabs and tangential leads.
//
//  All three are things that look right in a viewport and are wrong on the machine:
//  a loop wound the wrong way rubs instead of cutting, a tab that does not reach the
//  surface lets the part go, and a lead that swings the wrong way gouges the wall it
//  was meant to protect.  So the assertions are geometric — where the tool actually
//  is — not structural.
//

import XCTest
@testable import LibArea

final class ProfileDirectionTests: XCTestCase {

    func testOrientedReversesOnlyWhenNeeded() {
        let ccw = InputCurve.rect(x: 0, y: 0, width: 20, height: 20)
        XCTAssertTrue(ccw.isCCW)

        XCTAssertTrue(ccw.oriented(counterClockwise: true).isCCW)
        let cw = ccw.oriented(counterClockwise: false)
        XCTAssertFalse(cw.isCCW)
        // Same loop, same starting corner — only the direction of travel changed.
        XCTAssertEqual(cw.vertices.first?.x ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(cw.vertices.first?.y ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(cw.vertices.count, ccw.vertices.count)
        XCTAssertEqual(cw.pathLength, ccw.pathLength, accuracy: 1e-9)
    }

    /// Climb milling on an outside profile is a clockwise loop (work on the right of
    /// travel).  The offset grows the outline counter-clockwise, so climb is the case
    /// that needs reversing — the one a profile op got wrong by doing nothing.
    func testOffsetThenOrientForClimb() {
        let a = Area(accuracy: 0.01)
        a.addCurve(InputCurve.rect(x: 0, y: 0, width: 20, height: 20))
        a.offset(-3)
        let grown = try! XCTUnwrap(a.inputCurves.first)
        XCTAssertTrue(grown.isCCW)

        let climb = grown.oriented(counterClockwise: false)
        XCTAssertFalse(climb.isCCW)
        // Reversing must not move the geometry.
        let g = grown.boundingBox, c = climb.boundingBox
        XCTAssertEqual(c.minX, g.minX, accuracy: 1e-9)
        XCTAssertEqual(c.maxY, g.maxY, accuracy: 1e-9)
        XCTAssertEqual(climb.pathLength, grown.pathLength, accuracy: 1e-6)
    }

    func testStartAndEndTangentsOfASquare() {
        let sq = InputCurve.rect(x: 0, y: 0, width: 20, height: 20)
        let start = try! XCTUnwrap(sq.startTangent)
        XCTAssertEqual(start.x, 1, accuracy: 1e-9)       // (0,0) → (20,0)
        XCTAssertEqual(start.y, 0, accuracy: 1e-9)

        let end = try! XCTUnwrap(sq.endTangent)
        XCTAssertEqual(end.x, 0, accuracy: 1e-9)         // (0,20) → (0,0)
        XCTAssertEqual(end.y, -1, accuracy: 1e-9)
    }

    func testStartTangentOfAnArcIsPerpendicularToTheRadius() {
        let c = InputCurve.circle(cx: 0, cy: 0, radius: 10)   // starts at (10,0), CCW
        let t = try! XCTUnwrap(c.startTangent)
        XCTAssertEqual(t.x, 0, accuracy: 1e-9)
        XCTAssertEqual(t.y, 1, accuracy: 1e-9)

        let cw = c.reversed()
        let tcw = try! XCTUnwrap(cw.startTangent)
        XCTAssertEqual(tcw.y, -1, accuracy: 1e-9)
    }

    /// Arcs count along the sweep, not across the chord — a circle of four quarter
    /// arcs is 2πr, not the 4·r√2 its vertices suggest.
    func testPathLengthMeasuresArcsAlongTheSweep() {
        XCTAssertEqual(InputCurve.rect(x: 0, y: 0, width: 20, height: 20).pathLength,
                       80, accuracy: 1e-9)
        XCTAssertEqual(InputCurve.circle(cx: 0, cy: 0, radius: 10).pathLength,
                       2 * .pi * 10, accuracy: 1e-6)
    }
}

// MARK: - Tabs

final class ProfileTabTests: XCTestCase {

    private let square = InputCurve.rect(x: 0, y: 0, width: 20, height: 20)   // length 80
    private let floorZ = -5.0
    private let topZ   = -3.0

    /// A tab is a plateau with a ramp either side.  Placed at an eighth of the way
    /// round the square, that is the middle of the bottom edge, where the arithmetic
    /// is checkable by hand: plateau 8…12, ramps 6…8 and 12…14.
    func testTabPlateauAndRamps() {
        let pts = square.tabbedPoints(tabs: [TabSpec(position: 0.125, width: 4, rampLength: 2, topZ: topZ)],
                                      floorZ: floorZ)
        func z(atX x: Double) -> Double? {
            pts.first { abs($0.x - x) < 1e-6 && abs($0.y) < 1e-6 }?.z
        }
        XCTAssertEqual(z(atX: 10), topZ)                        // centre
        XCTAssertEqual(z(atX: 8),  topZ)                        // plateau edge
        XCTAssertEqual(z(atX: 12), topZ)
        XCTAssertEqual(z(atX: 6),  floorZ)                      // foot of the ramp
        XCTAssertEqual(z(atX: 14), floorZ)
        // Halfway up the ramp is halfway up the tab.
        if let mid = pts.first(where: { abs($0.x - 7) < 0.26 && abs($0.y) < 1e-6 && $0.z > floorZ }) {
            XCTAssertEqual(mid.z, floorZ + (topZ - floorZ) * (1 - (abs(mid.x - 10) - 2) / 2),
                           accuracy: 1e-9)
        }
    }

    func testTabStaysWithinItsBounds() {
        let pts = square.tabbedPoints(tabs: [TabSpec(position: 0.125, width: 4, rampLength: 2, topZ: topZ),
                                             // Half the height, to prove tabs carry
                                             // their own top and not a shared one.
                                             TabSpec(position: 0.6, width: 3, rampLength: 1,
                                                     topZ: (floorZ + topZ) / 2)],
                                      floorZ: floorZ)
        XCTAssertFalse(pts.isEmpty)
        for p in pts {
            XCTAssertGreaterThanOrEqual(p.z, floorZ)
            XCTAssertLessThanOrEqual(p.z, topZ)
        }
        XCTAssertEqual(pts.map(\.z).max() ?? 0, topZ, accuracy: 1e-12)
        XCTAssertEqual(pts.map(\.z).min() ?? 0, floorZ, accuracy: 1e-12)
        // 0.6 of 80 is 48, which is 12 along the top edge coming back from (20,20).
        XCTAssertEqual(pts.first { abs($0.x - 12) < 1e-6 && abs($0.y - 20) < 1e-6 }?.z,
                       (floorZ + topZ) / 2)
    }

    /// The tool must still be on the profile the whole time — lifting over a tab
    /// changes Z and nothing else.
    func testTabbedPointsStayOnTheProfile() {
        let pts = square.tabbedPoints(tabs: [TabSpec(position: 0.125, width: 4, rampLength: 2, topZ: topZ)],
                                      floorZ: floorZ)
        for p in pts {
            XCTAssertLessThan(distanceToSquareOutline(x: p.x, y: p.y, side: 20), 1e-6,
                              "point (\(p.x), \(p.y)) left the outline")
        }
    }

    /// A tab on the seam is the awkward one: it straddles the start of the path, so
    /// the distance to it has to be measured the short way round.
    func testTabOnTheSeamLiftsBothSidesOfTheStart() {
        let pts = square.tabbedPoints(tabs: [TabSpec(position: 0, width: 4, rampLength: 2, topZ: topZ)],
                                      floorZ: floorZ)
        XCTAssertEqual(pts.first?.z ?? 0, topZ)       // the start point itself is on the tab
        XCTAssertEqual(pts.last?.z ?? 0, topZ)
        // Lifted two units along the bottom edge, and two units back up the left edge.
        XCTAssertEqual(pts.first { abs($0.x - 2) < 1e-6 && abs($0.y) < 1e-6 }?.z, topZ)
        XCTAssertEqual(pts.first { abs($0.x) < 1e-6 && abs($0.y - 2) < 1e-6 }?.z, topZ)
        // And back on the floor well away from it — the far end of the bottom edge.
        XCTAssertEqual(pts.first { abs($0.x - 20) < 1e-6 && abs($0.y) < 1e-6 }?.z, floorZ)
    }

    /// Overlapping tabs merge rather than fighting: the tool can only be at one Z.
    func testOverlappingTabsMerge() {
        let pts = square.tabbedPoints(tabs: [TabSpec(position: 0.125, width: 4, rampLength: 2, topZ: topZ),
                                             TabSpec(position: 0.135, width: 4, rampLength: 2, topZ: topZ)],
                                      floorZ: floorZ)
        // Between the two centres (10.0 and 10.8) nothing may dip below the top.
        for p in pts where abs(p.y) < 1e-6 && p.x > 10 && p.x < 10.8 {
            XCTAssertEqual(p.z, topZ, accuracy: 1e-12)
        }
    }

    func testNoTabsIsAFlatPass() {
        let pts = square.tabbedPoints(tabs: [], floorZ: floorZ)
        XCTAssertTrue(pts.allSatisfy { $0.z == floorZ })
    }
}

// MARK: - Leads

final class ProfileLeadTests: XCTestCase {

    private let square = InputCurve.rect(x: 0, y: 0, width: 20, height: 20)

    /// An outside profile wound counter-clockwise has the work on its left, so the
    /// waste — and the lead — is on the right.  Leaving (0,0) along +X that is -Y,
    /// clear of the part.
    func testLeadInSwingsIntoTheWaste() {
        let lead = try! XCTUnwrap(square.lead(radius: 2, wasteOnLeft: false, atStart: true))
        XCTAssertEqual(lead.centre.x, 0, accuracy: 1e-9)
        XCTAssertEqual(lead.centre.y, -2, accuracy: 1e-9)
        XCTAssertFalse(lead.ccw)
        XCTAssertEqual(lead.free.x, -2, accuracy: 1e-9)
        XCTAssertEqual(lead.free.y, -2, accuracy: 1e-9)
        XCTAssertLessThan(lead.free.y, 0, "lead-in started inside the part")
    }

    func testLeadOutSwingsIntoTheWaste() {
        // The loop arrives at (0,0) heading -Y; the waste is then at -X.
        let lead = try! XCTUnwrap(square.lead(radius: 2, wasteOnLeft: false, atStart: false))
        XCTAssertEqual(lead.centre.x, -2, accuracy: 1e-9)
        XCTAssertEqual(lead.centre.y, 0, accuracy: 1e-9)
        XCTAssertEqual(lead.free.x, -2, accuracy: 1e-9)
        XCTAssertEqual(lead.free.y, -2, accuracy: 1e-9)
    }

    /// The property that matters: the arc meets the profile tangentially, so the
    /// cutter is already travelling along the wall when it reaches it.
    func testLeadIsTangentToThePath() {
        for wasteOnLeft in [true, false] {
            let lead = try! XCTUnwrap(square.lead(radius: 3, wasteOnLeft: wasteOnLeft, atStart: true))
            let anchor = Point2D(0, 0)
            // Both ends sit on the arc.
            XCTAssertEqual((anchor - lead.centre).length, 3, accuracy: 1e-9)
            XCTAssertEqual((lead.free - lead.centre).length, 3, accuracy: 1e-9)
            // Velocity at the anchor, from the centre and the direction of sweep,
            // is the path's own tangent.
            let r = anchor - lead.centre
            let v = lead.ccw ? Point2D(-r.y, r.x) : Point2D(r.y, -r.x)
            let t = try! XCTUnwrap(square.startTangent)
            XCTAssertEqual(v.x / v.length, t.x, accuracy: 1e-9)
            XCTAssertEqual(v.y / v.length, t.y, accuracy: 1e-9)
        }
    }

    /// Waste on the other side puts the lead on the other side — the case of an
    /// inside profile, where the waste is the hole the tool is standing in.
    func testWasteOnLeftMirrorsTheLead() {
        let right = try! XCTUnwrap(square.lead(radius: 2, wasteOnLeft: false, atStart: true))
        let left  = try! XCTUnwrap(square.lead(radius: 2, wasteOnLeft: true,  atStart: true))
        XCTAssertEqual(left.centre.y, -right.centre.y, accuracy: 1e-9)
        XCTAssertTrue(left.ccw)
        XCTAssertEqual(left.free.x, right.free.x, accuracy: 1e-9)
        XCTAssertEqual(left.free.y, -right.free.y, accuracy: 1e-9)
    }

    func testNoLeadWithoutARadius() {
        XCTAssertNil(square.lead(radius: 0, wasteOnLeft: false, atStart: true))
        XCTAssertNil(InputCurve(vertices: []).lead(radius: 2, wasteOnLeft: false, atStart: true))
    }
}

// MARK: - The whole cut

final class ProfileCutPathTests: XCTestCase {

    private let circle = InputCurve.circle(cx: 0, cy: 0, radius: 10)
    private let square = InputCurve.rect(x: 0, y: 0, width: 20, height: 20)

    func testPlainCutPathKeepsArcsAndClosesTheLoop() {
        let cut = try! XCTUnwrap(circle.cutPath(floorZ: -2))
        XCTAssertEqual(cut.start.x, 10, accuracy: 1e-9)
        XCTAssertEqual(cut.start.z, -2, accuracy: 1e-9)
        XCTAssertTrue(cut.moves.allSatisfy { if case .arc = $0 { return true } else { return false } })
        let end = try! XCTUnwrap(cut.moves.last).end
        XCTAssertEqual(end.x, cut.start.x, accuracy: 1e-9)
        XCTAssertEqual(end.y, cut.start.y, accuracy: 1e-9)
    }

    /// Layers above the tab top never touch it, and must keep their arcs — only the
    /// layers that cut below the tab pay for the flattening.
    func testTabsOnlyAffectLayersThatReachThem() {
        let tabs = [TabSpec(position: 0.25, width: 4, rampLength: 2, topZ: -3)]
        let above = try! XCTUnwrap(circle.cutPath(floorZ: -2, tabs: tabs))
        XCTAssertTrue(above.moves.allSatisfy { if case .arc = $0 { return true } else { return false } },
                      "a layer clear of the tabs should still be arcs")

        let below = try! XCTUnwrap(circle.cutPath(floorZ: -5, tabs: tabs))
        XCTAssertTrue(below.moves.allSatisfy { if case .line = $0 { return true } else { return false } })
        XCTAssertEqual(below.moves.map(\.end.z).max() ?? 0, -3, accuracy: 1e-12)
        XCTAssertEqual(below.moves.map(\.end.z).min() ?? 0, -5, accuracy: 1e-12)
    }

    func testLeadsBookendTheCut() {
        let cut = try! XCTUnwrap(square.cutPath(floorZ: -2, leadInRadius: 2, leadOutRadius: 2,
                                                wasteOnLeft: false))
        // Plunge is off the wall, in the waste.
        XCTAssertEqual(cut.start.x, -2, accuracy: 1e-9)
        XCTAssertEqual(cut.start.y, -2, accuracy: 1e-9)
        // First move arcs onto the profile start; last move arcs off it.
        guard case .arc(let onto, _, _) = cut.moves[0] else { return XCTFail("no lead-in arc") }
        XCTAssertEqual(onto.x, 0, accuracy: 1e-9)
        XCTAssertEqual(onto.y, 0, accuracy: 1e-9)
        guard case .arc(let off, _, _) = cut.moves[cut.moves.count - 1] else {
            return XCTFail("no lead-out arc")
        }
        XCTAssertEqual(off.x, -2, accuracy: 1e-9)
        XCTAssertEqual(off.y, -2, accuracy: 1e-9)
        XCTAssertEqual(cut.moves.count, square.vertices.count - 1 + 2)
    }

    func testWithoutALeadThePlungeIsOnTheWall() {
        let cut = try! XCTUnwrap(square.cutPath(floorZ: -2))
        XCTAssertEqual(cut.start.x, 0, accuracy: 1e-9)
        XCTAssertEqual(cut.start.y, 0, accuracy: 1e-9)
    }

    /// Tabs and leads together: the lead has to run at the depth the cut starts at,
    /// which a tab sitting on the seam lifts.
    func testLeadFollowsATabOnTheSeam() {
        let cut = try! XCTUnwrap(square.cutPath(floorZ: -5,
                                                tabs: [TabSpec(position: 0, width: 4, rampLength: 2,
                                                               topZ: -3)],
                                                leadInRadius: 2, wasteOnLeft: false))
        XCTAssertEqual(cut.start.z, -3, accuracy: 1e-12)
        guard case .arc(let onto, _, _) = cut.moves[0] else { return XCTFail("no lead-in arc") }
        XCTAssertEqual(onto.z, -3, accuracy: 1e-12)
    }

    func testEmptyCurveHasNoCut() {
        XCTAssertNil(InputCurve(vertices: []).cutPath(floorZ: -1))
    }
}

// MARK: -

/// Distance from a point to the *outline* of the axis-aligned square (0,0)…(side,side).
private func distanceToSquareOutline(x: Double, y: Double, side: Double) -> Double {
    let dx = min(abs(x), abs(x - side))
    let dy = min(abs(y), abs(y - side))
    let inside = x > 0 && x < side && y > 0 && y < side
    if inside { return min(dx, dy) }
    let ox = max(0 - x, x - side, 0)
    let oy = max(0 - y, y - side, 0)
    if ox > 0 && oy > 0 { return (ox * ox + oy * oy).squareRoot() }
    return max(ox, oy)
}
