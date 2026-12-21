import AppKit
import UniformTypeIdentifiers

/// Reading › Export Activity (CSV)…
@MainActor
enum ActivityExporter {
    static func run(_ store: ActivityStore) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Calliope Activity \(Streaks.key(.now, calendar: ActivityView.calendar)).csv"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(store.csv().utf8).write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
