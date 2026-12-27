import AppKit
import simd

/// The pixel art look (`pixelArt`): the same shapes and states, on a coarse grid.
enum Pixels {
    /// The outline of the squares of side `cell` for which `inside` says so, the corner of the first one on the origin.
    static func path(cell: CGFloat, columns: Range<Int>, rows: Range<Int>, inside: (_ column: Int, _ row: Int) -> Bool) -> CGPath {
        var out: CGPath = CGMutablePath()
        for row in rows {
            for column in columns where inside(column, row) {
                out = out.union(CGPath(rect: CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell), transform: nil))
            }
        }
        return out
    }

    /// A disc of squares around the origin, `n` of them from its middle to its edge.
    static func disc(_ n: Int, cell: CGFloat) -> CGPath {
        path(cell: cell, columns: -n..<n, rows: -n..<n) { x, y in hypot(Double(x) + 0.5, Double(y) + 0.5) <= Double(n) }
    }

    /// Fills the squares of a drawing, its middle on the origin of the context.
    static func fill(_ rows: [String], cell: CGFloat, in c: CGContext, where kept: (Int, Int) -> Bool = { _, _ in true }) {
        let half = CGFloat(rows.count) / 2
        for (y, row) in rows.enumerated() {
            for (x, square) in row.enumerated() where square == "#" && kept(x, y) {
                c.fill(CGRect(x: (CGFloat(x) - half) * cell, y: (CGFloat(y) - half) * cell, width: cell, height: cell))
            }
        }
    }

    /// Fills a disc of squares around the origin of the context.
    static func disc(radius: CGFloat, cell: CGFloat, in c: CGContext) {
        let n = Int((radius / cell).rounded(.up))
        for y in -n..<n {
            let reach = (radius * radius / (cell * cell) - pow(CGFloat(y) + 0.5, 2))
            guard reach > 0 else { continue }
            let wide = (reach.squareRoot()).rounded()
            if wide > 0 { c.fill(CGRect(x: -wide * cell, y: CGFloat(y) * cell, width: 2 * wide * cell, height: cell)) }
        }
    }
}

/// The sphere in pixel art: a lit ball in five tones, with two eyes. The state changes how the light falls on it, and its look.
struct PixelBall {
    static let side = 12
    /// Frames a second: slower than the display, as a drawn animation.
    private static let rate = 14.0
    /// How long a state takes to replace the one before, square by square.
    private static let change = 0.28

    private var state = Sphere.State.waiting, old = Sphere.State.waiting
    private var drawn: Drawn?

    /// All that a frame depends on: the same again is not painted again.
    struct Drawn: Equatable {
        var time: Int, age: Int, eyes: Set<Int>, tones: [SIMD3<Double>], cells: [Int8]
    }

    /// The tone of each square, row by row from the top, -1 outside the ball; nil when nothing changed.
    mutating func frame(_ sphere: Sphere) -> Drawn? {
        if sphere.state != state { old = state; state = sphere.state }
        let time = Int(sphere.time * Self.rate), age = Int(min(sphere.age, 4) * Self.rate)
        let white = SIMD3<Double>(repeating: 1)
        let tones = [
            sphere.dark * 0.42, sphere.dark * 0.78, simd_mix(sphere.dark, sphere.lit, .init(repeating: 0.3)),
            simd_mix(sphere.dark, sphere.lit, .init(repeating: 0.75)), simd_mix(sphere.lit, white, .init(repeating: 0.6)), sphere.dark * 0.12,
        ]
        let t = Double(time) / Self.rate, since = Double(age) / Self.rate, done = Motion.still ? 1 : since / Self.change
        let eyes = Self.eyes(state, time: t, age: since, gaze: sphere.gaze)
        var next = Drawn(time: time, age: age, eyes: eyes, tones: tones, cells: [])
        if let drawn, drawn.time == time, drawn.age == age, drawn.eyes == eyes, drawn.tones == tones, sphere.lean == nil { return nil }
        let before = done < 1 ? Self.eyes(old, time: t, age: 9, gaze: sphere.gaze) : eyes
        for row in 0..<Self.side {
            for column in 0..<Self.side {
                // Each square changes at its own moment.
                let turned = Double((row * 31 + column * 73) % 17) / 17 < done
                let eye = (turned ? eyes : before).contains(row * Self.side + column)
                next.cells.append(
                    eye
                        ? Int8(5)
                        : Self.tone(
                            column, row, state: turned ? state : old, time: t, age: turned ? since : 9, level: sphere.level, lean: sphere.lean))
            }
        }
        drawn = next
        return next
    }

    /// A failure shakes the ball, by whole squares.
    private static func shake(_ age: Double) -> Int {
        age < 0.5 && !Motion.still ? Int((sin(age * 40) * (1 - age * 2)).rounded()) : 0
    }

    /// 0 the darkest, 4 the lightest (5: the eyes).
    private static func tone(
        _ column: Int, _ row: Int, state: Sphere.State, time t: Double, age: Double, level: Double, lean: SIMD2<Double>?
    ) -> Int8 {
        let half = Double(side) / 2
        let column = state == .failed ? column - shake(age) : column
        let x = (Double(column) + 0.5 - half) / half, y = (half - Double(row) - 0.5) / half, out = x * x + y * y
        guard column >= 0, column < side, out <= 1 else { return -1 }
        let z = (1 - out).squareRoot()
        func lit(_ from: SIMD3<Double>) -> Double { max(0, x * from.x + y * from.y + z * from.z) }
        func bell(_ d: Double, _ width: Double) -> Double { exp(-(d / width) * (d / width)) }
        // The light follows the pointer when it is near.
        let sun = lean.map { SIMD3($0.x * 0.75, $0.y * 0.75, 0.62) } ?? SIMD3(-0.5, 0.6, 0.62), light = lit(sun)
        var v: Double
        switch state {
        case .waiting, .asking, .done, .failed: v = 0.05 + (0.82 + 0.1 * sin(t * 1.5)) * light
        case .listening: v = 0.18 + 0.4 * light + (0.15 + 0.6 * level) * max(0, sin(t * 7 - out.squareRoot() * 6))
        case .thinking: v = 0.05 + pow(lit([0.78 * cos(t * 2.6), 0.78 * sin(t * 2.6), 0.5]), 1.2)
        case .planning: v = row % 4 == 3 ? 0 : 0.3 + 0.2 * light + (row / 4 == Int(t * 2.5) % 3 ? 0.5 : 0)
        case .searching: v = 0.1 + 0.4 * light + 0.8 * bell(y - 0.85 * sin(t * 2.4), 0.24)
        case .reading:
            let behind = (t * 16).truncatingRemainder(dividingBy: 44) - Double(row / 4 * side + column)
            v = row % 4 == 3 ? 0.02 : 0.28 + (behind >= 0 ? 0.75 * exp(-behind / 6) : 0)
        case .working: v = 0.14 + 0.35 * light + (sin(atan2(y, x) * 3 + t * 6 + out.squareRoot() * 3) > 0.15 ? 0.45 : 0)
        case .writing: v = 0.1 + 0.35 * light + 0.8 * bell(y - 0.38 * sin(x * 4 - t * 5), 0.2)
        case .saving:
            let filled = (t * 0.5).truncatingRemainder(dividingBy: 1.3) * 2 - 1
            v = y < filled ? 0.5 + 0.4 * light + 0.4 * bell(y - filled, 0.12) : 0.04 + 0.15 * light
        }
        // It stays a lit ball, light enough for the eyes to show.
        if state != .waiting, state != .asking { v = max(v, (state == .saving ? 0.36 : 0.44) + 0.3 * light) }
        // Between two tones, one square in two; not under the thin eyes, which would get lost in it.
        let plain = [.done, .failed].contains(state) && out < 0.6
        let mixed = plain ? 0.5 : (column + row) % 2 == 0 ? 0.3 : 0.7
        return Int8(min(4, max(0, (v * 4 + mixed).rounded(.down))))
    }

    /// Which squares the two eyes take, in this state.
    private static func eyes(_ state: Sphere.State, time t: Double, age: Double, gaze: SIMD2<Double>?) -> Set<Int> {
        let still = Motion.still
        // Towards the pointer, one square at most.
        var x = 0, y = 0
        if let gaze, simd_length(gaze) > 0.6 {
            let way = simd_normalize(gaze)
            x = Int((way.x * 1.2).rounded()); y = -Int((way.y * 1.2).rounded())
        }
        func sweep(_ speed: Double) -> Int { still ? 0 : Int((1.4 * sin(t * speed)).rounded()) }
        /// Along a line, then back to its start.
        func line(_ speed: Double) -> Int { still ? 0 : [-1, -1, 0, 1, 1][Int(t * speed) % 5] }
        var look = open
        switch state {
        case .waiting: if !still, t.truncatingRemainder(dividingBy: 3.8) < 0.15 { look = shut }
        case .listening: look = !still && t.truncatingRemainder(dividingBy: 4.3) < 0.15 ? shut : wide
        case .thinking: look = small; x = still ? 1 : Int(t * 0.6) % 2 == 0 ? 1 : -1; y = -2
        case .planning: look = small; x = -1; y = -1
        case .searching: look = wide; x = sweep(2.6); y = 0
        case .reading: look = small; x = line(7); y = still ? 0 : Int(t * 1.4) % 3 - 1
        case .working: look = small
        case .writing: look = small; x = line(6); y = 1
        case .saving: look = shut; x = 0; y = 0
        case .asking: look = wide; x = 0; y = !still && t.truncatingRemainder(dividingBy: 1.8) < 0.2 ? -1 : 0
        case .done: look = happy; x = 0; y = !still && age < 0.6 ? -Int(abs(sin(age * 10)).rounded()) : 0
        case .failed: look = crossed; x = shake(age); y = 0
        }
        var out = Set<Int>()
        for (row, squares) in look.enumerated() {
            for (column, square) in squares.enumerated() where square == "#" { out.insert((4 + row + y) * side + column + x) }
        }
        return out
    }

    // Both eyes, from the fifth row down.
    private static let open = ["...##..##...", "...##..##...", "...##..##..."]
    private static let wide = open + ["...##..##..."]
    private static let small = ["............", "...##..##...", "...##..##..."]
    private static let shut = ["............", "............", "..###..###.."]
    private static let happy = ["............", ".###....###.", ".#.#....#.#."]
    private static let crossed = [".#.#....#.#.", "..#......#..", ".#.#....#.#."]
}
