import SwiftUI

/// One run of fireworks: when and where each goes off, and what rains down with them.
struct YearReviewShow: Equatable {
    struct Burst: Equatable {
        /// Seconds from the start of the show to the bang.
        let time: TimeInterval
        /// Where it goes off, as a fraction of the screen.
        let position: UnitPoint
        let color: Color
        let sparks: Int
    }

    let bursts: [Burst]
    let rain: Rain

    enum Rain: Equatable {
        case none
        case yearGifts
        case monthGifts
        case hearts
    }

    /// Sparks fade for this long after a bang.
    static let sparkLife: TimeInterval = 1.5
    static let rainLength: TimeInterval = 5

    var length: TimeInterval {
        max((bursts.map(\.time).max() ?? 0) + Self.sparkLife, rain == .none ? 0 : Self.rainLength)
    }

    private static let gold = Color(hex: 0xFFD54A)
    private static let pink = Color(hex: 0xFF6FA5)
    private static let mint = Color(hex: 0x7CF5C4)
    private static let sky = Color(hex: 0x7CC8FF)

    /// The gift bursts open in the middle, then the sky answers.
    static let opening = YearReviewShow(
        bursts: [
            Burst(time: 0, position: UnitPoint(x: 0.5, y: 0.45), color: gold, sparks: 56),
            Burst(time: 0.45, position: UnitPoint(x: 0.2, y: 0.25), color: pink, sparks: 36),
            Burst(time: 0.75, position: UnitPoint(x: 0.8, y: 0.2), color: mint, sparks: 36),
            Burst(time: 1.15, position: UnitPoint(x: 0.5, y: 0.15), color: sky, sparks: 44)
        ], rain: .none)

    static let winner = YearReviewShow(
        bursts: [
            Burst(time: 0.5, position: UnitPoint(x: 0.22, y: 0.22), color: gold, sparks: 36),
            Burst(time: 0.8, position: UnitPoint(x: 0.78, y: 0.18), color: sky, sparks: 36),
            Burst(time: 1.2, position: UnitPoint(x: 0.5, y: 0.12), color: mint, sparks: 44)
        ], rain: .none)

    static let exchange = YearReviewShow(
        bursts: [
            Burst(time: 0.5, position: UnitPoint(x: 0.25, y: 0.2), color: mint, sparks: 36),
            Burst(time: 0.85, position: UnitPoint(x: 0.75, y: 0.2), color: gold, sparks: 36)
        ], rain: .none)

    static let hearts = YearReviewShow(
        bursts: [Burst(time: 0.5, position: UnitPoint(x: 0.5, y: 0.2), color: pink, sparks: 48)], rain: .hearts)

    static let month = YearReviewShow(
        bursts: [Burst(time: 0.5, position: UnitPoint(x: 0.5, y: 0.15), color: gold, sparks: 48)], rain: .monthGifts)

    static let finale = YearReviewShow(
        bursts: [
            Burst(time: 0.5, position: UnitPoint(x: 0.2, y: 0.2), color: gold, sparks: 40),
            Burst(time: 0.8, position: UnitPoint(x: 0.8, y: 0.25), color: pink, sparks: 40),
            Burst(time: 1.15, position: UnitPoint(x: 0.5, y: 0.12), color: mint, sparks: 48),
            Burst(time: 1.6, position: UnitPoint(x: 0.15, y: 0.4), color: sky, sparks: 36),
            Burst(time: 1.8, position: UnitPoint(x: 0.85, y: 0.42), color: gold, sparks: 36),
            Burst(time: 2.3, position: UnitPoint(x: 0.5, y: 0.25), color: pink, sparks: 60)
        ], rain: .yearGifts)
}

/// Draws a show that began at `start`. Purely decorative: it takes no touches and VoiceOver skips it.
struct YearReviewFireworks: View {
    let show: YearReviewShow
    let start: Date
    /// The gift icons, or hearts, that rain down; none for a show without rain.
    let rain: [String]

    private static let rocketFlight: TimeInterval = 0.4
    private static let drops = 26

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = timeline.date.timeIntervalSince(start)
            Canvas { context, size in
                for burst in show.bursts { draw(burst, at: time, in: &context, size: size) }
                if !emoji.isEmpty { drawRain(at: time, in: &context, size: size) }
            } symbols: {
                ForEach(Array(emoji.enumerated()), id: \.offset) { index, icon in
                    Text(verbatim: icon).font(.system(size: 30)).tag(index)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A composite icon rains as its last part, which is the gift itself.
    private var emoji: [String] { rain.compactMap { GiftEmoji.parts(of: $0).last } }

    private func draw(
        _ burst: YearReviewShow.Burst, at time: TimeInterval, in context: inout GraphicsContext, size: CGSize
    ) {
        let center = CGPoint(x: size.width * burst.position.x, y: size.height * burst.position.y)
        let age = time - burst.time
        if age < 0 {
            // The rocket climbs from the bottom edge; a bang at the very start has none.
            guard burst.time >= Self.rocketFlight, age > -Self.rocketFlight else { return }
            let climbed = 1 + age / Self.rocketFlight
            let y = size.height + (center.y - size.height) * climbed
            let trail = CGRect(x: center.x - 1.5, y: y, width: 3, height: 26)
            context.fill(Path(roundedRect: trail, cornerRadius: 1.5), with: .color(burst.color.opacity(0.8)))
            return
        }
        guard age < YearReviewShow.sparkLife else { return }
        let life = age / YearReviewShow.sparkLife
        let reach = min(size.width, size.height) * 0.48
        for spark in 0..<burst.sparks {
            let angle = 2 * Double.pi * (Double(spark) + Self.noise(spark, 1)) / Double(burst.sparks)
            let distance = reach * (0.45 + 0.55 * Self.noise(spark, 2))
            // Each spark drags a tail to where it was a moment ago, long while it is fast.
            func point(at age: TimeInterval) -> CGPoint {
                let travelled = distance * (1 - exp(-3.2 * age))
                return CGPoint(
                    x: center.x + cos(angle) * travelled, y: center.y + sin(angle) * travelled + 70 * age * age)
            }
            var path = Path()
            path.move(to: point(at: max(0, age - 0.09)))
            path.addLine(to: point(at: age))
            let width = (4 + 4 * Self.noise(spark, 3)) * (1 - 0.6 * life)
            let color = (spark.isMultiple(of: 4) ? Color.white : burst.color).opacity(1 - life * life)
            context.stroke(
                path, with: .color(color.opacity(0.3)), style: StrokeStyle(lineWidth: width * 2.6, lineCap: .round))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
    }

    private func drawRain(at time: TimeInterval, in context: inout GraphicsContext, size: CGSize) {
        for drop in 0..<Self.drops {
            let fall = 1.8 + Self.noise(drop, 6)
            let progress = (time - 0.2 - 2 * Self.noise(drop, 4)) / fall
            guard (0...1).contains(progress), let icon = context.resolveSymbol(id: drop % emoji.count) else { continue }
            var layer = context
            layer.translateBy(
                x: size.width * Self.noise(drop, 5) + 14 * sin(progress * 7 + Double(drop)),
                y: -40 + (size.height + 80) * progress)
            layer.rotate(by: .degrees(50 * sin(progress * 5 + Double(drop))))
            layer.draw(icon, at: .zero)
        }
    }

    /// A fixed pseudo-random number from 0 to 1, so every frame puts the same spark in the same place.
    private static func noise(_ index: Int, _ salt: Int) -> Double {
        let value = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43_758.5453
        return value - value.rounded(.down)
    }
}
