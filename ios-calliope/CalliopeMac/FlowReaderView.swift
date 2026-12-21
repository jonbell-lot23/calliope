import AppKit
import SwiftUI

/// The book as flowing paragraphs in a centred column. The narrator's paragraph is washed in amber; a click
/// opens a silent preview. In focus mode every other paragraph fades back and the one being read stays
/// at a fixed height, like a typewriter. Following narration moves only the view; scrolling disengages follow.
struct FlowReaderView: NSViewRepresentable {
    let session: ReaderSession
    let ui: ReaderUI

    func makeCoordinator() -> Coordinator { Coordinator(session: session, ui: ui) }

    func makeNSView(context: Context) -> ReaderScrollView {
        let sv = ReaderScrollView(frame: .zero)
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.borderType = .noBorder
        sv.drawsBackground = true
        sv.backgroundColor = Theme.paperNS
        sv.contentView.postsBoundsChangedNotifications = true

        let tv = ReaderTextView(usingTextLayoutManager: false)
        tv.isEditable = false
        tv.isSelectable = false
        tv.drawsBackground = false
        tv.isRichText = true
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude)
        tv.layoutManager?.allowsNonContiguousLayout = true
        sv.documentView = tv

        let c = context.coordinator
        c.attach(sv, tv)
        tv.onWidthChange = { [weak c] w in c?.widthChanged(to: w) }
        tv.onClick = { [weak c] i in c?.clicked(character: i) }
        sv.onUserScroll = { [weak c] in c?.userScrolled() }
        return sv
    }

    func updateNSView(_ sv: ReaderScrollView, context: Context) {
        let c = context.coordinator
        c.focusBand = ui.focusMode && ui.typewriter ? 0.36 : 0.18
        c.fill(scale: CGFloat(ui.textScale))
        c.dim = ui.focusMode && ui.dimOthers
        let s = session
        let narrator = s.state.mode != .read ? s.narratorWord.flatMap { s.flow?.paragraph(forWord: $0) } : nil
        let preview = s.state.preview.flatMap { s.text?.resolve($0) }.flatMap { s.flow?.paragraph(forWord: $0) }
        let following = s.state.mode == .both && s.state.follow
        c.narrator = narrator
        c.following = following
        c.paint(preview: preview)
        if let r = s.scrollRequest, r.id != c.lastRequest {
            c.lastRequest = r.id
            if let p = s.flow?.paragraph(forWord: r.word) { c.scroll(to: p, animated: r.animated, force: true) }
        } else if following, let n = narrator, n != c.lastFollowed, !c.userInteracting {
            c.lastFollowed = n
            // In focus mode the narrator's paragraph is always pulled to the reading line.
            c.scroll(to: n, animated: true, force: ui.focusMode && ui.typewriter)
        }
        if let p = preview, p != c.lastPreview {
            c.lastPreview = p
            c.scroll(to: p, animated: true, force: false)
        } else if preview == nil { c.lastPreview = nil }
        if let st = ui.step, st.id != c.lastStep {
            c.lastStep = st.id
            c.step(st.delta)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let session: ReaderSession
        weak var ui: ReaderUI?
        weak var sv: ReaderScrollView?
        weak var tv: ReaderTextView?
        var lastRequest: UUID?
        var lastStep: UUID?
        var lastFollowed: Int?
        var lastPreview: Int?
        var userInteracting = false
        var focusBand: CGFloat = 0.18
        var narrator: Int?
        var following = false
        var dim = false { didSet { if dim != oldValue { repaintInk() } } }
        private var filledScale: CGFloat?
        private var painted: (narrator: Int?, preview: Int?, focus: Int?) = (nil, nil, nil)
        private var settleWork: DispatchWorkItem?
        private var observer: NSObjectProtocol?

        init(session: ReaderSession, ui: ReaderUI) { self.session = session; self.ui = ui }

        func attach(_ sv: ReaderScrollView, _ tv: ReaderTextView) {
            self.sv = sv; self.tv = tv
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.boundsChanged() }
            }
        }

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

        /// A centred measure of about 680 pt, with generous margins either side.
        static func inset(width: CGFloat) -> NSSize {
            NSSize(width: max(36, (width - 680) / 2), height: 56)
        }

        func widthChanged(to width: CGFloat) {
            guard let tv, width > 0 else { return }
            let new = Self.inset(width: width)
            guard tv.textContainerInset != new else { return }
            let keep = tv.textStorage?.length ?? 0 > 0 ? bandParagraph() : nil
            tv.textContainerInset = new
            if let keep { DispatchQueue.main.async { self.scroll(to: keep, animated: false, force: true) } }
        }

        // MARK: text

        func fill(scale: CGFloat) {
            guard let tv, let flow = session.flow, let storage = tv.textStorage else { return }
            if filledScale == scale { return }
            let keep = filledScale != nil && storage.length > 0 ? bandParagraph() : nil
            filledScale = scale
            let bodySize = 20 * scale
            let base = NSFont.systemFont(ofSize: bodySize)
            let body = base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: bodySize) } ?? base
            let headSize = 24 * scale
            let headBase = NSFont.systemFont(ofSize: headSize, weight: .semibold)
            let head = headBase.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: headSize) } ?? headBase

            let ps = NSMutableParagraphStyle()
            ps.lineHeightMultiple = 1.4
            ps.paragraphSpacing = bodySize * 0.8
            ps.hyphenationFactor = 0.6
            let hs = NSMutableParagraphStyle()
            hs.paragraphSpacingBefore = bodySize * 1.4
            hs.paragraphSpacing = bodySize * 0.6
            hs.lineHeightMultiple = 1.15

            let s = NSMutableAttributedString(string: flow.string, attributes: [.font: body, .foregroundColor: dim ? Theme.dimmedInk : Theme.ink, .paragraphStyle: ps])
            for p in flow.paragraphs where p.isHeading { s.addAttributes([.font: head, .paragraphStyle: hs], range: p.range) }
            painted = (nil, nil, nil)
            storage.setAttributedString(s)
            repaint(preview: nil)
            if let keep { DispatchQueue.main.async { self.scroll(to: keep, animated: false, force: true) } }
        }

        private func range(_ p: Int?) -> NSRange? {
            guard let p, let flow = session.flow, flow.paragraphs.indices.contains(p) else { return nil }
            return flow.paragraphs[p].range
        }

        private func setBackground(_ p: Int?, _ color: NSColor?) {
            guard let storage = tv?.textStorage, let r = range(p) else { return }
            if let color { storage.addAttribute(.backgroundColor, value: color, range: r) }
            else { storage.removeAttribute(.backgroundColor, range: r) }
        }

        private func setInk(_ p: Int?, _ color: NSColor) {
            guard let storage = tv?.textStorage, let r = range(p) else { return }
            storage.addAttribute(.foregroundColor, value: color, range: r)
        }

        /// The paragraph being read: the narrator's while following it, otherwise the one on the reading line.
        private func focusParagraph() -> Int? {
            if following, let narrator { return narrator }
            return bandParagraph()
        }

        func paint(preview: Int?) { repaint(preview: preview) }

        private func repaint(preview: Int?) {
            guard let storage = tv?.textStorage, storage.length > 0 else { return }
            let focus = dim ? focusParagraph() : nil
            guard painted != (narrator, preview, focus) else { return }
            storage.beginEditing()
            setBackground(painted.narrator, nil); setBackground(painted.preview, nil)
            setBackground(narrator, Theme.narratorParagraph)
            if preview != narrator { setBackground(preview, Theme.previewParagraph) }
            if painted.focus != focus {
                if dim { setInk(painted.focus, Theme.dimmedInk) }
                setInk(focus, Theme.ink)
            }
            storage.endEditing()
            painted = (narrator, preview, focus)
        }

        private func repaintInk() {
            guard let storage = tv?.textStorage, storage.length > 0 else { return }
            storage.addAttribute(.foregroundColor, value: dim ? Theme.dimmedInk : Theme.ink, range: NSRange(location: 0, length: storage.length))
            painted.focus = nil
            repaint(preview: painted.preview)
        }

        // MARK: geometry

        func rect(of p: Int) -> NSRect? {
            guard let tv, let lm = tv.layoutManager, let tc = tv.textContainer, let r = range(p) else { return nil }
            lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(r)))
            let glyphs = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            var rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
            rect.origin.x += tv.textContainerOrigin.x
            rect.origin.y += tv.textContainerOrigin.y
            return rect
        }

        func paragraph(atY y: CGFloat) -> Int? {
            guard let tv, let flow = session.flow else { return nil }
            let pt = NSPoint(x: tv.bounds.midX, y: y)
            let i = tv.characterIndexForInsertion(at: pt)
            return flow.paragraph(forCharacter: i)
        }

        /// The paragraph on the reading line (the band), where the eye rests.
        func bandParagraph() -> Int? {
            guard let sv else { return nil }
            let vis = sv.contentView.bounds
            return paragraph(atY: vis.minY + max(24, vis.height * focusBand + 12))
        }

        /// With `force` false, only moves when the paragraph has drifted out of the comfortable middle.
        func scroll(to p: Int, animated: Bool, force: Bool) {
            guard let sv, let tv, let r = rect(of: p) else { return }
            let vis = sv.contentView.bounds
            if !force, r.minY >= vis.minY + vis.height * 0.04, r.minY <= vis.minY + vis.height * 0.6 { return }
            let maxY = max(0, tv.frame.height - vis.height)
            let y = min(maxY, max(0, r.minY - vis.height * focusBand))
            let target = NSPoint(x: 0, y: y)
            sv.programmaticScroll = true
            if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.35
                    ctx.allowsImplicitAnimation = true
                    sv.contentView.animator().setBoundsOrigin(target)
                }, completionHandler: { [weak sv] in
                    MainActor.assumeIsolated {
                        guard let sv else { return }
                        sv.reflectScrolledClipView(sv.contentView)
                        sv.programmaticScroll = false
                    }
                })
            } else {
                sv.contentView.setBoundsOrigin(target)
                sv.reflectScrolledClipView(sv.contentView)
                sv.programmaticScroll = false
            }
        }

        private func boundsChanged() {
            // Keeps the spotlight on the paragraph at the reading line as the page moves.
            if dim, !following { repaint(preview: painted.preview) }
        }

        // MARK: input

        func userScrolled() {
            userInteracting = true
            ui?.movedAway = true
            settleWork?.cancel()
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.userInteracting = false
                    self.reportBand()
                }
            }
            settleWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
        }

        private func reportBand() {
            guard let p = bandParagraph(), let flow = session.flow else { return }
            session.userScrolled(toWord: flow.paragraphs[p].firstWord)
        }

        /// Arrow keys: one paragraph on or back, pulled to the reading line.
        func step(_ d: Int) {
            guard let flow = session.flow, !flow.paragraphs.isEmpty else { return }
            let cur = focusParagraph() ?? 0
            var t = cur + d
            // Skip headings' neighbours only when they are empty; land on any paragraph.
            t = min(max(0, t), flow.paragraphs.count - 1)
            scroll(to: t, animated: true, force: true)
            session.userScrolled(toWord: flow.paragraphs[t].firstWord)
            following = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                MainActor.assumeIsolated { self?.repaint(preview: self?.painted.preview) }
            }
        }

        func clicked(character i: Int) {
            guard let flow = session.flow, let p = flow.paragraph(forCharacter: i) else { return }
            let w = flow.paragraphs[p].firstWord
            if let cur = session.state.preview.flatMap({ session.text?.resolve($0) }), flow.paragraph(forWord: cur) == p {
                session.send(.dismissPreview)
            } else {
                session.preview(word: w)
            }
        }
    }
}

/// Tells the reader when a person, not the app, scrolled.
final class ReaderScrollView: NSScrollView {
    var onUserScroll: (() -> Void)?
    var programmaticScroll = false

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        onUserScroll?()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(self, selector: #selector(liveScroll), name: NSScrollView.didLiveScrollNotification, object: self)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func liveScroll() { if !programmaticScroll { onUserScroll?() } }
}

/// Reports width changes and clicks, by character index.
final class ReaderTextView: NSTextView {
    var onWidthChange: ((CGFloat) -> Void)?
    var onClick: ((Int) -> Void)?
    private var lastWidth: CGFloat = -1

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width != lastWidth else { return }
        lastWidth = newSize.width
        onWidthChange?(newSize.width)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        onClick?(characterIndexForInsertion(at: pt))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override var acceptsFirstResponder: Bool { false }
}
