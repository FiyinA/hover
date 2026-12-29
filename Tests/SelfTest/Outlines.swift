import CoreGraphics
import Foundation

@testable import DiveKit

// MARK: the outline of an area is read in the picture, not placed by eye
@MainActor func outlineChecks() {
    // A dark lake with a bay and an island on speckled ground, 640 × 400.
    let w = 640, h = 400
    var noise: UInt32 = 7
    func speckle(_ most: Int) -> Int { noise = noise &* 1_664_525 &+ 1_013_904_223; return Int(noise >> 16) % (2 * most + 1) - most }
    func inLake(_ x: Int, _ y: Int) -> Bool {
        let dx = Double(x - 300) / 170, dy = Double(y - 200) / 110
        return dx * dx + dy * dy < 1 && !(x > 280 && x < 330 && y < 160)
    }
    // `every`: one pixel out of so many, for what is tried from many points.
    func picture(lake: (Int, Int, Int) = (40, 45, 60), shift: Int = 0, every: Int = 1) -> Outline.Picture {
        var rgb: [UInt8] = []
        for y in stride(from: 0, to: h, by: every) {
            for x in stride(from: 0, to: w, by: every) {
                let island = abs(x - 220) < 18 && abs(y - 220) < 14
                let c = inLake(x - shift, y) && !island ? lake : (120, 105, 85), s = speckle(9)
                for part in [c.0, c.1, c.2] { rgb.append(UInt8(max(0, min(255, part + s)))) }
            }
        }
        return Outline.picture(rgb: rgb, stride: 3, width: w / every, height: h / every)
    }
    func blank() -> CGImage {
        let context = CGContext(
            data: nil, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return context.makeImage()!
    }
    func at(_ x: Int, _ y: Int) -> CGPoint { CGPoint(x: Double(x) / Double(w), y: Double(y) / Double(h)) }
    let all = CGRect(x: 0, y: 0, width: 1, height: 1), apart: CGFloat = 0.01
    let lake = Outline.find(in: picture(), around: [at(300, 250)], within: all, apart: apart)
    check(lake != nil && lake!.past.isEmpty, "the edge of a lake is found from one point in it")
    if let corners = lake?.corners {
        let path = CGMutablePath()
        path.addLines(between: corners.map { CGPoint(x: $0.x * CGFloat(w), y: $0.y * CGFloat(h)) })
        path.closeSubpath()
        var both = 0, either = 0
        for y in stride(from: 0, to: h, by: 3) {
            for x in stride(from: 0, to: w, by: 3) {
                let a = inLake(x, y), b = path.contains(CGPoint(x: x, y: y))
                if a && b { both += 1 }
                if a || b { either += 1 }
            }
        }
        check(Double(both) / Double(max(1, either)) > 0.94, "the outline covers the lake with its bay and its island: \(both) of \(either)")
        check((8...60).contains(corners.count), "with as many corners as a hand would click: \(corners.count)")
        let near = corners.indices.contains { i in
            corners.indices.contains { $0 > i && hypot(corners[i].x - corners[$0].x, (corners[i].y - corners[$0].y) * 0.625) < apart }
        }
        check(!near, "no two corners so close that the second would press the first")
    }
    let cut = Outline.find(in: picture(shift: 250), around: [at(560, 260)], within: all, apart: apart)
    check(cut?.past == ["right"], "an area that goes on past the screen says on which side: \(cut?.past ?? [])")
    check(
        Outline.find(in: picture(lake: (120, 105, 85)), around: [at(300, 250)], within: all, apart: apart) == nil, "plain ground has no edge to follow")
    check(
        Outline.find(in: picture(), around: [at(300, 250)], within: CGRect(x: 0, y: 0, width: 1, height: 0.2), apart: apart) == nil,
        "a point outside the page is not followed")

    // A point on the ground beside the lake still finds the lake; a point in it is taken at its word.
    let beside = Outline.near(at(300, 140), and: [], in: picture(every: 4), within: all, apart: apart, reach: 0.11)
    check(beside.first?.contains(at(400, 260)) == true && beside.first?.past.isEmpty == true, "a point beside the lake finds the lake: \(beside.count)")
    let inside = Outline.near(at(300, 250), and: [], in: picture(every: 4), within: all, apart: apart, reach: 0.11)
    check(inside.count == 1 && inside[0].contains(at(300, 250)), "one area, no need to ask: \(inside.count)")
    let ground = Outline.near(at(300, 250), and: [], in: picture(lake: (120, 105, 85), every: 4), within: all, apart: apart, reach: 0.11)
    check(ground.isEmpty, "nothing on plain ground: \(ground.count)")
    check(Outline.drawn(inside[0].corners, on: blank()) != nil, "an outline can be drawn to be judged")

    // A page closes a shape on a click near its first corner: the last corner must be far from it.
    let crowded = [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 0), CGPoint(x: 5, y: 9), CGPoint(x: 0, y: 1)]
    let begun = Outline.closing(crowded)
    check(begun == [crowded[3], crowded[0], crowded[1], crowded[2]], "the outline begins on its longest side: \(begun)")

    func offers(_ r: String) -> Bool { HoloTools.schemas(for: r).contains { ($0["function"] as? [String: Any])?["name"] as? String == "trace_area" } }
    check(offers("Trace the lava field on Google Earth") && offers("Draw a polygon around the lake"), "the tool comes with a shape to draw")
    check(!offers("What is the weather tomorrow?"), "and only then")
}
