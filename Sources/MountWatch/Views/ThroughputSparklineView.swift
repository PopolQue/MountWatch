import MountWatchCore
import SwiftUI

struct ThroughputSparklineView: View {
    let samples: [ThroughputSample]
    let tint: Color

    var body: some View {
        let peak = max(samples.map(\.totalBytesPerSecond).max() ?? 0, 1_000_000)

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("60s Throughput")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Peak \(MountWatchFormatters.formatSpeed(peak))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Canvas { context, size in
                guard samples.count >= 2, size.width > 4, size.height > 4 else { return }

                let values = samples.map(\.totalBytesPerSecond)
                let maxVal = max(values.max() ?? 1, 1_000_000)
                let stepX = size.width / CGFloat(max(values.count - 1, 1))

                var linePath = Path()
                var fillPath = Path()

                for (index, value) in values.enumerated() {
                    let x = CGFloat(index) * stepX
                    let normalized = min(max(value / maxVal, 0), 1)
                    let y = size.height - CGFloat(normalized) * (size.height - 4) - 2
                    let point = CGPoint(x: x, y: y)

                    if index == 0 {
                        linePath.move(to: point)
                        fillPath.move(to: CGPoint(x: x, y: size.height))
                        fillPath.addLine(to: point)
                    } else {
                        linePath.addLine(to: point)
                        fillPath.addLine(to: point)
                    }

                    if index == values.count - 1 {
                        fillPath.addLine(to: CGPoint(x: x, y: size.height))
                        fillPath.closeSubpath()
                    }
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
            }
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.quaternary.opacity(0.4))
            )
        }
    }
}
