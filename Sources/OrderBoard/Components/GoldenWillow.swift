import SwiftUI

struct GoldenWillow: View {
    let start: Date
    static let duration = 2.2
    nonisolated private static let flight = 0.72

    // Keep the same trajectories across frames, including the falling embers.
    private struct Spark {
        let angle: Double
        let distance = Double.random(in: 0.05...1).squareRoot()
        let speed = Double.random(in: 4...5.3)
        let gravity = Double.random(in: 0.8...1.5)
        let lifetime = Double.random(in: 0.68...1)
        let size = Double.random(in: 1.1...2.35)
        let color = Color(hue: .random(in: 0.065...0.135), saturation: 0.94, brightness: 1)
    }

    private static let sparks = (0..<132).map { Spark(angle: Double($0) * 2 * .pi / 132) }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let elapsed = timeline.date.timeIntervalSince(start)
                guard elapsed >= 0, elapsed < Self.duration else { return }
                let radius = min(size.width * 0.48, size.height * 0.33, 180)
                let center = CGPoint(x: size.width / 2, y: max(radius + 18, size.height * 0.31))
                let gold = Color(red: 1, green: 0.57, blue: 0.02)

                func dot(_ p: CGPoint, _ r: Double, _ color: Color, _ alpha: Double) {
                    let rect = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
                    context.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
                }

                func glow(_ p: CGPoint, radius: Double, opacity: Double) {
                    let gradient = Gradient(colors: [gold.opacity(opacity), gold.opacity(0)])
                    context.fill(Path(CGRect(origin: .zero, size: size)),
                                 with: .radialGradient(gradient, center: p, startRadius: 0, endRadius: radius))
                }

                func rocket(_ time: Double) -> CGPoint {
                    let p = time / Self.flight
                    let rise = p * (1.64 - 0.64 * p)
                    return CGPoint(x: center.x + 3 * sin(7 * p) * (1-p),
                                   y: size.height - (size.height - center.y) * rise)
                }

                let age = elapsed - Self.flight
                if age < 0.34 {
                    for (i, spark) in Self.sparks.enumerated() {
                        let f = Double(i) / Double(Self.sparks.count)
                        let time = elapsed - f * 0.34
                        guard time >= 0, time <= Self.flight else { continue }
                        let p = rocket(time)
                        dot(p, 2.8 - 2 * f, gold, 1-f)
                        let ember = CGPoint(x: p.x + 12 * f * sin(Double(i)*17), y: p.y + 21 * f * spark.distance)
                        dot(ember, spark.size, spark.color, 1-f)
                    }
                }
                if age < 0 {
                    let head = rocket(elapsed)
                    glow(head, radius: 21, opacity: 0.9)
                    dot(head, 5, gold, 1)
                    dot(head, 2.7, .white, 1)
                    return
                }

                if age < 0.18 { glow(center, radius: 54, opacity: 0.9 - 5 * age) }
                let progress = age / (Self.duration - Self.flight)
                for (i, spark) in Self.sparks.enumerated() where progress < spark.lifetime {
                    let fade = min(1, (spark.lifetime - progress) * 4)
                    let dx = radius * spark.distance * cos(spark.angle)
                    let dy = radius * spark.distance * sin(spark.angle)
                    func point(_ t: Double) -> CGPoint {
                        let expansion = 1 - exp(-spark.speed * t)
                        return CGPoint(x: center.x + dx * expansion,
                                       y: center.y + dy * expansion + radius * spark.gravity * t * t)
                    }
                    let head = point(progress)
                    var tail = Path()
                    tail.move(to: head)
                    for j in 1...8 {
                        let p = point(max(0, progress - Double(j) * 0.0225))
                        tail.addLine(to: p)
                        if j.isMultiple(of: 3) { dot(p, 1.2, spark.color, fade * 0.75) }
                    }
                    let end = tail.currentPoint ?? head
                    let gradient = Gradient(colors: [spark.color.opacity(fade), spark.color.opacity(0)])
                    context.stroke(tail, with: .linearGradient(gradient, startPoint: head, endPoint: end),
                                   lineWidth: spark.size)
                    let twinkle = 0.72 + 0.28 * sin(Double(i)*67 + age * 24)
                    dot(head, spark.size + 1.6, spark.color, fade * 0.15)
                    dot(head, spark.size, spark.color, fade * twinkle)
                }
            }
        }
        .clipped()
    }
}
