import SpriteKit
import UIKit

/// Where a line being drawn will "stick" when the finger lifts.
enum SnapTarget: Equatable {
    case teammate(Int)
    case goal
}

/// Finger drawing: touch an attacker and drag.
/// Where the line ends decides what it is:
/// - on a teammate  → a pass (straight arrow)
/// - in the goal    → a shot (straight arrow)
/// - anywhere else  → a run  (smooth dashed line)
extension PitchScene {

    // MARK: Tuning

    private var touchRadius: CGFloat { playerRadius * 2.2 }   // forgiving touch on a player
    private var snapRadius: CGFloat { playerRadius * 2.5 }    // forgiving drop on a teammate
    private var minimumRunLength: CGFloat { playerRadius * 2 }

    // MARK: Public actions

    /// Removes every drawn line.
    func clearPlan() {
        cancelDrawing()
        plan.clear()
        redrawPlan()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isPlaying, activeTouch == nil, let touch = touches.first else { return }
        let point = touch.location(in: self)
        guard let index = attackerIndex(near: point) else { return }

        activeTouch = touch
        drawingFrom = index
        let start = toScene(attackers[index])
        livePoints = [start]

        let ring = SKShapeNode(circleOfRadius: playerRadius + 7)
        ring.strokeColor = Palette.plan
        ring.lineWidth = 2.5
        ring.position = start
        ring.zPosition = 2.5
        addChild(ring)
        selectionRing = ring

        let line = SKShapeNode()
        line.zPosition = 1.6
        addChild(line)
        liveLine = line

        UISelectionFeedbackGenerator().selectionChanged()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        let point = touch.location(in: self)
        if let last = livePoints.last, last.distance(to: point) >= 6 {
            livePoints.append(point)
            updateLiveLine()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        livePoints.append(touch.location(in: self))
        finishDrawing()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        cancelDrawing()
    }

    // MARK: Drawing in progress

    private func updateLiveLine() {
        guard let from = drawingFrom, let end = livePoints.last else { return }
        let snap = snapTarget(for: end, from: from)

        if snap != currentSnap {
            currentSnap = snap
            showSnapMarker(for: snap)
            if snap != nil { UISelectionFeedbackGenerator().selectionChanged() }
        }

        if let snap {
            let start = finalPosition(of: from)
            style(liveLine, asArrowFrom: start, to: arrowTip(for: snap, from: start))
        } else {
            style(liveLine, asRunThrough: livePoints)
        }
    }

    private func finishDrawing() {
        guard let from = drawingFrom, let end = livePoints.last else {
            cancelDrawing()
            return
        }

        var accepted = true
        switch snapTarget(for: end, from: from) {
        case .teammate(let other):
            plan.ballMoves[from] = .pass(to: other)
        case .goal:
            plan.ballMoves[from] = .shot(target: toUnit(arrowTip(for: .goal, from: finalPosition(of: from))))
        case nil:
            if pathLength(livePoints) >= minimumRunLength {
                plan.runs[from] = thinned(livePoints).map(toUnit)
            } else {
                accepted = false   // just a tap
            }
        }

        cancelDrawing()
        redrawPlan()
        if accepted {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    /// Stops any drawing in progress without changing the plan.
    func cancelDrawing() {
        selectionRing?.removeFromParent()
        liveLine?.removeFromParent()
        snapMarker?.removeFromParent()
        selectionRing = nil
        liveLine = nil
        snapMarker = nil
        currentSnap = nil
        activeTouch = nil
        drawingFrom = nil
        livePoints = []
    }

    // MARK: Showing the plan

    /// Redraws every saved line from the plan.
    func redrawPlan() {
        planLayer.removeAllChildren()
        guard field.width > 0 else { return }

        for (_, run) in plan.runs {
            let node = SKShapeNode()
            style(node, asRunThrough: run.map(toScene))
            planLayer.addChild(node)
        }

        let willHappen = Set(ballChain().map(\.from))
        for (from, move) in plan.ballMoves {
            let start = finalPosition(of: from)
            let tip: CGPoint
            switch move {
            case .pass(let to): tip = arrowTip(for: .teammate(to), from: start)
            case .shot(let target): tip = toScene(target)
            }
            let node = SKShapeNode()
            style(node, asArrowFrom: start, to: tip)
            // A pass or shot from a player who never gets the ball looks faded.
            node.alpha = willHappen.contains(from) ? 1 : 0.3
            planLayer.addChild(node)
        }
    }

    // MARK: Line styles

    /// A run: a smooth, dashed white line.
    private func style(_ node: SKShapeNode?, asRunThrough points: [CGPoint]) {
        guard let node else { return }
        let smooth = Self.smoothPath(through: points)
        node.path = smooth.copy(dashingWithPhase: 0, lengths: [10, 8])
        node.strokeColor = Palette.plan
        node.fillColor = .clear
        node.lineWidth = 3
        node.lineCap = .round
        node.removeAllChildren()
    }

    /// A pass or a shot: a straight white arrow.
    private func style(_ node: SKShapeNode?, asArrowFrom start: CGPoint, to tip: CGPoint) {
        guard let node else { return }
        let path = CGMutablePath()
        let length = start.distance(to: tip)
        guard length > 1 else {
            node.path = nil
            return
        }
        let dir = CGPoint(x: (tip.x - start.x) / length, y: (tip.y - start.y) / length)
        let head: CGFloat = 14
        let base = CGPoint(x: tip.x - dir.x * head, y: tip.y - dir.y * head)
        let side = CGPoint(x: -dir.y * head * 0.55, y: dir.x * head * 0.55)

        path.move(to: start)
        path.addLine(to: base)
        path.move(to: tip)
        path.addLine(to: CGPoint(x: base.x + side.x, y: base.y + side.y))
        path.addLine(to: CGPoint(x: base.x - side.x, y: base.y - side.y))
        path.closeSubpath()

        node.path = path
        node.strokeColor = Palette.plan
        node.fillColor = Palette.plan
        node.lineWidth = 3.5
        node.lineCap = .round
        node.lineJoin = .round
        node.removeAllChildren()
    }

    private func showSnapMarker(for snap: SnapTarget?) {
        snapMarker?.removeFromParent()
        snapMarker = nil
        guard let snap else { return }

        let marker: SKShapeNode
        switch snap {
        case .teammate(let other):
            marker = SKShapeNode(circleOfRadius: playerRadius + 7)
            marker.position = finalPosition(of: other)
        case .goal:
            marker = SKShapeNode(rect: goalRect.insetBy(dx: -5, dy: -5), cornerRadius: 4)
        }
        marker.strokeColor = Palette.highlight
        marker.lineWidth = 3
        marker.zPosition = 2.5
        addChild(marker)
        snapMarker = marker
    }

    // MARK: Geometry helpers

    /// Where an attacker will be once his run is over.
    func finalPosition(of index: Int) -> CGPoint {
        if let end = plan.runs[index]?.last { return toScene(end) }
        return toScene(attackers[index])
    }

    private func attackerIndex(near point: CGPoint) -> Int? {
        attackers.indices
            .map { ($0, toScene(attackers[$0]).distance(to: point)) }
            .filter { $0.1 <= touchRadius }
            .min { $0.1 < $1.1 }?.0
    }

    private func snapTarget(for point: CGPoint, from: Int) -> SnapTarget? {
        // The goal: a generous zone around the goal mouth.
        let goalZone = CGRect(x: field.midX - goalWidth * 0.8,
                              y: field.maxY - playerRadius * 1.5,
                              width: goalWidth * 1.6,
                              height: size.height)
        if goalZone.contains(point) { return .goal }

        // A teammate: near where he stands now, or where his run ends.
        let candidates = attackers.indices
            .filter { $0 != from }
            .map { index -> (Int, CGFloat) in
                let now = toScene(attackers[index]).distance(to: point)
                let later = finalPosition(of: index).distance(to: point)
                return (index, min(now, later))
            }
            .filter { $0.1 <= snapRadius }
        if let best = candidates.min(by: { $0.1 < $1.1 }) {
            return .teammate(best.0)
        }
        return nil
    }

    /// Where an arrow should end for a given target.
    private func arrowTip(for snap: SnapTarget, from start: CGPoint) -> CGPoint {
        switch snap {
        case .teammate(let other):
            let center = finalPosition(of: other)
            let length = start.distance(to: center)
            guard length > 0 else { return center }
            let pull = (playerRadius + 4) / length
            return CGPoint(x: center.x + (start.x - center.x) * pull,
                           y: center.y + (start.y - center.y) * pull)
        case .goal:
            let x = livePoints.last?.x ?? field.midX
            let half = goalWidth / 2 * 0.85
            return CGPoint(x: min(max(x, field.midX - half), field.midX + half),
                           y: field.maxY + 6)
        }
    }

    func pathLength(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    /// Keeps points at least a few steps apart, for a cleaner curve.
    private func thinned(_ points: [CGPoint]) -> [CGPoint] {
        guard var last = points.first else { return [] }
        var result = [last]
        for point in points.dropFirst() where point.distance(to: last) >= playerRadius {
            result.append(point)
            last = point
        }
        if let end = points.last, result.last != end {
            if result.count > 1, result[result.count - 1].distance(to: end) < playerRadius / 2 {
                result[result.count - 1] = end
            } else {
                result.append(end)
            }
        }
        return result
    }

    /// A smooth curve through the points (Catmull-Rom spline).
    static func smoothPath(through points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            points.dropFirst().forEach { path.addLine(to: $0) }
            return path
        }
        for i in 0..<(points.count - 1) {
            let p0 = points[max(i - 1, 0)]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = points[min(i + 2, points.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat {
        hypot(other.x - x, other.y - y)
    }
}
