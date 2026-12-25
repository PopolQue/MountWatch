import MountWatchCore
import SwiftUI

struct ThroughputSparklineView: View {
    let samples: [ThroughputSample]
    let tint: Color

    var body: some View {
        let actualPeak = samples.map(\.totalBytesPerSecond).max() ?? 0
        let scaleMax = max(actualPeak, 1_000_000)

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L10n.text("60s Throughput"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(L10n.text("Peak \(MountWatchFormatters.formatSpeed(actualPeak))"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ZStack {
                if samples.count < 2 {
                    Text(L10n.text("Collecting throughput samples…"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    Canvas { context, size in
                        guard size.width > 8, size.height > 8 else { return }

                        // Subtle horizontal midpoint guide
                        var guidePath = Path()
                        guidePath.move(to: CGPoint(x: 0, y: size.height * 0.5))
                        guidePath.addLine(to: CGPoint(x: size.width, y: size.height * 0.5))
                        context.stroke(
                            guidePath,
                            with: .color(Color.primary.opacity(0.08)),
                            style: StrokeStyle(lineWidth: 0.75, dash: [3, 3])
                        )

                        let values = samples.map(\.totalBytesPerSecond)
                        let stepX = (size.width - 4) / CGFloat(max(values.count - 1, 1))
                        let points: [CGPoint] = values.enumerated().map { index, value in
                            let x = CGFloat(index) * stepX + 2
                            let normalized = min(max(value / scaleMax, 0), 1)
                            let y = size.height - CGFloat(normalized) * (size.height - 8) - 4
                            return CGPoint(x: x, y: y)
                        }

                        var linePath = Path()
                        linePath.move(to: points[0])
                        for i in 1..<points.count {
                            let prev = points[i - 1]
                            let curr = points[i]
                            let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                            linePath.addQuadCurve(to: mid, control: prev)
                        }
                        if let last = points.last {
                            linePath.addLine(to: last)
                        }

                        var fillPath = linePath
                        if let last = points.last, let first = points.first {
                            fillPath.addLine(to: CGPoint(x: last.x, y: size.height))
                            fillPath.addLine(to: CGPoint(x: first.x, y: size.height))
                            fillPath.closeSubpath()
                        }

                        context.fill(
                            fillPath,
                            with: .linearGradient(
                                Gradient(colors: [tint.opacity(0.24), tint.opacity(0.02)]),
                                startPoint: CGPoint(x: 0, y: 0),
                                endPoint: CGPoint(x: 0, y: size.height)
                            )
                        )
                        context.stroke(
                            linePath,
                            with: .color(tint),
                            style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                        )

                        // Live tip dot
                        if let tip = points.last {
                            let halo = CGRect(x: tip.x - 4.5, y: tip.y - 4.5, width: 9, height: 9)
                            let dot = CGRect(x: tip.x - 2, y: tip.y - 2, width: 4, height: 4)
                            context.fill(Path(ellipseIn: halo), with: .color(tint.opacity(0.25)))
                            context.fill(Path(ellipseIn: dot), with: .color(tint))
                        }
                    }
                }
            }
            .frame(height: 38)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.quaternary.opacity(0.38))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
            )
        }
    }
}
