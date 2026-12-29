import SwiftUI
import Vortex

/// What goes off on a page of the year review.
enum YearReviewCelebration: Equatable {
    case fireworks(rockets: Int)
    case confetti
    /// Confetti made of emoji.
    case icons([String])

    private static let rocketInterval: TimeInterval = 0.5
    private static let rocketFlight: TimeInterval = 1

    /// Seconds from the start to each bang, which is also when its haptic plays.
    var bangs: [TimeInterval] {
        switch self {
        case .fireworks(let rockets): (1...rockets).map { Self.rocketInterval * Double($0) + Self.rocketFlight }
        case .confetti, .icons: [0.5]
        }
    }

    /// Fireworks light the sky behind the page's text; confetti falls in front of it.
    var isBehindContent: Bool {
        if case .fireworks = self { true } else { false }
    }

    /// The last pieces are gone by then.
    var length: TimeInterval {
        switch self {
        case .fireworks: (bangs.last ?? 0) + 1.5
        case .confetti, .icons: 5
        }
    }

    /// Vortex's own preset, limited to this celebration.
    @MainActor func makeSystem(in environment: EnvironmentValues) -> VortexSystem {
        switch self {
        case .fireworks(let rockets):
            let system = VortexSystem.fireworks.makeUniqueCopy()
            system.birthRate = 1 / Self.rocketInterval
            system.lifespan = Self.rocketFlight
            system.emissionLimit = rockets
            // On a tall phone screen the preset's rockets bang low and off to the sides.
            system.speed = 1.9
            system.speedVariation = 0.5
            system.angleRange = .degrees(28)
            // The preset pauses for a frame every second, which could swallow a rocket and leave its haptic alone.
            system.emissionDuration = length
            return system
        case .confetti:
            let system = VortexSystem.confetti.makeUniqueCopy()
            system.position = [0.5, 0.3]
            return system
        case .icons(let icons):
            // White keeps the emoji's own colors.
            let system = VortexSystem.confetti(colors: [.white], in: environment)
            system.tags = icons
            system.position = [0.5, 0.3]
            system.burstCount = 36
            return system
        }
    }
}

/// Plays a celebration once, each bang with a haptic. Purely decorative: it takes no touches and VoiceOver skips it.
struct YearReviewCelebrationView: View {
    let celebration: YearReviewCelebration
    @State private var system: VortexSystem?
    @Environment(\.self) private var environment
    @Environment(\.haptics) private var haptics

    var body: some View {
        VortexViewReader { proxy in
            ZStack {
                if let system {
                    VortexView(system) { symbols }
                }
            }
            .task { await play(proxy) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var symbols: some View {
        switch celebration {
        case .fireworks:
            Circle().fill(.white).frame(width: 32).blur(radius: 5).blendMode(.plusLighter).tag("circle")
        case .confetti:
            Rectangle().fill(.white).frame(width: 16, height: 16).tag("square")
            Circle().fill(.white).frame(width: 16).tag("circle")
        case .icons(let icons):
            ForEach(icons, id: \.self) { icon in
                // A composite icon flies as its last part, which is the gift itself.
                Text(verbatim: GiftEmoji.parts(of: icon).last ?? icon).font(.system(size: 60)).tag(icon)
            }
        }
    }

    private func play(_ proxy: VortexProxy) async {
        let system = celebration.makeSystem(in: environment)
        let start = Date()
        self.system = system
        func age() -> TimeInterval { Date().timeIntervalSince(start) }
        do {
            for bang in celebration.bangs {
                try await Task.sleep(for: .seconds(max(0, bang - age())))
                if system.birthRate == 0 { proxy.burst() }
                // After a stay in the background the bang is long over.
                if age() - bang < 0.1 { haptics.play(.burst) }
            }
            try await Task.sleep(for: .seconds(max(0, celebration.length - age())))
            self.system = nil
        } catch {
            // The page was turned, the celebration stopped or the story closed.
        }
    }
}
