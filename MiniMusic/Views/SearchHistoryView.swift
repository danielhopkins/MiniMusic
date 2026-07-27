import SwiftUI

/// Log of previously executed searches, newest first: what was asked, what came
/// back, and how long each phase took. Selecting an entry re-runs it.
struct SearchHistoryView: View {
    @Environment(SearchHistoryStore.self) private var history
    @Environment(\.dismiss) private var dismiss

    /// Clearing is destructive and unrecoverable, so the button arms itself
    /// first rather than opening a dialog — a modal sheet over a borderless
    /// panel that hides on resign-key is a bad fit.
    @State private var isConfirmingClear = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .frame(height: PanelMetrics.maxHeight)
        .reportsPanelHeight()
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .automatic)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 6) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(.plain)

            Text("Recent Searches")
                .font(.headline)

            Spacer()

            if !history.entries.isEmpty {
                Button(isConfirmingClear ? "Clear All?" : "Clear") {
                    if isConfirmingClear {
                        history.clear()
                        isConfirmingClear = false
                    } else {
                        isConfirmingClear = true
                    }
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(isConfirmingClear ? Color.red : Color.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .animation(.easeInOut(duration: 0.15), value: isConfirmingClear)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if history.entries.isEmpty {
            Spacer()
            Text("No searches yet.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(history.entries) { entry in
                        NavigationLink(value: NavigationDestination.searchQuery(entry.query)) {
                            HistoryRow(entry: entry)
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 12)
                    }
                }
                .padding(.vertical, 4)
            }
            // A tap anywhere in the list is a navigation, so disarm the clear
            // button the moment attention moves elsewhere.
            .onScrollPhaseChange { _, _ in isConfirmingClear = false }
        }
    }
}

// MARK: - Row

private struct HistoryRow: View {
    let entry: SearchHistoryEntry

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(entry.query)
                    .font(.body)
                    .lineLimit(1)

                if entry.usedIntelligence {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Refined by Apple Intelligence")
                }

                Spacer(minLength: 6)

                if let timings = entry.timings {
                    Text(Self.format(timings.total))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            Text(summaryLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if let phases = phaseLine {
                Text(phases)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isHovering ? Color.accentColor.opacity(0.12) : .clear)
        .clipShape(.rect(cornerRadius: 4))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        // The stored top results are the clearest answer to "what did this
        // search actually return", but they're too long for a 320pt row.
        .help(entry.topResults.isEmpty ? entry.query : entry.topResults.joined(separator: "\n"))
        .accessibilityLabel("\(entry.query), \(summaryLine)")
    }

    private var summaryLine: String {
        let results = entry.resultCount == 1 ? "1 result" : "\(entry.resultCount) results"
        let when = entry.date.formatted(.relative(presentation: .numeric))
        return "\(results) · \(when)"
    }

    /// "parse 0.42s · fetch 0.78s". The parse leg is dropped when the on-device
    /// model didn't run — a zero there is "unavailable", not "instant".
    private var phaseLine: String? {
        guard let timings = entry.timings else { return nil }
        var parts: [String] = []
        if timings.intent > 0 {
            parts.append("parse \(Self.format(timings.intent))")
        }
        parts.append("fetch \(Self.format(timings.search))")
        return parts.joined(separator: " · ")
    }

    private static func format(_ seconds: TimeInterval) -> String {
        seconds < 10
            ? String(format: "%.2fs", seconds)
            : String(format: "%.1fs", seconds)
    }
}
