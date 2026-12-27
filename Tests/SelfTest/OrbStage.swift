import Foundation
@testable import DiveKit

/// The little scenes of the glass ball.
func orbStageChecks() {
    func run(_ stage: inout OrbStage, _ seconds: Double, _ wanted: OrbAct.Kind?, ready: Bool = true) -> [OrbAct] {
        var seen: [OrbAct] = []
        for _ in 0..<Int(seconds * 60) {
            stage.tick(1 / 60, wanted: wanted) { _ in ready }
            if let act = stage.act, seen.last != act { seen.append(act) }
        }
        return seen
    }
    var stage = OrbStage()
    check(run(&stage, 2, nil).isEmpty && run(&stage, 2, .working, ready: false).isEmpty, "no act without a reason, nor before its images are read")
    let seen = run(&stage, 80, .working)
    check(Set(seen) == Set(OrbAct.allCases.filter { $0.kind == .working }), "a long task shows every working act")
    check(Set(seen.prefix(5)).count == 5, "none comes back before the others")

    stage = OrbStage()
    _ = run(&stage, 2, .listening)
    check(stage.act?.kind == .listening, "the user speaks: it listens")
    _ = run(&stage, 0.1, .working)
    check(stage.act?.kind == .listening && stage.image >= OrbAct.enters + OrbAct.loops, "it leaves before another kind comes in")
    _ = run(&stage, 1, .working)
    check(stage.act?.kind == .working, "the next one follows without a pause")
    _ = run(&stage, 1, nil)
    check(stage.act == nil, "the ball is back within a second")
}
