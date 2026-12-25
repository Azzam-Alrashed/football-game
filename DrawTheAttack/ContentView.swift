import SpriteKit
import SwiftUI

/// The main screen: the pitch edge to edge, with buttons at the bottom
/// and the result in the middle once a play is over.
struct ContentView: View {

    private enum Phase {
        case drawing   // you draw the plan
        case playing   // the plan runs
        case finished  // everything stopped
    }

    @State private var scene = PitchScene()
    @State private var phase = Phase.drawing
    @State private var result: PlayResult?
    @State private var scenarioIndex = 0

    private var isLastScenario: Bool { scenarioIndex == Scenario.all.count - 1 }

    var body: some View {
        GeometryReader { geo in
            SpriteView(scene: scene)
                .ignoresSafeArea()
                .onAppear { scene.safeInsets = geo.safeAreaInsets }
                .onChange(of: geo.safeAreaInsets) { _, insets in
                    scene.safeInsets = insets
                }
        }
        .overlay {
            if phase == .finished, let result {
                ResultCard(result: result)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 12) {
                switch phase {
                case .drawing:
                    Button {
                        scene.clearPlan()
                    } label: {
                        Label("مسح الكل", systemImage: "trash")
                    }
                    .buttonStyle(.glass)

                    Button(action: play) {
                        Label("العب", systemImage: "play.fill")
                    }
                    .buttonStyle(.glassProminent)

                case .playing:
                    replayButton
                        .buttonStyle(.glassProminent)

                case .finished:
                    if result == .goal {
                        replayButton
                            .buttonStyle(.glass)

                        Button(action: goToNextScenario) {
                            if isLastScenario {
                                Label("من البداية", systemImage: "arrow.counterclockwise.circle")
                            } else {
                                Label("التالي", systemImage: "arrow.left")
                            }
                        }
                        .buttonStyle(.glassProminent)
                    } else {
                        replayButton
                            .buttonStyle(.glassProminent)
                    }
                }
            }
            .font(.headline)
            .padding(.bottom, 4)
        }
        .statusBarHidden(true)
    }

    /// «أعد»: everyone back to their spots; the drawn lines stay.
    private var replayButton: some View {
        Button {
            scene.reset()
            result = nil
            phase = .drawing
        } label: {
            Label("أعد", systemImage: "arrow.counterclockwise")
        }
    }

    private func play() {
        phase = .playing
        scene.play { outcome in
            withAnimation(.spring(duration: 0.4, bounce: 0.4)) {
                result = outcome
                phase = .finished
            }
        }
    }

    /// After a goal: on to the next scenario, or back to the first after the last one.
    private func goToNextScenario() {
        scenarioIndex = isLastScenario ? 0 : scenarioIndex + 1
        scene.scenario = Scenario.all[scenarioIndex]
        result = nil
        phase = .drawing
    }
}

/// The big message in the middle of the pitch after a play.
private struct ResultCard: View {
    let result: PlayResult

    var body: some View {
        VStack(spacing: 6) {
            Text(result.title)
                .font(.system(size: result == .goal ? 56 : 34, weight: .heavy, design: .rounded))
            Text(result.hint)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
        .glassEffect(in: .rect(cornerRadius: 28))
        .padding(.horizontal, 32)
    }
}

#Preview {
    ContentView()
}
