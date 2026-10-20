//
//  AreaOffsetTests.swift
//  CArea::Offset, newly exposed through the C shim.
//
//  This is cutter compensation: grow a part outline by the tool radius and the
//  result is where the tool centre goes for an outside profile.  The property
//  worth proving is that an arc stays an arc — libarea offsets concentrically, so
//  a filleted corner keeps its exact geometry instead of becoming a polygon that
//  approximates it.
//

import XCTest
@testable import LibArea

final class AreaOffsetTests: XCTestCase {

    /// A circle grown by `d` is a circle of radius r + d, still made of arcs.
    func testCircleGrowsConcentrically() {
        let a = Area(accuracy: 0.01)
        a.addCurve(InputCurve.circle(cx: 0, cy: 0, radius: 10))
        a.offset(-2)                                  // negative grows

        let curves = a.inputCurves
        XCTAssertEqual(curves.count, 1)
        let c = try! XCTUnwrap(curves.first)

        // Every vertex sits on the grown circle.
        for v in c.vertices {
            let r = (v.x * v.x + v.y * v.y).squareRoot()
            XCTAssertEqual(r, 12, accuracy: 0.01)
        }
        // And it is still arcs, not a chord fan: a circle approximated by segments
        // would need far more vertices than this, all of type 0.
        XCTAssertTrue(c.vertices.contains { $0.type != 0 },
                      "offset circle came back as straight segments — arcs were lost")
    }

    func testCircleShrinks() {
        let a = Area(accuracy: 0.01)
        a.addCurve(InputCurve.circle(cx: 0, cy: 0, radius: 10))
        a.offset(3)                                   // positive shrinks

        let c = try! XCTUnwrap(a.inputCurves.first)
        for v in c.vertices {
            let r = (v.x * v.x + v.y * v.y).squareRoot()
            XCTAssertEqual(r, 7, accuracy: 0.01)
        }
    }

    /// A square grown by `d` gains rounded corners of radius `d` — which is exactly
    /// what the cutter does, and is the reason the offset is not just "move every
    /// edge outwards".
    func testSquareGrowsWithRoundedCorners() {
        let a = Area(accuracy: 0.01)
        a.addCurve(InputCurve.rect(x: 0, y: 0, width: 20, height: 20))
        a.offset(-5)

        let c = try! XCTUnwrap(a.inputCurves.first)
        XCTAssertTrue(c.vertices.contains { $0.type != 0 },
                      "grown square should have arc corners")

        // Extent is the square plus the offset on each side.
        let xs = c.vertices.map(\.x), ys = c.vertices.map(\.y)
        XCTAssertEqual(xs.min() ?? 0, -5, accuracy: 0.01)
        XCTAssertEqual(xs.max() ?? 0, 25, accuracy: 0.01)
        XCTAssertEqual(ys.min() ?? 0, -5, accuracy: 0.01)
        XCTAssertEqual(ys.max() ?? 0, 25, accuracy: 0.01)

        // No point of the offset curve is nearer the original square than the
        // offset distance — the property a profile actually depends on.
        for v in c.vertices {
            XCTAssertGreaterThan(distanceToSquare(x: v.x, y: v.y, side: 20), 5 - 0.02)
        }
    }

    /// Shrinking a square past half its width leaves nothing.  A profile that
    /// offsets itself out of existence must come back empty rather than inside out.
    func testOverShrinkYieldsNothing() {
        let a = Area(accuracy: 0.01)
        a.addCurve(InputCurve.rect(x: 0, y: 0, width: 10, height: 10))
        a.offset(8)
        let remaining = a.inputCurves.filter { $0.vertices.count >= 3 }
        XCTAssertTrue(remaining.isEmpty,
                      "over-shrunk area should vanish, got \(remaining.count) curve(s)")
    }

    /// Winding survives: an outside profile offset must still read as a boundary,
    /// because that is what tells the generator which way round to cut.
    func testWindingIsPreserved() {
        let a = Area(accuracy: 0.01)
        a.addCurve(InputCurve.rect(x: 0, y: 0, width: 20, height: 20))
        XCTAssertTrue(try XCTUnwrap(a.inputCurves.first).isCCW)
        a.offset(-3)
        XCTAssertTrue(try XCTUnwrap(a.inputCurves.first).isCCW)
    }

    /// The trap: Clipper works in integer space, and asking for an accuracy tighter
    /// than it can represent does not fail — the arc refit simply cannot meet the
    /// tolerance, and a two-arc circle comes back as hundreds of line segments.
    /// Measured: 0.005 … 0.05 refits cleanly, 0.001 does not.  Nothing warns you,
    /// so the behaviour is pinned here.
    func testTooTightAccuracyLosesArcs() {
        func arcCount(accuracy: Double) -> Int {
            let a = Area(accuracy: accuracy)
            a.addCurve(InputCurve.circle(cx: 0, cy: 0, radius: 10))
            a.offset(-2)
            return a.inputCurves.first?.vertices.filter { $0.type != 0 }.count ?? 0
        }
        XCTAssertGreaterThan(arcCount(accuracy: 0.01), 0)
        XCTAssertEqual(arcCount(accuracy: 0.001), 0,
                       "if this now fits arcs, the accuracy floor moved — good news, "
                       + "but AreaGeometry's default was chosen around it")
    }

    // MARK: -

    /// Distance from a point to the boundary of the axis-aligned square
    /// (0,0)…(side,side), for points outside it.
    private func distanceToSquare(x: Double, y: Double, side: Double) -> Double {
        let dx = max(0 - x, x - side, 0)
        let dy = max(0 - y, y - side, 0)
        return (dx * dx + dy * dy).squareRoot()
    }
}
