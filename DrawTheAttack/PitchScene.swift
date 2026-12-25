import SpriteKit
import SwiftUI

/// A flat, top-down view of the attacking half.
/// The goal is at the top, the halfway line at the bottom.
///
/// This file draws the pitch and the players.
/// Finger drawing lives in PitchScene+Drawing.swift.
final class PitchScene: SKScene {

    /// Screen areas to keep clear (notch / Dynamic Island, home bar).
    var safeInsets = EdgeInsets() {
        didSet { layout() }
    }

    // MARK: Colors (the "flat pitch" look)

    enum Palette {
        static let grass = SKColor(hex: 0x639922)
        static let stripe = SKColor(hex: 0x6DA529)
        static let line = SKColor.white.withAlphaComponent(0.85)
        static let attacker = SKColor(hex: 0x185FA5)
        static let defender = SKColor(hex: 0xE24B4A)
        static let keeper = SKColor(hex: 0xEF9F27)
        static let ball = SKColor.white
        static let outline = SKColor(hex: 0x2C2C2A).withAlphaComponent(0.35)
        static let plan = SKColor.white
        static let highlight = SKColor(hex: 0xFAC775)
    }

    // MARK: The situation on the pitch (see Scenario.swift)

    /// Who stands where. Setting a new one clears the plan and redraws.
    var scenario = Scenario.all[0] {
        didSet {
            plan.clear()
            layout()
        }
    }

    /// Starting positions in pitch units (see AttackPlan). Attacker 0 has the ball.
    var attackers: [CGPoint] { scenario.attackers }
    var defenders: [CGPoint] { scenario.defenders }
    /// The keeper's spot on his line; his x leans toward the ball's side.
    let keeper = CGPoint(x: 0.5, y: 0.98)

    // MARK: State

    /// What the player has drawn.
    var plan = AttackPlan()

    /// The pitch rectangle on screen, and the size of a player circle.
    private(set) var field = CGRect.zero
    private(set) var playerRadius: CGFloat = 12
    private(set) var goalWidth: CGFloat = 0

    /// Holds the drawn lines, between the pitch markings and the players.
    let planLayer = SKNode()

    /// Finger-drawing state (used by PitchScene+Drawing.swift).
    var activeTouch: UITouch?
    var drawingFrom: Int?
    var livePoints: [CGPoint] = []
    var liveLine: SKShapeNode?
    var selectionRing: SKShapeNode?
    var snapMarker: SKShapeNode?
    var currentSnap: SnapTarget?

    /// Play state (used by PitchScene+Play.swift).
    var attackerNodes: [SKShapeNode] = []
    var ballNode: SKShapeNode?
    var defenderNodes: [SKShapeNode] = []
    var keeperNode: SKShapeNode?
    var isPlaying = false
    var simulation: PlaySimulation?

    /// Where the ball sits relative to the player who has it.
    var ballOffset: CGPoint {
        CGPoint(x: playerRadius * 0.9, y: playerRadius * 1.1)
    }

    // MARK: Scene lifecycle

    override init() {
        super.init(size: CGSize(width: 390, height: 844))
        scaleMode = .resizeFill
        anchorPoint = .zero
        backgroundColor = Palette.grass
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func didMove(to view: SKView) {
        layout()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        layout()
    }

    // MARK: Converting between pitch units and the screen

    func toScene(_ unit: CGPoint) -> CGPoint {
        CGPoint(x: field.minX + unit.x * field.width,
                y: field.minY + unit.y * field.height)
    }

    func toUnit(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - field.minX) / field.width,
                y: (point.y - field.minY) / field.height)
    }

    // MARK: Drawing the pitch

    /// Redraws everything to fit the current screen size.
    func layout() {
        cancelDrawing()
        removeAllActions()
        removeAllChildren()
        attackerNodes = []
        defenderNodes = []
        keeperNode = nil
        ballNode = nil
        isPlaying = false
        simulation = nil
        guard size.width > 0, size.height > 0 else { return }

        let margin: CGFloat = 24
        field = CGRect(
            x: margin,
            y: safeInsets.bottom + margin,
            width: size.width - margin * 2,
            height: size.height - safeInsets.top - safeInsets.bottom - margin * 2
        )
        playerRadius = max(12, field.width * 0.04)
        goalWidth = field.width * 0.2

        drawStripes()
        drawMarkings()
        planLayer.zPosition = 1.5
        planLayer.alpha = 1
        addChild(planLayer)
        drawPlayers()
        redrawPlan()
    }

    private func drawStripes() {
        let bands = 10
        let bandHeight = size.height / CGFloat(bands)
        for i in stride(from: 0, to: bands, by: 2) {
            let band = SKSpriteNode(
                color: Palette.stripe,
                size: CGSize(width: size.width, height: bandHeight)
            )
            band.anchorPoint = .zero
            band.position = CGPoint(x: 0, y: CGFloat(i) * bandHeight)
            band.zPosition = 0
            addChild(band)
        }
    }

    private func drawMarkings() {
        let w = field.width
        let h = field.height
        let path = CGMutablePath()

        // Touchlines, goal line and halfway line.
        path.addRect(field)

        // Penalty area and goal area.
        let boxWidth = w * 0.6
        let boxDepth = h * 0.2
        path.addRect(CGRect(x: field.midX - boxWidth / 2, y: field.maxY - boxDepth,
                            width: boxWidth, height: boxDepth))
        let smallWidth = w * 0.3
        let smallDepth = h * 0.07
        path.addRect(CGRect(x: field.midX - smallWidth / 2, y: field.maxY - smallDepth,
                            width: smallWidth, height: smallDepth))

        // The arc outside the penalty area.
        let spot = CGPoint(x: field.midX, y: field.maxY - h * 0.14)
        let gap = spot.y - (field.maxY - boxDepth)
        let arcRadius = gap * 1.6
        let halfAngle = acos(gap / arcRadius)
        path.move(to: CGPoint(x: spot.x + arcRadius * cos(-.pi / 2 + halfAngle),
                              y: spot.y + arcRadius * sin(-.pi / 2 + halfAngle)))
        path.addArc(center: spot, radius: arcRadius,
                    startAngle: -.pi / 2 + halfAngle, endAngle: -.pi / 2 - halfAngle,
                    clockwise: true)

        // Half of the centre circle, on the halfway line.
        let center = CGPoint(x: field.midX, y: field.minY)
        let centerRadius = w * 0.18
        path.move(to: CGPoint(x: center.x + centerRadius, y: center.y))
        path.addArc(center: center, radius: centerRadius,
                    startAngle: 0, endAngle: .pi, clockwise: false)

        let markings = SKShapeNode(path: path)
        markings.strokeColor = Palette.line
        markings.lineWidth = 3
        markings.zPosition = 1
        addChild(markings)

        // Penalty spot and centre spot.
        for point in [spot, center] {
            let dot = SKShapeNode(circleOfRadius: 3)
            dot.fillColor = Palette.line
            dot.strokeColor = .clear
            dot.position = point
            dot.zPosition = 1
            addChild(dot)
        }

        // The goal, just beyond the goal line.
        let goal = SKShapeNode(rect: goalRect, cornerRadius: 2)
        goal.fillColor = Palette.line
        goal.strokeColor = .clear
        goal.zPosition = 1
        addChild(goal)
    }

    /// The goal mouth on screen.
    var goalRect: CGRect {
        CGRect(x: field.midX - goalWidth / 2, y: field.maxY, width: goalWidth, height: 12)
    }

    private func drawPlayers() {
        @discardableResult
        func place(_ spot: CGPoint, color: SKColor) -> SKShapeNode {
            let player = SKShapeNode(circleOfRadius: playerRadius)
            player.fillColor = color
            player.strokeColor = Palette.outline
            player.lineWidth = 1.5
            player.position = toScene(spot)
            player.zPosition = 2
            addChild(player)
            return player
        }

        attackerNodes = attackers.map { place($0, color: Palette.attacker) }
        defenderNodes = defenders.map { place($0, color: Palette.defender) }

        // The ball sits at the feet of the first attacker, toward goal.
        let carrier = toScene(attackers[0])
        let ballSpot = CGPoint(x: carrier.x + ballOffset.x, y: carrier.y + ballOffset.y)

        // The keeper is already set: on his line, leaning toward the ball's side.
        let keeperDot = place(keeper, color: Palette.keeper)
        keeperDot.position.x = keeperX(forBallAt: ballSpot)
        keeperNode = keeperDot

        let ball = SKShapeNode(circleOfRadius: playerRadius * 0.45)
        ball.fillColor = Palette.ball
        ball.strokeColor = Palette.outline
        ball.lineWidth = 1.5
        ball.position = ballSpot
        ball.zPosition = 3
        addChild(ball)
        ballNode = ball
    }
}

extension SKColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
