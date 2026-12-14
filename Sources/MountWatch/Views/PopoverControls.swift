import Foundation
import SwiftUI

struct HoverIconButtonStyle: ButtonStyle {
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 24, height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (isHovered ? 0.08 : 0)))
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

struct AccordionRowButton<Trailing: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    var onToggle: ((Bool) -> Void)? = nil
    @ViewBuilder let trailing: () -> Trailing

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String,
        isExpanded: Binding<Bool>,
        onToggle: ((Bool) -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self._isExpanded = isExpanded
        self.onToggle = onToggle
        self.trailing = trailing
    }

    var body: some View {
        Button {
            let next = !isExpanded
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                isExpanded = next
            }
            onToggle?(next)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 12)

                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer()

                trailing()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.05 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

enum PopoverDateFormatting {
    static func relative(_ date: Date, relativeTo now: Date = Date()) -> String {
        let delta = abs(now.timeIntervalSince(date))
        if delta < 5 {
            return "Just now"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
