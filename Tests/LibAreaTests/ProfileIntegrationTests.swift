//
//  ProfileIntegrationTests.swift
//  The whole profile chain on a part-shaped outline: offset, direction, tabs, leads.
//
//  The individual pieces are covered elsewhere.  What this file is for is the one
//  property the part itself depends on — that the tool centre never comes closer to
//  the outline than its own radius — checked against a signed distance field worked
//  out independently of anything libarea does.  A profile that violates it cuts the
//  part undersize, which is exactly the failure this machinery was added to stop, and
//  it is invisible in a viewport.
//

import XCTest
@testable import LibArea

final class ProfileIntegrationTests: XCTestCase {

    // A plate-shaped outline: 60 × 40 with 5 mm corner fillets, centred on the origin.
    private let halfW = 30.0, halfH = 20.0, fillet = 5.0
    private let toolRadius = 1.5875          // ⅛" cutter
    private let floorZ = -3.683              // 0.125" aluminium + 0.020" spoilboard
    private let tabTopZ = -3.183             // 0.5 mm of tab left standing

    private var outline: InputCurve {
        let x = halfW, y = halfH, r = fillet
        return InputCurve(vertices: [
            .line(-x + r, -y),
            .line(x - r, -y),
            .ccwArc(to: x, -y + r, center: x - r, -y + r),
            .line(x, y - r),
            .ccwArc(to: x - r, y, center: x - r, y - r),
            .line(-x + r, y),
            .ccwArc(to: -x, y - r, center: -x + r, y - r),
            .line(-x, -y + r),
            .ccwArc(to: -x + r, -y, center: -x + r, -y + r),
        ])
    }

    /// Signed distance to the rounded rectangle — negative inside, positive outside.
    /// Standard rounded-box SDF, written out here so the test does not borrow its
    /// answer from the code under test.
    private func distanceToOutline(_ p: Point2D) -> Double {
        let qx = abs(p.x) - (halfW - fillet)
        let qy = abs(p.y) - (halfH - fillet)
        let outside = Point2D(max(qx, 0), max(qy, 0)).length
        return outside + min(max(qx, qy), 0) - fillet
    }

    private func offsetForOutsideProfile() -> InputCurve {
        let a = Area(accuracy: 0.01)
        a.addCurve(outline)
        a.offset(-toolRadius)                       // negative grows
        let curves = a.inputCurves.filter { $0.vertices.count >= 3 }
        XCTAssertEqual(curves.count, 1, "an outside offset of one closed outline is one loop")
        return curves[0]
    }

    func testOffsetStandsOffByExactlyTheToolRadius() {
        let grown = offsetForOutsideProfile()
        // Walk the whole loop, arcs included — endpoints alone would miss a corner
        // that bulged the wrong way.
        for v in grown.linearized(accuracy: 0.2).vertices {
            let d = distanceToOutline(Point2D(v.x, v.y))
            XCTAssertEqual(d, toolRadius, accuracy: 0.02,
                           "tool centre is \(d) from the outline, not \(toolRadius)")
        }
        // The grown loop is the outline plus a radius in every direction.
        let bb = grown.boundingBox
        XCTAssertEqual(bb.minX, -halfW - toolRadius, accuracy: 0.02)
        XCTAssertEqual(bb.maxX,  halfW + toolRadius, accuracy: 0.02)
        XCTAssertEqual(bb.minY, -halfH - toolRadius, accuracy: 0.02)
        XCTAssertEqual(bb.maxY,  halfH + toolRadius, accuracy: 0.02)
        XCTAssertTrue(grown.vertices.contains { $0.type != 0 }, "fillets should still be arcs")
    }

    /// The whole thing as a generator would ask for it: climb, two tabs, leads both
    /// ends, at the depth that cuts through the plate.
    func testDeepestLayerOfAClimbCutWithTabsAndLeads() throws {
        // Outside + climb = clockwise, which puts the work on the right of travel.
        let path = offsetForOutsideProfile().oriented(counterClockwise: false)
        XCTAssertFalse(path.isCCW)
        // Clockwise means the waste — the curve's exterior — is on the left.
        let wasteOnLeft = true

        let tabs = [TabSpec(position: 0.25, width: 6, rampLength: 0.5, topZ: tabTopZ),
                    TabSpec(position: 0.75, width: 6, rampLength: 0.5, topZ: tabTopZ)]
        let cut = try XCTUnwrap(path.cutPath(floorZ: floorZ, tabs: tabs,
                                             leadInRadius: toolRadius,
                                             leadOutRadius: toolRadius,
                                             wasteOnLeft: wasteOnLeft))

        // Nothing ever gets within a radius of the part — the property the part's
        // dimensions depend on.  Leads are further out still, so they pass too.
        for p in [cut.start] + cut.moves.map(\.end) {
            XCTAssertGreaterThan(distanceToOutline(p.xy), toolRadius - 0.02,
                                 "cut came within the tool radius at (\(p.x), \(p.y))")
        }

        // Depth: the floor everywhere except over the two tabs.
        XCTAssertEqual(cut.moves.map(\.end.z).min() ?? 0, floorZ, accuracy: 1e-9)
        XCTAssertEqual(cut.moves.map(\.end.z).max() ?? 0, tabTopZ, accuracy: 1e-9)
        let onTabs = cut.moves.filter { $0.end.z > floorZ + 1e-9 }
        XCTAssertGreaterThan(onTabs.count, 4, "two tabs with ramps should be several moves")

        // The plunge is off the wall and in the waste, further from the part than the
        // point it arcs onto.
        guard case .arc(let onto, _, _) = cut.moves[0] else { return XCTFail("no lead-in") }
        XCTAssertGreaterThan(distanceToOutline(cut.start.xy), distanceToOutline(onto.xy))
        // A quarter-turn lead swings a radius outwards and a radius back along the
        // path, so the plunge lands at least two radii off the part — more where it
        // starts on a fillet, since the backwards swing carries it outwards too.
        XCTAssertGreaterThan(distanceToOutline(cut.start.xy), toolRadius * 2 - 0.02)
        XCTAssertLessThan(distanceToOutline(cut.start.xy), toolRadius * 3)

        // And the loop closed before leading out: the second-to-last move is back at
        // the point the lead-in delivered to.
        let closing = cut.moves[cut.moves.count - 2].end
        XCTAssertEqual(closing.x, onto.x, accuracy: 1e-6)
        XCTAssertEqual(closing.y, onto.y, accuracy: 1e-6)
    }

    /// Conventional is the same loop the other way round, and nothing else.  Worth
    /// pinning because the only thing that distinguishes the two is winding, and a
    /// reversal that quietly dropped an arc would still look like a closed loop.
    func testDirectionReversesTravelAndNothingElse() throws {
        let grown = offsetForOutsideProfile()
        let climb = grown.oriented(counterClockwise: false)
        let conventional = grown.oriented(counterClockwise: true)
        XCTAssertFalse(climb.isCCW)
        XCTAssertTrue(conventional.isCCW)
        XCTAssertEqual(climb.pathLength, conventional.pathLength, accuracy: 1e-6)
        XCTAssertEqual(climb.vertices.filter { $0.type != 0 }.count,
                       conventional.vertices.filter { $0.type != 0 }.count)

        // Same set of points, opposite order.
        let a = climb.vertices.map { Point2D($0.x, $0.y) }
        let b = conventional.vertices.map { Point2D($0.x, $0.y) }
        XCTAssertEqual(a.count, b.count)
        for (i, p) in a.enumerated() {
            let q = b[b.count - 1 - i]
            XCTAssertEqual(p.x, q.x, accuracy: 1e-9)
            XCTAssertEqual(p.y, q.y, accuracy: 1e-9)
        }

        // Tabs are positions along the path, so reversing mirrors where they land.
        let f = 0.2
        let tab = [TabSpec(position: f, width: 4, rampLength: 0.5, topZ: tabTopZ)]
        let onClimb = try XCTUnwrap(climb.cutPath(floorZ: floorZ, tabs: tab))
        let onConv  = try XCTUnwrap(conventional.cutPath(floorZ: floorZ, tabs: tab))
        let liftedClimb = onClimb.moves.filter { $0.end.z > floorZ + 1e-9 }.map(\.end.xy)
        let liftedConv  = onConv.moves.filter  { $0.end.z > floorZ + 1e-9 }.map(\.end.xy)
        XCTAssertFalse(liftedClimb.isEmpty)
        XCTAssertFalse(liftedConv.isEmpty)
        // Both land on the profile; at a fifth of the way round, on opposite ends of it.
        for p in liftedClimb + liftedConv {
            XCTAssertEqual(distanceToOutline(p), toolRadius, accuracy: 0.02)
        }
        let cx = liftedClimb.reduce(0.0) { $0 + $1.x } / Double(liftedClimb.count)
        let vx = liftedConv.reduce(0.0) { $0 + $1.x } / Double(liftedConv.count)
        XCTAssertNotEqual(cx, vx, accuracy: 1.0)
    }
}
