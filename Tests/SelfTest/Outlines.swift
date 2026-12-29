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
    // `bar`: the tool bar of the page, over so many rows, with the lake moved up so that it goes on under it.
    func picture(lake: (Int, Int, Int) = (40, 45, 60), shift: Int = 0, bar: Int = 0, every: Int = 1) -> Outline.Picture {
        var rgb: [UInt8] = []
        for y in stride(from: 0, to: h, by: every) {
            for x in stride(from: 0, to: w, by: every) {
                let island = abs(x - 220) < 18 && abs(y - 220) < 14
                let lakeOrGround = inLake(x - shift, y + (bar > 0 ? 60 : 0)) && !island ? lake : (120, 105, 85)
                let c = y < bar ? (240, 242, 245) : lakeOrGround, s = speckle(9)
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
        // Counted by hand: only the Mac can ask a path whether a point is in it.
        let ring = corners.map { CGPoint(x: $0.x * CGFloat(w), y: $0.y * CGFloat(h)) }
        func ringHolds(_ x: CGFloat, _ y: CGFloat) -> Bool {
            var odd = false
            for (i, a) in ring.enumerated() {
                let b = ring[(i + 1) % ring.count]
                guard (a.y > y) != (b.y > y) else { continue }
                if x < a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x) { odd.toggle() }
            }
            return odd
        }
        var both = 0, either = 0
        for y in stride(from: 0, to: h, by: 3) {
            for x in stride(from: 0, to: w, by: 3) {
                let a = inLake(x, y), b = ringHolds(CGFloat(x), CGFloat(y))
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

    // The bar's edge is the sharpest of the page: a hillside cut by it was traced as if it ended there.
    let under = Outline.find(in: picture(bar: 80), around: [at(300, 190)], within: all, apart: apart)
    check(under?.past == ["top"], "an area that goes on under a tool bar says so: \(under?.past ?? ["nothing found"])")
    let offered = Outline.near(at(300, 190), and: [], in: picture(bar: 80, every: 4), within: all, apart: apart, reach: 0.11)
    check(!offered.contains { $0.past.isEmpty && $0.contains(at(300, 190)) }, "and is not offered as a whole one: \(offered.map(\.past))")

    // A point on the ground beside the lake still finds the lake; a point in it is taken at its word.
    let beside = Outline.near(at(300, 140), and: [], in: picture(every: 4), within: all, apart: apart, reach: 0.11)
    check(beside.first?.contains(at(400, 260)) == true && beside.first?.past.isEmpty == true, "a point beside the lake finds the lake: \(beside.count)")
    let inside = Outline.near(at(300, 250), and: [], in: picture(every: 4), within: all, apart: apart, reach: 0.11)
    check(inside.count == 1 && inside[0].contains(at(300, 250)), "one area, no need to ask: \(inside.count)")
    let ground = Outline.near(at(300, 250), and: [], in: picture(lake: (120, 105, 85), every: 4), within: all, apart: apart, reach: 0.11)
    check(ground.isEmpty, "nothing on plain ground: \(ground.count)")
    check(Outline.drawn(inside[0].corners, on: blank()) != nil, "an outline can be drawn to be judged")

    // A page closes a shape on a click near its first corner: no other corner may be near it.
    let crowded = [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 0), CGPoint(x: 5, y: 9), CGPoint(x: 0, y: 1)]
    let begun = Outline.closing(crowded)
    check(begun == [crowded[2], crowded[3], crowded[0], crowded[1]], "the outline begins at the corner with the most room: \(begun)")

    // A piece cut off an area follows its edge most of the way; what stands in the middle of it, or beside it, does not.
    let field = [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.8, y: 0.2), CGPoint(x: 0.8, y: 0.8), CGPoint(x: 0.2, y: 0.8)]
    let half = [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.4, y: 0.5), CGPoint(x: 0.5, y: 0.8), CGPoint(x: 0.2, y: 0.8)]
    check(Outline.isPart(half, of: field), "the half of a field is a part of it")
    check(!Outline.isPart(field, of: half), "a field is no part of its half")
    check(!Outline.isPart(half.map { CGPoint(x: $0.x + 0.5, y: $0.y) }, of: field), "a neighbor is no part of a field")
    check(!Outline.isPart(field.map { CGPoint(x: $0.x / 4 + 0.4, y: $0.y / 4 + 0.4) }, of: field), "an island is no part of its lake")

    // The page writes a label beside the pointer: it is moved out of the way before the edge is read.
    let room = CGRect(x: 10, y: 20, width: 100, height: 50)
    let away = Outline.farthest(from: [CGPoint(x: 100, y: 60), CGPoint(x: 60, y: 30)], in: room)
    check(away == CGPoint(x: 10, y: 70), "the pointer waits in the corner farthest from the area: \(String(describing: away))")

    // A window over the next corners stops the tracing; the mark of a corner or a name that lights up does not.
    func page(_ boxes: [CGRect]) -> Data {
        let context = CGContext(
            data: nil, width: 960, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.25, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 960, height: 600))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        for box in boxes { context.fill(CGRect(x: box.minX, y: 600 - box.maxY, width: box.width, height: box.height)) }
        return ScreenCapture.encodeJPEG(context.makeImage()!)!
    }
    let clear = page([]), corner = [CGPoint(x: 0.5, y: 0.5)]
    let window = page([CGRect(x: 440, y: 260, width: 300, height: 200)]), line = page([CGRect(x: 380, y: 298, width: 200, height: 4)])
    check(Outline.covered(corner, before: clear, after: window) == corner, "a window over a corner")
    check(Outline.covered(corner, before: clear, after: line).isEmpty, "a line through it is no window")
    check(Outline.marked(corner, before: clear, after: line) == corner && Outline.marked(corner, before: clear, after: clear).isEmpty, "but it is a mark")

    func offers(_ r: String) -> Bool { HoloTools.schemas(for: r).contains { ($0["function"] as? [String: Any])?["name"] as? String == "trace_area" } }
    check(offers("Trace the lava field on Google Earth") && offers("Draw a polygon around the lake"), "the tool comes with a shape to draw")
    check(!offers("What is the weather tomorrow?"), "and only then")
}
