import AppKit

/// Single-key reading controls that work anywhere in the window except while typing in a field:
/// Space play/pause, ←/→ 15 s, ↑/↓ paragraph, Return listen here, Esc close preview or leave focus,
/// F focus mode, B back to narrator.
@MainActor
final class KeyMonitor {
    private var token: Any?

    func install(model: AppModel, ui: ReaderUI) {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak model, weak ui] e in
            let handled = MainActor.assumeIsolated {
                guard let model, let ui else { return false }
                return Self.handle(e, model: model, ui: ui)
            }
            return handled ? nil : e
        }
    }

    private static func handle(_ e: NSEvent, model: AppModel, ui: ReaderUI) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .control])
        guard mods.isEmpty else { return false }
        // Leave typing, sheets and menus alone.
        if let r = NSApp.keyWindow?.firstResponder as? NSText, r.isEditable { return false }
        if NSApp.keyWindow?.sheetParent != nil || ui.searching || ui.summary != nil { return false }
        // Home and the library have their own keys (Return keeps reading).
        if ui.showingHome || ui.showingLibrary || NSApp.keyWindow?.attachedSheet != nil { return false }
        guard let s = model.session, !s.isLoading else { return false }
        ui.pokeIfNeeded()
        switch e.keyCode {
        case 49: // space
            guard s.book.hasAudio else { return false }
            s.send(.togglePlay); return true
        case 123: guard s.book.hasAudio else { return false }; s.skip(-15); return true // ←
        case 124: guard s.book.hasAudio else { return false }; s.skip(15); return true  // →
        case 125: ui.stepParagraph(1); return true   // ↓
        case 126: ui.stepParagraph(-1); return true  // ↑
        case 36, 76: // return
            guard s.state.preview != nil, s.book.hasAudio else { return false }
            s.listenHere(); return true
        case 53: // esc
            if s.state.preview != nil { s.send(.dismissPreview); return true }
            if ui.focusMode { ui.setFocus(false); return true }
            return false
        default: break
        }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "f": ui.toggleFocus(); return true
        case "b": if s.state.mode == .both { s.send(.returnToNarration) }; return true
        default: return false
        }
    }
}

extension ReaderUI {
    /// Keys don't show the controls; they keep the pointer hidden while reading.
    func pokeIfNeeded() { if focusMode { NSCursor.setHiddenUntilMouseMoves(true) } }
}
