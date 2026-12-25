import SpriteKit
import UIKit

/// How a play ended.
enum PlayResult {
    case goal          // the shot went in
    case saved         // the keeper got to the ball
    case intercepted   // a defender got to the ball
    case noShot        // the ball never reached a shot

    var title: String {
        switch self {
        case .goal: "هدف!"
        case .saved: "صدّها الحارس"
        case .intercepted: "قطعها المدافع"
        case .noShot: "ما سدّدت"
        }
    }

    var hint: String {
        switch self {
        case .goal: "خطة ناجحة"
        case .saved: "الحارس يميل لجهة الكرة. سدّد في الزاوية البعيدة"
        case .intercepted: "المدافعين يقربون من الكرة. مرّر قبل ما يوصلون"
        case .noShot: "آخر لاعب توصله الكرة يحتاج سهم للمرمى"
        }
    }
}

/// Everything that changes while a play runs, frame by frame.
final class PlaySimulation {

    /// A path a player follows, measured by distance so speed stays even.
    struct Motion {
        let points: [CGPoint]
        let cumulative: [CGFloat]
        var length: CGFloat { cumulative.last ?? 0 }

        init(points: [CGPoint]) {
            self.points = points
            var sums: [CGFloat] = [0]
            for (a, b) in zip(points, points.dropFirst()) {
                sums.append(sums[sums.count - 1] + a.distance(to: b))
            }
            cumulative = sums
        }

        func position(at distance: CGFloat) -> CGPoint {
            guard let first = points.first else { return .zero }
            guard distance > 0 else { return first }
            guard distance < length else { return points[points.count - 1] }
            var i = 1
            while i < cumulative.count - 1 && cumulative[i] < distance { i += 1 }
            let segment = cumulative[i] - cumulative[i - 1]
            let t = segment > 0 ? (distance - cumulative[i - 1]) / segment : 0
            let a = points[i - 1], b = points[i]
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
    }

    enum Arrival {
        case receiver(Int)
        case goal
    }

    enum Ball {
        case carried(by: Int)
        case flying(from: CGPoint, to: CGPoint, start: TimeInterval,
                    duration: TimeInterval, then: Arrival)
        case waiting(at: CGPoint, for: Int)
        case stopped
    }

    var time: TimeInterval = 0
    var lastUpdate: TimeInterval?
    var runs: [Int: Motion] = [:]
    var ball = Ball.carried(by: 0)
    var hasPlayed: Set<Int> = []
    var result: PlayResult?
    var winner: CGPoint?
    var defenderHomes: [CGPoint] = []
    var onFinish: (@MainActor (PlayResult) -> Void)?
}

/// "Play": everyone moves at the same time, and the opponents react.
///
/// Rules:
/// - Every attacker runs his line from the start, at the same speed.
/// - The ball starts with attacker 0. If he has a run, he dribbles it.
/// - A player plays the ball (pass or shot) once his own run is over
///   and the ball has reached him.
/// - A pass goes to where the teammate's run ends (into space),
///   and waits there if it arrives first.
/// - Defenders move toward the ball, but never far from their spot.
/// - The keeper leans toward the side the ball is on.
/// - If the ball comes within reach of a defender or the keeper, they win it.
extension PitchScene {

    // MARK: Tuning

    /// Players cross a fifth of the pitch length each second.
    private var runSpeed: CGFloat { field.height * 0.2 }
    /// The ball is three times faster than a player.
    private var ballSpeed: CGFloat { runSpeed * 3 }
    /// Defenders are slower than attackers: they react, they don't know the plan.
    private var defenderSpeed: CGFloat { runSpeed * 0.45 }
    /// How far a defender will leave his spot.
    private var defenderLeash: CGFloat { field.height * 0.12 }
    private var keeperSpeed: CGFloat { runSpeed * 0.7 }
    /// How close the ball must come for an opponent to win it (centre to centre).
    private var defenderReach: CGFloat { playerRadius * 1.6 }
    private var keeperReach: CGFloat { playerRadius * 1.4 }

    // MARK: The ball's journey

    /// The passes and shot that will really happen, in order,
    /// starting from the player who has the ball.
    func ballChain() -> [(from: Int, move: AttackPlan.BallMove)] {
        var chain: [(from: Int, move: AttackPlan.BallMove)] = []
        var holder = 0
        var seen: Set<Int> = [0]
        while let move = plan.ballMoves[holder] {
            chain.append((holder, move))
            guard case .pass(let to) = move, !seen.contains(to) else { break }
            seen.insert(to)
            holder = to
        }
        return chain
    }

    // MARK: Play and reset

    /// Runs the drawn plan. Calls `onFinish` with the result when everything has stopped.
    func play(onFinish: @escaping @MainActor (PlayResult) -> Void) {
        guard !isPlaying else { return }
        cancelDrawing()
        isPlaying = true
        planLayer.alpha = 0.35

        let sim = PlaySimulation()
        for (index, run) in plan.runs {
            sim.runs[index] = .init(points: Self.smoothPoints(through: run.map(toScene)))
        }
        sim.defenderHomes = defenderNodes.map(\.position)
        sim.onFinish = onFinish
        simulation = sim
    }

    /// Puts everyone back where they started. The drawn lines stay.
    func reset() {
        layout()
    }

    // MARK: Frame by frame

    override func update(_ currentTime: TimeInterval) {
        guard let sim = simulation, sim.result == nil else { return }
        defer { sim.lastUpdate = currentTime }
        guard let last = sim.lastUpdate else { return }
        let dt = min(currentTime - last, 1.0 / 30)
        sim.time += dt

        moveAttackers(sim)
        moveBall(sim)
        moveOpponents(sim, dt: dt)
        checkContact(sim)
        checkNoShot(sim)

        if let result = sim.result {
            finish(sim, with: result)
        }
    }

    private func runIsOver(_ index: Int, _ sim: PlaySimulation) -> Bool {
        guard let run = sim.runs[index] else { return true }
        return CGFloat(sim.time) * runSpeed >= run.length
    }

    private func moveAttackers(_ sim: PlaySimulation) {
        for (index, run) in sim.runs {
            attackerNodes[index].position = run.position(at: CGFloat(sim.time) * runSpeed)
        }
    }

    private func moveBall(_ sim: PlaySimulation) {
        guard let ball = ballNode else { return }

        switch sim.ball {
        case .carried(let holder):
            ball.position = attackerNodes[holder].position + ballOffset
            guard runIsOver(holder, sim), !sim.hasPlayed.contains(holder),
                  let move = plan.ballMoves[holder] else { return }
            sim.hasPlayed.insert(holder)

            let start = ball.position
            let target: CGPoint
            let arrival: PlaySimulation.Arrival
            switch move {
            case .pass(let to):
                target = finalPosition(of: to) + ballOffset
                arrival = .receiver(to)
            case .shot(let aim):
                target = toScene(aim)
                arrival = .goal
            }
            sim.ball = .flying(from: start, to: target, start: sim.time,
                               duration: TimeInterval(start.distance(to: target) / ballSpeed),
                               then: arrival)

        case .flying(let from, let to, let start, let duration, let then):
            let progress = duration > 0 ? min(1, (sim.time - start) / duration) : 1
            let eased = 1 - (1 - progress) * (1 - progress)   // slows down at the end
            ball.position = CGPoint(x: from.x + (to.x - from.x) * eased,
                                    y: from.y + (to.y - from.y) * eased)
            guard progress >= 1 else { return }
            switch then {
            case .goal:
                sim.ball = .stopped
                sim.result = .goal
            case .receiver(let mate):
                sim.ball = runIsOver(mate, sim) ? .carried(by: mate) : .waiting(at: to, for: mate)
            }

        case .waiting(let spot, let mate):
            ball.position = spot
            if runIsOver(mate, sim) { sim.ball = .carried(by: mate) }

        case .stopped:
            break
        }
    }

    private func moveOpponents(_ sim: PlaySimulation, dt: TimeInterval) {
        guard let ball = ballNode else { return }
        let carrier: Int? = if case .carried(let holder) = sim.ball { holder } else { nil }

        // Defenders: head for the ball, stay near home, step around attackers.
        for (i, defender) in defenderNodes.enumerated() {
            let home = sim.defenderHomes[i]
            var next = step(from: defender.position, toward: ball.position,
                            by: defenderSpeed * CGFloat(dt))
            if next.distance(to: home) > defenderLeash {
                let away = next - home
                let scale = defenderLeash / max(away.length, 0.001)
                next = home + CGPoint(x: away.x * scale, y: away.y * scale)
            }
            for (j, attacker) in attackerNodes.enumerated() where j != carrier {
                let gap = next - attacker.position
                let minimum = playerRadius * 2
                if gap.length < minimum {
                    let push = minimum / max(gap.length, 0.001)
                    next = attacker.position + CGPoint(x: gap.x * push, y: gap.y * push)
                }
            }
            defender.position = next
        }

        // Keeper: slides along his line, leaning a little toward the ball's side.
        // Once a shot is struck he only has time for a small reaction.
        if let keeperNode {
            var shotInFlight = false
            if case .flying(_, _, _, _, .goal) = sim.ball { shotInFlight = true }
            let speed = shotInFlight ? keeperSpeed * 0.1 : keeperSpeed

            let target = CGPoint(x: keeperX(forBallAt: ball.position), y: keeperNode.position.y)
            keeperNode.position = step(from: keeperNode.position, toward: target,
                                       by: speed * CGFloat(dt))
        }
    }

    private func checkContact(_ sim: PlaySimulation) {
        guard sim.result == nil, let ball = ballNode else { return }
        for defender in defenderNodes
        where defender.position.distance(to: ball.position) < defenderReach {
            win(sim, by: defender.position, result: .intercepted)
            return
        }
        if let keeperNode, keeperNode.position.distance(to: ball.position) < keeperReach {
            win(sim, by: keeperNode.position, result: .saved)
        }
    }

    private func win(_ sim: PlaySimulation, by opponent: CGPoint, result: PlayResult) {
        sim.ball = .stopped
        sim.result = result
        sim.winner = opponent
    }

    /// No shot coming: the ball is held, nobody will play it, and every run is over.
    private func checkNoShot(_ sim: PlaySimulation) {
        guard sim.result == nil, case .carried(let holder) = sim.ball else { return }
        let willPlay = plan.ballMoves[holder] != nil && !sim.hasPlayed.contains(holder)
        let allRunsOver = sim.runs.keys.allSatisfy { runIsOver($0, sim) }
        if !willPlay && allRunsOver {
            sim.result = .noShot
        }
    }

    private func finish(_ sim: PlaySimulation, with result: PlayResult) {
        celebrate(result, winner: sim.winner)
        let onFinish = sim.onFinish
        run(.sequence([
            .wait(forDuration: 0.6),
            .run { MainActor.assumeIsolated { onFinish?(result) } },
        ]))
    }

    // MARK: Showing the result

    private func celebrate(_ result: PlayResult, winner: CGPoint?) {
        switch result {
        case .goal:
            // A short white flash and a glowing goal.
            let flash = SKSpriteNode(color: .white, size: size)
            flash.anchorPoint = .zero
            flash.zPosition = 10
            flash.alpha = 0
            addChild(flash)
            flash.run(.sequence([
                .fadeAlpha(to: 0.45, duration: 0.04),
                .fadeOut(withDuration: 0.12),
                .removeFromParent(),
            ]))

            let glow = SKShapeNode(rect: goalRect.insetBy(dx: -6, dy: -6), cornerRadius: 5)
            glow.strokeColor = Palette.highlight
            glow.lineWidth = 4
            glow.zPosition = 4
            addChild(glow)
            glow.run(.repeat(.sequence([.fadeAlpha(to: 0.2, duration: 0.15),
                                        .fadeAlpha(to: 1, duration: 0.15)]), count: 3))

            UINotificationFeedbackGenerator().notificationOccurred(.success)

        case .saved, .intercepted:
            if let winner {
                let ring = SKShapeNode(circleOfRadius: playerRadius + 7)
                ring.strokeColor = Palette.highlight
                ring.lineWidth = 3
                ring.position = winner
                ring.zPosition = 4
                addChild(ring)
                ring.setScale(1.6)
                ring.run(.scale(to: 1, duration: 0.15))
            }
            UINotificationFeedbackGenerator().notificationOccurred(.warning)

        case .noShot:
            break
        }
    }

    // MARK: Helpers

    /// Where along his line the keeper wants to be: leaning toward the ball's side,
    /// which closes the near post and leaves the far corner open.
    func keeperX(forBallAt ball: CGPoint) -> CGFloat {
        let lean = (ball.x - field.midX) * 0.3
        let limit = goalWidth * 0.35
        return field.midX + min(max(lean, -limit), limit)
    }

    private func step(from a: CGPoint, toward b: CGPoint, by distance: CGFloat) -> CGPoint {
        let gap = b - a
        let length = gap.length
        guard length > distance, length > 0 else { return b }
        return a + CGPoint(x: gap.x / length * distance, y: gap.y / length * distance)
    }

    /// Dense points along the same smooth curve that is drawn on screen.
    static func smoothPoints(through points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var result = [points[0]]
        for i in 0..<(points.count - 1) {
            let p0 = points[max(i - 1, 0)]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = points[min(i + 2, points.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            for s in 1...8 {
                let t = CGFloat(s) / 8
                let u = 1 - t
                let x = u * u * u * p1.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p2.x
                let y = u * u * u * p1.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p2.y
                result.append(CGPoint(x: x, y: y))
            }
        }
        return result
    }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    var length: CGFloat { hypot(x, y) }
}
