import AppKit
import SwiftUI

/// The book as flowing paragraphs in a centred column. The narrator's paragraph is washed in amber; a click
/// opens a silent preview. Following narration moves only the view; scrolling disengages follow.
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
        // The text runs under the (sometimes hidden) toolbar; insets are ours, so showing or hiding the
        // toolbar never moves a line.
        sv.automaticallyAdjustsContentInsets = false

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
        c.fill(scale: CGFloat(ui.textScale))
        let s = session
        let narrator = s.state.mode != .read && !ui.showingHome ? s.narratorWord.flatMap { s.flow?.paragraph(forWord: $0) } : nil
        let preview = s.state.preview.flatMap { s.text?.resolve($0) }.flatMap { s.flow?.paragraph(forWord: $0) }
        let karaoke = s.state.mode == .listen && !ui.showingHome
        // Listening always follows the narrator; Both follows until you scroll away.
        let following = karaoke || (s.state.mode == .both && s.state.follow)
        c.narrator = narrator
        c.following = following
        c.wear(ThemeChoice.shared.theme)
        c.setKaraoke(karaoke)
        c.paint(preview: preview)
        c.highlight(word: karaoke ? s.narratorWord : nil)
        if let r = s.scrollRequest, r.id != c.lastRequest {
            c.lastRequest = r.id
            if let p = s.flow?.paragraph(forWord: r.word) {
                // Until the person scrolls, the opening place is held and re-applied when the width settles,
                // so a reader laid out before its window is sized never shows the top of the book.
                if !c.userHasScrolled { c.held = p }
                c.scroll(to: p, animated: r.animated, force: true)
            }
        } else if following, let n = narrator, n != c.lastFollowed, !c.userInteracting {
            c.lastFollowed = n
            // Listening keeps the spoken paragraph on the same line of the screen.
            c.scroll(to: n, animated: true, force: karaoke)
        }
        if let p = preview, p != c.lastPreview {
            c.lastPreview = p
            c.scroll(to: p, animated: true, force: false)
        } else if preview == nil { c.lastPreview = nil }
        if let st = ui.step, st.id != c.lastStep {
            c.lastStep = st.id
            if st.page { c.page(st.delta) } else { c.step(st.delta) }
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
        var userHasScrolled = false
        /// The paragraph to keep in view while the layout is still settling.
        var held: Int?
        /// Where the eye rests: this far down the visible text.
        let readingLine: CGFloat = 0.18
        var narrator: Int?
        var following = false
        private var filledScale: CGFloat?
        private var painted: (narrator: Int?, preview: Int?) = (nil, nil)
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

        /// The measure on the grid: columns 4–13 of 16 (2–7 of 8), the same on Home.
        static func inset(width: CGFloat) -> NSSize {
            NSSize(width: MacGrid(size: CGSize(width: width, height: 0)).textX, height: 56 + 52)
        }

        func widthChanged(to width: CGFloat) {
            guard let tv, width > 0 else { return }
            let new = Self.inset(width: width)
            guard tv.textContainerInset != new else { return }
            let keep = held ?? (tv.textStorage?.length ?? 0 > 0 ? bandParagraph() : nil)
            tv.textContainerInset = new
            if let keep { DispatchQueue.main.async { self.scroll(to: keep, animated: false, force: true) } }
        }

        // MARK: text

        func fill(scale: CGFloat) {
            guard let tv, let flow = session.flow, let storage = tv.textStorage else { return }
            if filledScale == scale { return }
            let keep = held ?? (filledScale != nil && storage.length > 0 ? bandParagraph() : nil)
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

            let s = NSMutableAttributedString(string: flow.string, attributes: [.font: body, .foregroundColor: Theme.ink, .paragraphStyle: ps])
            for p in flow.paragraphs where p.isHeading { s.addAttributes([.font: head, .paragraphStyle: hs], range: p.range) }
            painted = (nil, nil)
            storage.setAttributedString(s)
            repaint(preview: nil)
            if let keep { DispatchQueue.main.async { self.scroll(to: keep, animated: false, force: true) } }
            else if let h = held { DispatchQueue.main.async { self.scroll(to: h, animated: false, force: true) } }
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


        /// The paragraph being read: the narrator's while following it, otherwise the one on the reading line.
        private func readingParagraph() -> Int? {
            if following, let narrator { return narrator }
            return bandParagraph()
        }

        private var worn = ThemeChoice.shared.theme
        /// A new colour theme: the paper changes, and the washes are cleared to be drawn again in its colours.
        func wear(_ t: ColourTheme) {
            guard t != worn else { return }
            worn = t
            sv?.backgroundColor = Theme.paperNS
            guard let storage = tv?.textStorage, storage.length > 0 else { return }
            storage.beginEditing()
            setBackground(painted.narrator, nil); setBackground(painted.preview, nil)
            if let w = litWord, NSMaxRange(w) <= storage.length { storage.removeAttribute(.backgroundColor, range: w) }
            storage.endEditing()
            litWord = nil
            // In Listen the narrator's paragraph is marked with ink, which no theme changes.
            painted = (karaoke ? painted.narrator : nil, nil)
        }

        func paint(preview: Int?) { repaint(preview: preview) }

        private func repaint(preview: Int?) {
            guard let storage = tv?.textStorage, storage.length > 0 else { return }
            guard painted != (narrator, preview) else { return }
            storage.beginEditing()
            setBackground(painted.narrator, nil); setBackground(painted.preview, nil)
            // Karaoke marks the spoken paragraph with ink, not a wash.
            if !karaoke { setBackground(narrator, Theme.narratorParagraph) }
            if preview != narrator { setBackground(preview, Theme.previewParagraph) }
            if karaoke, painted.narrator != narrator { inkKaraoke(from: painted.narrator, to: narrator) }
            storage.endEditing()
            painted = (narrator, preview)
        }

        // MARK: karaoke (Listen)

        private(set) var karaoke = false
        private var litWord: NSRange?

        /// Listen mode: what's been read is softer, what's to come softer still, the spoken paragraph in full ink.
        func setKaraoke(_ on: Bool) {
            guard on != karaoke, let storage = tv?.textStorage, storage.length > 0 else { return }
            karaoke = on
            storage.beginEditing()
            let all = NSRange(location: 0, length: storage.length)
            if on {
                storage.addAttribute(.foregroundColor, value: Theme.inkUpcoming, range: all)
                if let r = range(narrator) {
                    storage.addAttribute(.foregroundColor, value: Theme.inkSpoken, range: NSRange(location: 0, length: r.location))
                    storage.addAttribute(.foregroundColor, value: Theme.ink, range: r)
                    storage.removeAttribute(.backgroundColor, range: r)
                }
            } else {
                storage.addAttribute(.foregroundColor, value: Theme.ink, range: all)
                if let w = litWord { storage.removeAttribute(.backgroundColor, range: w); litWord = nil }
                painted = (nil, painted.preview)
            }
            storage.endEditing()
        }

        /// Moves the full ink from one paragraph to the next, touching only those two (and any skipped between).
        private func inkKaraoke(from old: Int?, to new: Int?) {
            guard let storage = tv?.textStorage, let flow = session.flow else { return }
            if let o = old, let n = new, n > o, n - o < 40 {
                let a = flow.paragraphs[o].range.location, b = flow.paragraphs[n].range.location
                storage.addAttribute(.foregroundColor, value: Theme.inkSpoken, range: NSRange(location: a, length: b - a))
            } else if let n = new, let r = range(n) {
                // A jump: repaint before and after.
                storage.addAttribute(.foregroundColor, value: Theme.inkSpoken, range: NSRange(location: 0, length: r.location))
                storage.addAttribute(.foregroundColor, value: Theme.inkUpcoming, range: NSRange(location: NSMaxRange(r), length: storage.length - NSMaxRange(r)))
            }
            if let r = range(new) { storage.addAttribute(.foregroundColor, value: Theme.ink, range: r) }
        }

        /// The word being spoken, softly marked; only the old and new word ranges change.
        func highlight(word: Int?) {
            guard let storage = tv?.textStorage, storage.length > 0 else { return }
            let r = word.flatMap { session.flow?.range(ofWord: $0) }
            guard r != litWord else { return }
            storage.beginEditing()
            if let old = litWord, NSMaxRange(old) <= storage.length { storage.removeAttribute(.backgroundColor, range: old) }
            if let r, NSMaxRange(r) <= storage.length { storage.addAttribute(.backgroundColor, value: Theme.spokenWord, range: r) }
            storage.endEditing()
            litWord = r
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
            return paragraph(atY: vis.minY + max(24, vis.height * readingLine + 12))
        }

        /// With `force` false, only moves when the paragraph has drifted out of the comfortable middle.
        func scroll(to p: Int, animated: Bool, force: Bool) {
            guard let sv, let tv, let r = rect(of: p) else { return }
            let vis = sv.contentView.bounds
            if !force, r.minY >= vis.minY + vis.height * 0.04, r.minY <= vis.minY + vis.height * 0.6 { return }
            let maxY = max(0, tv.frame.height - vis.height)
            let y = min(maxY, max(0, r.minY - vis.height * readingLine))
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

        private func boundsChanged() {}

        // MARK: input

        func userScrolled() {
            ReaderChrome.shared.userScrolled()
            userInteracting = true
            userHasScrolled = true
            held = nil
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

        /// Space: about 93% of the visible text on (or back), smoothly, with the new top on a line boundary so
        /// the last line or two you read stay in view and nothing is cut in half.
        func page(_ d: Int) {
            guard let sv, let tv, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
            held = nil
            userHasScrolled = true
            following = false
            let vis = sv.contentView.bounds
            markEdge(d > 0 ? vis.maxY : vis.minY, down: d > 0)
            let maxY = max(0, tv.frame.height - vis.height)
            var y = min(maxY, max(0, vis.minY + CGFloat(d) * vis.height * 0.93))
            // Snap to the top of the line there.
            let inset = tv.textContainerOrigin
            let pt = NSPoint(x: 1, y: y - inset.y)
            let g = lm.glyphIndex(for: pt, in: tc)
            var lr = NSRange()
            let line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: &lr)
            if line.height > 0 { y = min(maxY, max(0, line.minY + inset.y - 4)) }
            sv.programmaticScroll = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.28
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ctx.allowsImplicitAnimation = true
                sv.contentView.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
            }, completionHandler: { [weak self, weak sv] in
                MainActor.assumeIsolated {
                    guard let sv else { return }
                    sv.reflectScrolledClipView(sv.contentView)
                    sv.programmaticScroll = false
                    self?.reportBand()
                }
            })
        }

        private var edgeLine: NSView?
        private var edgeFade: DispatchWorkItem?

        /// A thin line under the last line you could see (above the first, going back), drawn in the text so it
        /// rides up with the scroll: where to pick up. Fades in, holds a moment, fades out slowly.
        private func markEdge(_ y: CGFloat, down: Bool) {
            guard let tv, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
            let origin = tv.textContainerOrigin
            let probe = NSPoint(x: 1, y: (down ? y - 2 : y + 2) - origin.y)
            var line = lm.lineFragmentRect(forGlyphAt: lm.glyphIndex(for: probe, in: tc), effectiveRange: nil)
            guard line.height > 0 else { return }
            line.origin.y += origin.y
            if down, line.maxY > y {
                // That line is cut off at the bottom: mark under the one above it, the last you read whole.
                let prev = lm.glyphIndex(for: NSPoint(x: 1, y: line.minY - origin.y - 2), in: tc)
                var p = lm.lineFragmentRect(forGlyphAt: prev, effectiveRange: nil)
                p.origin.y += origin.y
                if p.height > 0, p.maxY <= y { line = p }
            }
            let markY = down ? line.maxY + 2 : line.minY - 2
            edgeFade?.cancel()
            edgeLine?.removeFromSuperview()
            let v = NSView(frame: NSRect(x: origin.x, y: markY, width: tc.size.width, height: 1))
            v.wantsLayer = true
            v.layer?.backgroundColor = Theme.accentNS.withAlphaComponent(0.7).cgColor
            v.alphaValue = 0
            tv.addSubview(v)
            edgeLine = v
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.15; v.animator().alphaValue = 1 }
            let fade = DispatchWorkItem { [weak v] in
                NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 1.2; v?.animator().alphaValue = 0 },
                                                     completionHandler: { [weak v] in MainActor.assumeIsolated { v?.removeFromSuperview() } })
            }
            edgeFade = fade
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: fade)
        }

        /// Arrow keys: one paragraph on or back, pulled to the reading line.
        func step(_ d: Int) {
            held = nil
            userHasScrolled = true
            guard let flow = session.flow, !flow.paragraphs.isEmpty else { return }
            let cur = readingParagraph() ?? 0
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

        /// Reading is just reading: a click does nothing, except put away an open preview (from search or the
        /// chapter rail). Previews are only ever opened on purpose.
        func clicked(character i: Int) {
            if session.state.preview != nil { session.send(.dismissPreview); return }
            ReaderChrome.shared.tapText()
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
