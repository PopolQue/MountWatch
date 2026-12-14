import MountWatchCore
import SwiftUI

struct SystemLogDrawerView: View {
    let entries: [SystemLogEntry]
    let isLoading: Bool
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent disk & kernel logs")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                }
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .help("Reload logs")
            }

            if entries.isEmpty {
                Text(isLoading ? "Reading macOS unified log…" : "No recent diskarbitrationd or kernel storage events found.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(entries) { entry in
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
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
                        }
                    }
                }
                .frame(maxHeight: 130)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary.opacity(0.32))
        )
    }
}
