import CoreGraphics

/// One situation to solve: where everyone stands at the start.
///
/// Positions are in pitch units (see AttackPlan): x runs 0…1 from the
/// left touchline to the right, y runs 0…1 from the halfway line up to
/// the goal line. The first attacker always starts with the ball.
/// The keeper is not listed: he always starts on his line.
struct Scenario {
    let title: String
    let attackers: [CGPoint]
    let defenders: [CGPoint]
}

extension Scenario {

    /// The scenarios in the order you play them. Each one teaches one idea.
    static let all: [Scenario] = [
        // 1. Shoot across the keeper, into the far corner.
        Scenario(
            title: "الزاوية البعيدة",
            attackers: [CGPoint(x: 0.72, y: 0.62)],
            defenders: []
        ),
        // 2. A defender stands in front of the ball: pass before he gets there.
        Scenario(
            title: "مرّر بدري",
            attackers: [CGPoint(x: 0.30, y: 0.35), CGPoint(x: 0.75, y: 0.55)],
            defenders: [CGPoint(x: 0.38, y: 0.55)]
        ),
    ]
}
