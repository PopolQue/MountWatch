import MountWatchCore
import SwiftUI

struct SystemLogDrawerView: View {
    let entries: [SystemLogEntry]
    let isLoading: Bool
    let copiedFeedback: Bool
    let onCopy: () -> Void
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(L10n.text("Recent disk & kernel logs"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                }
                if !entries.isEmpty {
                    Button(action: onCopy) {
                        Label(
                            copiedFeedback ? L10n.text("Copied") : L10n.text("Copy"),
                            systemImage: copiedFeedback ? "checkmark" : "doc.on.doc"
                        )
                        .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.text("Copy logs to clipboard"))
                }
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .help(L10n.text("Reload logs"))
            }

            if entries.isEmpty {
                Text(isLoading ? L10n.text("Reading macOS unified log…") : L10n.text("No recent diskarbitrationd or kernel storage events found."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(entry.level == "E" ? "ERR" : "LOG")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(entry.level == "E" ? .red : .secondary)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(
                                            Capsule().fill(entry.level == "E" ? Color.red.opacity(0.14) : Color.secondary.opacity(0.14))
                                        )

                                    Text(entry.timestamp)
                                        .foregroundStyle(.tertiary)
                                    Text(entry.process)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(entry.level == "E" ? .red : .secondary)
                                }
                                .font(.caption2.monospacedDigit())

                                Text(entry.message)
                                    .font(.caption2)
                                    .foregroundStyle(entry.level == "E" ? .red : .primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 2)

                            if index < entries.count - 1 {
                                Divider().opacity(0.45)
                            }
                        }
                    }
                }
                .frame(maxHeight: 132)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary.opacity(0.32))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }
}
