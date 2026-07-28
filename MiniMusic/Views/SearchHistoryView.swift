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
    @State private var copyNotice: String?
    @State private var copyNoticeTask: Task<Void, Never>?

    /// Copies one recorded search as JSON. History keeps a summary rather than
    /// the result objects — MusicKit items aren't serializable — so this carries
    /// the query, how it was read and routed, the timings, the per-category
    /// counts and the top result labels, but not the full result list. That
    /// only exists while the search is on screen (the results view's `{ }`).
    private func copy(_ entry: SearchHistoryEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.json, forType: .string)

        copyNoticeTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { copyNotice = "Copied JSON" }
        copyNoticeTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) { copyNotice = nil }
        }
    }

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

            if let copyNotice {
                Text(copyNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }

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
                        HistoryEntryRow(
                            entry: entry,
                            onCopy: { copy(entry) },
                            onDelete: {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    history.remove(entry)
                                }
                            }
                        )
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

/// A history entry: tap to re-run it, or dismiss it with the x that appears on
/// hover. The x sits outside the navigation link so a click on it can't also
/// count as choosing the row.
private struct HistoryEntryRow: View {
    let entry: SearchHistoryEntry
    let onCopy: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 0) {
            NavigationLink(value: NavigationDestination.searchQuery(entry.query)) {
                HistoryRow(entry: entry, isHighlighted: isHovering)
            }
            .buttonStyle(.plain)

            Button(action: onDelete) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Hidden until hover so the list stays quiet, but it holds its place
            // in the layout either way — a control that appears on hover must
            // not reflow the row it appears in.
            .opacity(isHovering ? 1 : 0)
            .help("Remove this search from history")
            .accessibilityLabel("Remove \(entry.query) from history")
        }
        .padding(.trailing, 6)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Copy Results as JSON", systemImage: "curlybraces") { onCopy() }
            Divider()
            Button("Remove from History", systemImage: "xmark", role: .destructive) {
                onDelete()
            }
        }
    }
}

private struct HistoryRow: View {
    let entry: SearchHistoryEntry
    var isHighlighted = false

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
        .background(isHighlighted ? Color.accentColor.opacity(0.12) : .clear)
        .clipShape(.rect(cornerRadius: 4))
        .contentShape(Rectangle())
        // The stored results are the clearest answer to "what did this search
        // actually return", but they're too long for a 320pt row.
        .help(hoverText)
        .accessibilityLabel("\(entry.query), \(summaryLine)")
    }

    private var hoverText: String {
        let labels = entry.topLabels()
        return labels.isEmpty ? entry.query : labels.joined(separator: "\n")
    }

    private var summaryLine: String {
        let results = entry.resultCount == 1 ? "1 result" : "\(entry.resultCount) results"
        let when = entry.date.formatted(.relative(presentation: .numeric))
        return "\(results) · \(when)"
    }

    /// "model 0.42s · network 0.78s · app 0.05s". The model leg is dropped when
    /// the on-device model didn't run — a zero there is "unavailable", not
    /// "instant". Entries recorded before network and processing were told
    /// apart have no `network`, so they show what they know.
    private var phaseLine: String? {
        guard let timings = entry.timings else { return nil }
        var parts: [String] = []
        if timings.model > 0 {
            parts.append("model \(Self.format(timings.model))")
        }
        if let network = timings.network {
            parts.append("network \(Self.format(network))")
        }
        if let processing = timings.processing {
            parts.append("app \(Self.format(processing))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func format(_ seconds: TimeInterval) -> String {
        seconds < 10
            ? String(format: "%.2fs", seconds)
            : String(format: "%.1fs", seconds)
    }
}
