import CoreGraphics
import Foundation

/// The edge of the area around a few points of a picture, as the corners a hand would click: a lava field, a lake or a wood on a
/// satellite view, a colored zone of a map or a plan. Holo says where the area is, the pixels say where it ends: a model that places
/// each corner by eye cuts through it.
///
/// What looks like the points (color, and how much it varies there) is grown from them. How far it may differ is not guessed: of
/// several limits, the one kept is that whose border runs along the sharpest change in the picture.
enum Outline {
    /// The picture as colors the eye tells apart (Lab), small enough to be read in a fraction of a second.
    struct Picture {
        let width: Int, height: Int
        fileprivate(set) var l: [Float], a: [Float], b: [Float]
    }

    /// Pixels across the picture that is read.
    static let side = 960
    /// A corner closer than this to another one, in points of the screen, would be taken for a click on it.
    static let apart: CGFloat = 13

    struct Found {
        /// In the unit square of the picture, y down, in order around the area.
        var corners: [CGPoint]
        /// The sides of what was read past which the area goes on.
        var past: [String]
        /// How sharply the picture changes along its border.
        var sharpness: Float = 0
        /// Its part of what was read.
        var share: Double = 0

        func contains(_ point: CGPoint) -> Bool {
            var inside = false
            for (i, a) in corners.enumerated() {
                let b = corners[(i + 1) % corners.count]
                guard (a.y > point.y) != (b.y > point.y) else { continue }
                if point.x < a.x + (point.y - a.y) / (b.y - a.y) * (b.x - a.x) { inside.toggle() }
            }
            return inside
        }
    }

    /// nil: nothing there has an edge. `apart`: the least distance between two corners, over the width of the picture.
    static func find(in picture: Picture, around seeds: [CGPoint], within: CGRect, most: Int = 60, apart: CGFloat) -> Found? {
        all(in: picture, sharp: change(picture), around: seeds, within: clear(within, in: picture, around: seeds), most: most, apart: apart).first
    }

    /// What is read, without the bars the page has along its sides. A straight line right across it is the edge of a tool bar: a hillside
    /// that went on under that of Google Earth had its sharpest edge there, and was traced for the lava field beside it.
    private static func clear(_ within: CGRect, in p: Picture, around seeds: [CGPoint]) -> CGRect {
        let w = p.width, h = p.height
        var left = max(2, Int(within.minX * CGFloat(w))), right = min(w - 2, Int(within.maxX * CGFloat(w)))
        var top = max(2, Int(within.minY * CGFloat(h))), bottom = min(h - 2, Int(within.maxY * CGFloat(h)))
        guard right - left > 40, bottom - top > 40, let seed = seeds.first else { return within }
        func changes(_ i: Int, _ step: Int) -> Bool {
            let l = p.l[i + step] - p.l[i - step], a = p.a[i + step] - p.a[i - step], b = p.b[i + step] - p.b[i - step]
            return l * l + a * a + b * b > 64
        }
        func isLine(_ along: Range<Int>, _ change: (Int) -> Bool) -> Bool { along.filter(change).count * 20 >= along.count * 19 }
        let across = left..<right, down = top..<bottom, x = Int(seed.x * CGFloat(w)), y = Int(seed.y * CGFloat(h))
        func isRow(_ y: Int) -> Bool { isLine(across) { changes(y * w + $0, 2 * w) } }
        func isColumn(_ x: Int) -> Bool { isLine(down) { changes($0 * w + x, 2) } }
        // Bars are along the sides, and what is asked for is not in one.
        let deep = down.count / 4, wide = across.count / 4
        if let line = (top..<max(top, min(top + deep, y))).last(where: isRow) { top = line + 1 }
        if let line = (min(bottom, max(bottom - deep, y + 1))..<bottom).first(where: isRow) { bottom = line }
        if let line = (left..<max(left, min(left + wide, x))).last(where: isColumn) { left = line + 1 }
        if let line = (min(right, max(right - wide, x + 1))..<right).first(where: isColumn) { right = line }
        return CGRect(
            x: CGFloat(left) / CGFloat(w), y: CGFloat(top) / CGFloat(h), width: CGFloat(right - left) / CGFloat(w), height: CGFloat(bottom - top) / CGFloat(h)
        )
        .intersection(within)
    }

    /// The areas around the same points, the one with the sharpest edge first: a dark lava field is found whole, and so is its darkest part.
    /// `sharp`: how much the picture changes at each pixel, the same whatever the points.
    private static func all(in picture: Picture, sharp: [Float], around seeds: [CGPoint], within: CGRect, most: Int = 60, apart: CGFloat) -> [Found] {
        let w = picture.width, h = picture.height
        func at(_ p: CGPoint) -> (Int, Int) { (min(w - 1, max(0, Int(p.x * CGFloat(w)))), min(h - 1, max(0, Int(p.y * CGFloat(h))))) }
        let allowed = (
            x: Int(within.minX * CGFloat(w))..<max(Int(within.minX * CGFloat(w)) + 1, Int(within.maxX * CGFloat(w))),
            y: Int(within.minY * CGFloat(h))..<max(Int(within.minY * CGFloat(h)) + 1, Int(within.maxY * CGFloat(h)))
        )
        let starts = seeds.map(at).filter { allowed.x.contains($0.0) && allowed.y.contains($0.1) }
        guard !starts.isEmpty else { return [] }
        let far = difference(picture, from: starts)
        let room = allowed.x.count * allowed.y.count
        var steps: [(score: Float, mask: [Bool])] = []
        for limit in stride(from: Float(1.5), through: 7, by: 0.5) {
            var mask = [Bool](repeating: false, count: w * h)
            for y in allowed.y { for x in allowed.x { mask[y * w + x] = far[y * w + x] < limit } }
            mask = grown(grown(mask, w, h, by: 4), w, h, by: -4)
            mask = grown(grown(mask, w, h, by: -2), w, h, by: 2)
            mask = connected(mask, w, h, to: starts)
            let area = mask.reduce(0) { $0 + ($1 ? 1 : 0) }
            guard area > room / 400 else { continue }
            guard area < room * 7 / 10 else { break }
            mask = filled(mask, w, h)
            var sum: Float = 0, count = 0, cut = 0
            for y in allowed.y {
                for x in allowed.x where mask[y * w + x] {
                    // On the side of what may be read, there is no edge: the area goes on past it.
                    if x == allowed.x.lowerBound || y == allowed.y.lowerBound || x == allowed.x.upperBound - 1 || y == allowed.y.upperBound - 1 {
                        cut += 1; continue
                    }
                    guard !mask[y * w + x - 1] || !mask[y * w + x + 1] || !mask[(y - 1) * w + x] || !mask[(y + 1) * w + x] else { continue }
                    sum += sharp[y * w + x]; count += 1
                }
            }
            guard count > 0 else { continue }
            steps.append((sum / Float(count) * (1 - 0.5 * Float(cut) / Float(count + cut)), mask))
        }
        // As more of the ground is let in, the edge gets sharper each time the area is whole, and duller between.
        let peaks = steps.indices.filter { i in
            (i == 0 || steps[i].score > steps[i - 1].score) && (i == steps.count - 1 || steps[i].score >= steps[i + 1].score)
        }
        return peaks.sorted { steps[$0].score > steps[$1].score }.prefix(3).compactMap {
            outlined(steps[$0], w, h, allowed: allowed, most: most, apart: apart)
        }
    }

    private static func outlined(
        _ best: (score: Float, mask: [Bool]), _ w: Int, _ h: Int, allowed: (x: Range<Int>, y: Range<Int>), most: Int, apart: CGFloat
    ) -> Found? {
        guard let edge = contour(best.mask, w, h), edge.count > 8 else { return nil }
        var corners = edge
        for tolerance in stride(from: CGFloat(1), through: 14, by: 0.5) {
            corners = simplified(edge, tolerance: tolerance)
            if corners.count <= most { break }
        }
        let unit = spread(corners.map { CGPoint(x: ($0.x + 0.5) / CGFloat(w), y: ($0.y + 0.5) / CGFloat(h)) }, ratio: CGFloat(h) / CGFloat(w), apart: apart)
        guard unit.count >= 3 else { return nil }
        func reaches(_ side: [(Int, Int)]) -> Bool { side.filter { best.mask[$0.1 * w + $0.0] }.count > side.count / 50 }
        let left = allowed.x.lowerBound, right = allowed.x.upperBound - 1, top = allowed.y.lowerBound, bottom = allowed.y.upperBound - 1
        let sides = [
            ("top", allowed.x.map { ($0, top) }), ("bottom", allowed.x.map { ($0, bottom) }), ("left", allowed.y.map { (left, $0) }),
            ("right", allowed.y.map { (right, $0) }),
        ]
        return Found(
            corners: unit, past: sides.filter { reaches($0.1) }.map(\.0), sharpness: best.score,
            share: Double(best.mask.reduce(0) { $0 + ($1 ? 1 : 0) }) / Double(allowed.x.count * allowed.y.count))
    }

    /// The areas that may be the one meant by a point, the best first: a point a little beside a lava field falls on the hill next to
    /// it, whose color goes on everywhere, while the field has an edge all around. `reach`: how far beside, over the width.
    static func near(_ point: CGPoint, and others: [CGPoint], in picture: Picture, within: CGRect, apart: CGFloat, reach: CGFloat) -> [Found] {
        let ratio = CGFloat(picture.height) / CGFloat(picture.width), within = clear(within, in: picture, around: [point] + others)
        var starts = [[point] + others]
        for ring in 1...3 {
            for k in 0..<8 {
                let angle = CGFloat(k) * .pi / 4 + CGFloat(ring), r = reach * CGFloat(ring) / 3
                starts.append([CGPoint(x: point.x + r * cos(angle), y: point.y + r * sin(angle) / ratio)])
            }
        }
        let sharp = change(picture)
        var found = [[Found]](repeating: [], count: starts.count)
        found.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            let starts = starts
            DispatchQueue.concurrentPerform(iterations: starts.count) { i in
                out[i] = all(in: picture, sharp: sharp, around: starts[i].filter(within.contains), within: within, apart: apart)
            }
        }
        // What was pointed at, when it has an edge of its own, wins over a neighbor that is hardly sharper.
        for i in found[0].indices where found[0][i].past.isEmpty { found[0][i].sharpness *= 1.25 }
        let whole = found.joined().filter { $0.past.isEmpty && $0.share > 0.004 }.sorted { ($0.sharpness, $0.share) > ($1.sharpness, $1.share) }
        var kept: [Found] = []
        for area in whole where !kept.contains(where: { same($0, area) }) && area.sharpness > whole[0].sharpness * 0.7 { kept.append(area) }
        if kept.isEmpty, let pointed = found[0].first { return [pointed] }
        // Of a lava field, the darkest side and the field without its crater are found too: Holo took one of them for the whole.
        let parts = kept.map { f in kept.contains { $0.share > f.share && $0.sharpness > f.sharpness * 0.9 && isPart(f.corners, of: $0.corners) } }
        return Array(zip(kept, parts).filter { !$0.1 }.map(\.0).prefix(3))
    }

    /// Whether an outline only cuts a piece off another one: it is inside it and follows its edge most of the way. What stands in the
    /// middle of an area, like an island in a lake, has an edge of its own.
    static func isPart(_ inner: [CGPoint], of outer: [CGPoint], slack: CGFloat = 0.008) -> Bool {
        let sides = zip(outer, outer.dropFirst() + outer.prefix(1))
        var inside = 0, shared = 0
        for p in inner {
            var isInside = false, isShared = false
            for (a, b) in sides {
                let along = CGVector(dx: b.x - a.x, dy: b.y - a.y), length = along.dx * along.dx + along.dy * along.dy
                let t = length > 0 ? min(1, max(0, ((p.x - a.x) * along.dx + (p.y - a.y) * along.dy) / length)) : 0
                if hypot(a.x + t * along.dx - p.x, a.y + t * along.dy - p.y) < slack { isShared = true }
                if (a.y > p.y) != (b.y > p.y), p.x < a.x + (p.y - a.y) / (b.y - a.y) * along.dx { isInside.toggle() }
            }
            inside += isInside || isShared ? 1 : 0
            shared += isShared ? 1 : 0
        }
        return inside * 10 >= inner.count * 9 && shared * 10 >= inner.count * 6
    }

    /// The same outline, begun at the corner that has the most room around it. A page closes a shape on a click near its first corner:
    /// with another corner close by, on either side of a narrow place, the shape would end there and the next clicks would be lost.
    static func closing(_ corners: [CGPoint], ratio: CGFloat = 1) -> [CGPoint] {
        func room(_ i: Int) -> CGFloat {
            corners.indices.filter { $0 != i }.map { hypot(corners[$0].x - corners[i].x, (corners[$0].y - corners[i].y) * ratio) }.min() ?? 0
        }
        guard corners.count > 3, let start = corners.indices.max(by: { room($0) < room($1) }) else { return corners }
        return Array(corners[start...] + corners[..<start])
    }

    private static func same(_ f: Found, _ g: Found) -> Bool {
        func box(_ f: Found) -> CGRect { f.corners.reduce(CGRect(origin: f.corners[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) } }
        let a = box(f), b = box(g), both = a.intersection(b)
        // The whole of a field and its darkest part reach as far as each other: they are two answers, not one.
        guard !both.isNull, min(f.share, g.share) > 0.85 * max(f.share, g.share) else { return false }
        return both.width * both.height > 0.75 * max(a.width * a.height, b.width * b.height)
    }

    /// The picture with an outline drawn on it, to be judged.
    static func drawn(_ corners: [CGPoint], on image: CGImage, side: CGFloat = 1000) -> Data? {
        let w = min(side, CGFloat(image.width)), h = w * CGFloat(image.height) / CGFloat(image.width)
        guard
            let context = CGContext(
                data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // In magenta, the same whichever way round red and blue are.
        for (i, a) in corners.enumerated() {
            let b = corners[(i + 1) % corners.count], steps = max(1, Int(hypot((b.x - a.x) * w, (b.y - a.y) * h)))
            for step in 0...steps {
                let t = CGFloat(step) / CGFloat(steps), x = Int((a.x + (b.x - a.x) * t) * w), y = Int((a.y + (b.y - a.y) * t) * h)
                for (px, py) in [(x, y), (x + 1, y), (x, y + 1), (x - 1, y), (x, y - 1)] where px >= 0 && py >= 0 && px < Int(w) && py < Int(h) {
                    let at = py * context.bytesPerRow + px * 4
                    pixels[at] = 255; pixels[at + 1] = 0; pixels[at + 2] = 255
                }
            }
        }
        return context.makeImage().flatMap { ScreenCapture.encodeJPEG($0) }
    }

    /// Which of the outlines follows what was asked for: its place in the list, nil when none does.
    static func choose(_ areas: [Found], on image: CGImage, element: String, client: HoloClient, model: String) async -> Int? {
        let pictures = areas.compactMap { drawn($0.corners, on: image) }
        guard pictures.count == areas.count else { return nil }
        var options = HoloClient.Options()
        options.model = model
        options.thinking = false
        options.maxTokens = 60
        options.temperature = 0
        let tool: [String: Any] = [
            "type": "function",
            "function": [
                "name": "choose", "description": "The picture whose magenta outline follows the area.",
                "parameters": [
                    "type": "object", "properties": ["picture": ["type": "integer", "description": "Its number, from 1; 0 if none follows it"]],
                    "required": ["picture"],
                ],
            ],
        ]
        var parts: [Message.Part] = []
        for (i, picture) in pictures.enumerated() { parts += [.text("Picture \(i + 1)"), .jpeg(picture)] }
        parts.append(
            .text("Each picture shows a magenta outline. In which one does it follow the whole of: \(element)? Answer with the choose tool, 0 if none does."))
        let messages: [Message] = [.system("You check outlines drawn on maps and pictures."), .user(parts)]
        do {
            for try await event in client.stream(messages: messages, tools: [tool], options: options) {
                if case .toolCall(let call) = event, call.name == "choose",
                    let n = (call.args["picture"] as? Int) ?? (call.args["picture"] as? Double).map(Int.init)
                {
                    return (1...areas.count).contains(n) ? n - 1 : nil
                }
            }
        } catch {}
        return nil
    }

    /// The corner of `room` with the most room between it and all of `points`: where the pointer is out of the way.
    static func farthest(from points: [CGPoint], in room: CGRect) -> CGPoint? {
        [(room.minX, room.minY), (room.maxX, room.minY), (room.minX, room.maxY), (room.maxX, room.maxY)].map { CGPoint(x: $0.0, y: $0.1) }
            .max { a, b in
                func near(_ c: CGPoint) -> CGFloat { points.map { hypot($0.x - c.x, $0.y - c.y) }.min() ?? 0 }
                return near(a) < near(b)
            }
    }

    /// Of `points`, in the unit square, those a window opened over: all of their surroundings are another picture. A mark, a line or the
    /// name of a place, which lights up under the pointer, only change some of them.
    static func covered(_ points: [CGPoint], before: Data, after: Data) -> [CGPoint] {
        around(points, 8, before: before, after: after) { changes in changes.filter { $0 > 12 }.count * 10 >= changes.count * 6 }
    }

    /// Of `points`, those where something is drawn now, be it a mark or a line.
    static func marked(_ points: [CGPoint], before: Data, after: Data) -> [CGPoint] {
        around(points, 4, before: before, after: after) { changes in changes.reduce(0, +) > 6 * Float(changes.count) }
    }

    /// `changed`: how much each pixel around a point changed.
    private static func around(_ points: [CGPoint], _ reach: Int, before: Data, after: Data, _ changed: ([Float]) -> Bool) -> [CGPoint] {
        guard let a = FrameDiff.image(before).flatMap(picture), let b = FrameDiff.image(after).flatMap(picture), a.width == b.width, a.height == b.height
        else { return [] }
        return points.filter { p in
            let x = Int(p.x * CGFloat(a.width)), y = Int(p.y * CGFloat(a.height))
            var changes: [Float] = []
            for v in max(0, y - reach)...max(0, min(a.height - 1, y + reach)) {
                for u in max(0, x - reach)...max(0, min(a.width - 1, x + reach)) {
                    let i = v * a.width + u
                    changes.append(abs(a.l[i] - b.l[i]) + abs(a.a[i] - b.a[i]) + abs(a.b[i] - b.b[i]))
                }
            }
            return !changes.isEmpty && changed(changes)
        }
    }

    // MARK: the picture

    static func picture(_ image: CGImage) -> Picture? {
        let scale = min(1, Double(side) / Double(image.width)), w = max(8, Int(Double(image.width) * scale)), h = max(8, Int(Double(image.height) * scale))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard
                let context = CGContext(
                    data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        // Blue first, the one order that is the same on every system.
        for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }
        return picture(rgb: bytes, stride: 4, width: w, height: h)
    }

    static func picture(rgb bytes: [UInt8], stride n: Int, width w: Int, height h: Int) -> Picture {
        let linear = (0..<256).map { v -> Float in
            let c = Float(v) / 255; return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
        }
        func f(_ t: Float) -> Float { t > 0.008856 ? cbrtf(t) : 7.787 * t + 16 / 116 }
        var l = [Float](repeating: 0, count: w * h), a = l, b = l
        for i in 0..<(w * h) {
            let r = linear[Int(bytes[i * n])], g = linear[Int(bytes[i * n + 1])], u = linear[Int(bytes[i * n + 2])]
            let x = f((0.4124 * r + 0.3576 * g + 0.1805 * u) / 0.9505), y = f(0.2126 * r + 0.7152 * g + 0.0722 * u)
            let z = f((0.0193 * r + 0.1192 * g + 0.9505 * u) / 1.089)
            l[i] = 116 * y - 16; a[i] = 500 * (x - y); b[i] = 200 * (y - z)
        }
        return Picture(width: w, height: h, l: blurred(l, w, h, 2), a: blurred(a, w, h, 2), b: blurred(b, w, h, 2))
    }

    private static func blurred(_ v: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        func pass(_ v: [Float], _ n: Int, _ m: Int, _ step: Int, _ line: Int) -> [Float] {
            var out = v
            for j in 0..<m {
                var sum: Float = 0
                for k in -r...r { sum += v[j * line + min(n - 1, max(0, k)) * step] }
                for i in 0..<n {
                    out[j * line + i * step] = sum / Float(2 * r + 1)
                    sum += v[j * line + min(n - 1, i + r + 1) * step] - v[j * line + max(0, i - r) * step]
                }
            }
            return out
        }
        return pass(pass(v, w, h, 1, w), h, w, w, 1)
    }

    /// How far each pixel is from the nearest of the starts, in units of how much the picture varies around that start.
    private static func difference(_ p: Picture, from starts: [(Int, Int)]) -> [Float] {
        let w = p.width, h = p.height, r = max(3, w / 130)
        var far = [Float](repeating: .infinity, count: w * h)
        for (sx, sy) in starts {
            var around: [Int] = []
            for y in max(0, sy - r)...min(h - 1, sy + r) { for x in max(0, sx - r)...min(w - 1, sx + r) { around.append(y * w + x) } }
            func usual(_ v: [Float], _ least: Float) -> (Float, Float) {
                let sorted = around.map { v[$0] }.sorted(), middle = sorted[sorted.count / 2]
                let spread = around.map { abs(v[$0] - middle) }.sorted()[around.count / 2] * 1.5
                return (middle, max(least, min(spread, least * 2)))
            }
            let (l, dl) = usual(p.l, 4), (a, da) = usual(p.a, 1.8), (b, db) = usual(p.b, 1.8)
            for i in 0..<(w * h) {
                let x = (p.l[i] - l) / dl, y = (p.a[i] - a) / da, z = (p.b[i] - b) / db
                far[i] = min(far[i], (x * x + y * y + z * z).squareRoot())
            }
        }
        return far
    }

    /// How much the picture changes at each pixel.
    private static func change(_ p: Picture) -> [Float] {
        let w = p.width, h = p.height
        var out = [Float](repeating: 0, count: w * h)
        for y in 2..<(h - 2) {
            for x in 2..<(w - 2) {
                let i = y * w + x
                var sum: Float = 0
                for v in [p.l, p.a, p.b] { let dx = v[i + 2] - v[i - 2], dy = v[i + 2 * w] - v[i - 2 * w]; sum += dx * dx + dy * dy }
                out[i] = sum.squareRoot()
            }
        }
        return out
    }

    // MARK: the area

    /// Grown by `r` pixels, or shrunk when it is negative.
    private static func grown(_ mask: [Bool], _ w: Int, _ h: Int, by r: Int) -> [Bool] {
        let value = r > 0, r = abs(r)
        func pass(_ m: [Bool], _ n: Int, _ lines: Int, _ step: Int, _ line: Int) -> [Bool] {
            var out = m
            for j in 0..<lines {
                var last = -r - 1
                for i in 0..<n where m[j * line + i * step] == value {
                    for k in max(last + r + 1, i - r, 0)...max(max(last + r + 1, i - r, 0), min(n - 1, i + r)) where k < n { out[j * line + k * step] = value }
                    last = i
                }
            }
            return out
        }
        return pass(pass(mask, w, h, 1, w), h, w, w, 1)
    }

    private static func connected(_ mask: [Bool], _ w: Int, _ h: Int, to starts: [(Int, Int)]) -> [Bool] {
        flood(w, h, from: starts.map { $0.1 * w + $0.0 }.filter { mask[$0] }) { mask[$0] }
    }

    /// Without its holes: an island in the lava stays inside the outline.
    private static func filled(_ mask: [Bool], _ w: Int, _ h: Int) -> [Bool] {
        // In steps: in one expression, some compilers give up on it.
        var sides: [Int] = []
        for x in 0..<w { sides += [x, (h - 1) * w + x] }
        for y in 0..<h { sides += [y * w, y * w + w - 1] }
        return flood(w, h, from: sides.filter { !mask[$0] }) { !mask[$0] }.map { !$0 }
    }

    private static func flood(_ w: Int, _ h: Int, from starts: [Int], where open: (Int) -> Bool) -> [Bool] {
        var out = [Bool](repeating: false, count: w * h), stack = starts
        for i in starts { out[i] = true }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            for n in [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1] where n >= 0 && !out[n] && open(n) {
                out[n] = true; stack.append(n)
            }
        }
        return out
    }

    /// The outer edge of the largest part, clockwise.
    private static func contour(_ mask: [Bool], _ w: Int, _ h: Int) -> [CGPoint]? {
        var seen = [Bool](repeating: false, count: w * h), start = -1, most = 0
        for i in 0..<(w * h) where mask[i] && !seen[i] {
            let part = flood(w, h, from: [i]) { mask[$0] }
            var count = 0
            for j in i..<(w * h) where part[j] { seen[j] = true; count += 1 }
            if count > most { most = count; start = i }
        }
        guard start >= 0 else { return nil }
        let around = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
        func inside(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && mask[y * w + x] }
        var x = start % w, y = start / w, from = 4
        let first = (x, y)
        var edge = [CGPoint(x: x, y: y)]
        for _ in 0..<(w * h) {
            var moved = false
            for k in 1...8 {
                let d = (from + k) % 8
                guard inside(x + around[d].0, y + around[d].1) else { continue }
                x += around[d].0; y += around[d].1; from = (d + 4) % 8; moved = true
                break
            }
            guard moved, (x, y) != first else { break }
            edge.append(CGPoint(x: x, y: y))
        }
        return edge
    }

    // MARK: the corners

    /// Douglas-Peucker on a closed line, from two points far apart.
    private static func simplified(_ line: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard line.count > 3 else { return line }
        let other = line.indices.max { hypot(line[$0].x - line[0].x, line[$0].y - line[0].y) < hypot(line[$1].x - line[0].x, line[$1].y - line[0].y) }!
        func part(_ p: ArraySlice<CGPoint>) -> [CGPoint] {
            guard p.count > 2, let a = p.first, let b = p.last else { return Array(p) }
            let length = max(0.001, hypot(b.x - a.x, b.y - a.y))
            var far: (Int, CGFloat) = (p.startIndex, 0)
            for i in p.indices {
                let d = abs((b.x - a.x) * (a.y - p[i].y) - (a.x - p[i].x) * (b.y - a.y)) / length
                if d > far.1 { far = (i, d) }
            }
            return far.1 <= tolerance ? [a, b] : part(p[...far.0]).dropLast() + part(p[far.0...])
        }
        return part(line[...other]).dropLast() + part(line[other...] + [line[0]]).dropLast()
    }

    /// Without the corners too close to one that is kept. `ratio`: height over width.
    private static func spread(_ corners: [CGPoint], ratio: CGFloat, apart: CGFloat) -> [CGPoint] {
        var kept: [CGPoint] = []
        for p in corners where !kept.contains(where: { hypot($0.x - p.x, ($0.y - p.y) * ratio) < apart }) { kept.append(p) }
        return kept
    }
}
