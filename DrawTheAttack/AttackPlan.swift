import CoreGraphics

/// Everything the player has drawn so far.
///
/// Points are stored in "pitch units" so the plan survives a screen resize:
/// x: 0 = left touchline, 1 = right touchline
/// y: 0 = halfway line,   1 = goal line
struct AttackPlan {

    /// What a player does with the ball once his run (if any) is over.
    enum BallMove: Equatable {
        case pass(to: Int)
        case shot(target: CGPoint)
    }

    /// One run per attacker, keyed by attacker index. Drawing again replaces it.
    var runs: [Int: [CGPoint]] = [:]

    /// One pass or shot per attacker, keyed by attacker index. Drawing again replaces it.
    var ballMoves: [Int: BallMove] = [:]

    var isEmpty: Bool { runs.isEmpty && ballMoves.isEmpty }

    mutating func clear() {
        runs.removeAll()
        ballMoves.removeAll()
    }
}
