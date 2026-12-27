import AppKit

/// Single-key reading controls that work anywhere in the window except while typing in a field:
/// Space play/pause, ←/→ 15 s, ↑/↓ paragraph, Return listen here, Esc close preview, B back to narrator.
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
        // ⌘Z in the book, right after a jump from Contents or search: back to where you were.
        if mods == .command, e.charactersIgnoringModifiers == "z", !ui.showingPage,
           !((NSApp.keyWindow?.firstResponder as? NSText)?.isEditable ?? false),
           let s = model.session, s.backPlace != nil || model.placeBeforeSync[s.book.id] != nil {
            // Once, right after a jump or a quiet move to the other device's place.
            if s.backPlace != nil { s.goBack() } else { model.backToBeforeSync(s.book.id) }
            return true
        }
        guard mods.isEmpty else { return false }
        // Leave typing, sheets and menus alone.
        if let r = NSApp.keyWindow?.firstResponder as? NSText, r.isEditable { return false }
        if NSApp.keyWindow?.sheetParent != nil || ui.searching { return false }
        // Home and the library have their own keys (Return keeps reading).
        if ui.showingHome || ui.showingPage || NSApp.keyWindow?.attachedSheet != nil { return false }
        guard let s = model.session, !s.isLoading else { return false }
        switch e.keyCode {
        case 49: // space: a page in Read; play/pause in Listen
            if s.state.mode == .read || !s.book.hasAudio {
                ReaderChrome.shared.userScrolled()
                ui.page(e.modifierFlags.contains(.shift) ? -1 : 1); return true
            }
            s.send(.togglePlay); return true
        case 121: ui.page(1); return true    // page down (fn-↓)
        case 116: ui.page(-1); return true   // page up (fn-↑)
        case 123: guard s.book.hasAudio else { return false }; s.skip(-15); return true // ←
        case 124: guard s.book.hasAudio else { return false }; s.skip(15); return true  // →
        case 125: ui.stepParagraph(1); return true   // ↓
        case 126: ui.stepParagraph(-1); return true  // ↑
        case 36, 76: // return
            guard s.state.preview != nil, s.book.hasAudio else { return false }
            s.listenHere(); return true
        case 53: // esc
            if s.state.preview != nil { s.send(.dismissPreview); return true }
            if ReaderChrome.shared.revealed { ReaderChrome.shared.hide(); return true }
            return false
        default: break
        }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "b": if s.state.mode == .both { ui.movedAway = false; s.send(.returnToNarration) }; return true
        case "t": guard s.state.mode != .read else { return false }; ui.toggleListenText(); return true
        case "c": guard s.state.mode != .read else { return false }; ui.toggleListenCover(); return true
        default: return false
        }
    }
}
