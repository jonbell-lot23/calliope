import SwiftUI
import UIKit

/// The book as screen-formatted text. The narrator's paragraph is highlighted; tapping does nothing but put
/// away an open preview. Following narration moves only the view; scrolling disengages follow.
struct FlowReaderView: UIViewRepresentable {
    let session: ReaderSession
    /// The in-app text size, a multiple of the system's.
    var textScale: Double = 1
    @Environment(\.sizeCategory) private var sizeCategory

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> UITextView {
        let tv = ReaderTextView(usingTextLayoutManager: false)
        tv.isEditable = false
        tv.isSelectable = false
        tv.backgroundColor = Theme.paperUI
        tv.layoutManager.allowsNonContiguousLayout = true
        tv.delegate = context.coordinator
        tv.adjustsFontForContentSizeCategory = true
        tv.alwaysBounceVertical = true
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tv.addGestureRecognizer(tap)
        context.coordinator.attach(tv)
        tv.onWidthChange = { [weak c = context.coordinator] w in c?.widthChanged(to: w) }
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        let c = context.coordinator
        c.fill(sizeCategory: sizeCategory, scale: CGFloat(textScale))
        let narrator = session.state.mode != .read ? session.narratorWord.flatMap { session.flow?.paragraph(forWord: $0) } : nil
        let preview = session.state.preview.flatMap { session.text?.resolve($0) }.flatMap { session.flow?.paragraph(forWord: $0) }
        c.wear(ThemeChoice.shared.theme)
        c.paint(narrator: narrator, preview: preview)
        let follow = session.state.follow && session.state.mode == .both
        if let r = session.scrollRequest, r.id != c.lastRequest {
            c.lastRequest = r.id
            if let p = session.flow?.paragraph(forWord: r.word) {
                // Until the person scrolls, the opening place is held and re-applied whenever the layout
                // changes (the first real width, a tab appearing), so it can't land somewhere else.
                if !c.userHasScrolled { c.held = p }
                c.scroll(to: p, animated: r.animated, force: true)
                c.correctSoon()
            }
        } else if follow, let n = narrator, n != c.lastFollowed, !c.userInteracting {
            c.lastFollowed = n
            c.scroll(to: n, animated: true, force: false)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        let session: ReaderSession
        weak var tv: UITextView?
        var lastRequest: UUID?
        var lastFollowed: Int?
        var userInteracting = false
        var userHasScrolled = false
        /// The opening place, held until the person scrolls.
        var held: Int?
        private var filled: (ContentSizeCategory, CGFloat)?
        private var painted: (Int?, Int?) = (nil, nil)

        init(session: ReaderSession) { self.session = session }

        func attach(_ tv: UITextView) {
            self.tv = tv
            tv.textContainerInset = Self.insets(width: tv.bounds.width)
        }

        /// A centred measure of about 680 pt on wide screens, 22 pt margins on narrow ones.
        static func insets(width: CGFloat) -> UIEdgeInsets {
            let side = max(22, (width - 680) / 2)
            return UIEdgeInsets(top: 20, left: side, bottom: 120, right: side)
        }

        /// Rotation, iPad split view and the first real layout all change the width. The margins follow it
        /// and the paragraph at the top stays at the top, instead of the text reflowing under the reader.
        /// (This used to happen only on the next SwiftUI update, so a rotated page kept the old margins.)
        func widthChanged(to width: CGFloat) {
            guard let tv, width > 0 else { return }
            let new = Self.insets(width: width)
            let keep = held ?? (tv.attributedText.length > 0 ? topParagraph() : nil)
            if tv.textContainerInset != new { tv.textContainerInset = new }
            // Any width change reflows the text (the first real layout included): go back to the place.
            if let keep { DispatchQueue.main.async { self.scroll(to: keep, animated: false, force: true, band: self.held == nil ? 0 : 0.18) } }
        }

        /// A second pass shortly after opening, once TextKit's layout has settled.
        func correctSoon() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, let p = self.held, !self.userInteracting else { return }
                self.scroll(to: p, animated: false, force: true)
            }
        }

        func fill(sizeCategory: ContentSizeCategory, scale: CGFloat) {
            guard let tv, let flow = session.flow else { return }
            if let f = filled, f.0 == sizeCategory, f.1 == scale { return }
            // Resizing reflows everything under the reader; keep the paragraph at the top where it was.
            let top = filled != nil && tv.attributedText.length > 0 ? topParagraph() : nil
            filled = (sizeCategory, scale)
            let metrics = UIFontMetrics(forTextStyle: .body)
            let bodySize = 19 * scale
            let base = UIFont.systemFont(ofSize: bodySize)
            let serif = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: bodySize) } ?? base
            let body = metrics.scaledFont(for: serif)
            let headSize: CGFloat = 22 * scale
            let headBase = UIFont.systemFont(ofSize: headSize, weight: .semibold)
            let head = UIFontMetrics(forTextStyle: .title3).scaledFont(for: headBase.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: headSize) } ?? headBase)

            let ps = NSMutableParagraphStyle()
            ps.lineHeightMultiple = 1.32
            ps.paragraphSpacing = body.pointSize * 0.75
            ps.hyphenationFactor = 0.6
            let hs = NSMutableParagraphStyle()
            hs.paragraphSpacingBefore = body.pointSize * 1.2
            hs.paragraphSpacing = body.pointSize * 0.6
            hs.lineHeightMultiple = 1.15

            let s = NSMutableAttributedString(string: flow.string, attributes: [.font: body, .foregroundColor: UIColor.label, .paragraphStyle: ps])
            for p in flow.paragraphs where p.isHeading {
                s.addAttributes([.font: head, .paragraphStyle: hs], range: p.range)
            }
            painted = (nil, nil)
            tv.attributedText = s
            if let top { DispatchQueue.main.async { self.scroll(to: top, animated: false, force: true, band: 0) } }
        }

        private func setBackground(_ p: Int?, _ color: UIColor?) {
            guard let tv, let p, let flow = session.flow, flow.paragraphs.indices.contains(p) else { return }
            let r = flow.paragraphs[p].range
            if let color { tv.textStorage.addAttribute(.backgroundColor, value: color, range: r) }
            else { tv.textStorage.removeAttribute(.backgroundColor, range: r) }
        }

        private var worn = ThemeChoice.shared.theme
        /// A new colour theme: the paper changes, and `paint` draws the washes again in its colours.
        func wear(_ t: ColourTheme) {
            guard t != worn else { return }
            worn = t
            tv?.backgroundColor = Theme.paperUI
            setBackground(painted.0, nil); setBackground(painted.1, nil)
            painted = (nil, nil)
        }

        func paint(narrator: Int?, preview: Int?) {
            guard tv != nil, painted != (narrator, preview) else { return }
            setBackground(painted.0, nil); setBackground(painted.1, nil)
            painted = (narrator, preview)
            setBackground(narrator, Theme.narratorParagraph)
            if preview != narrator { setBackground(preview, Theme.previewParagraph) }
        }

        func rect(of p: Int) -> CGRect? {
            guard let tv, let flow = session.flow, flow.paragraphs.indices.contains(p) else { return nil }
            let lm = tv.layoutManager
            let glyphs = lm.glyphRange(forCharacterRange: flow.paragraphs[p].range, actualCharacterRange: nil)
            // Lay out everything up to here so the position is exact, not a non-contiguous estimate.
            lm.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(flow.paragraphs[p].range)))
            var r = lm.boundingRect(forGlyphRange: glyphs, in: tv.textContainer)
            r.origin.y += tv.textContainerInset.top
            return r
        }

        /// With `force` false, only moves when the paragraph has drifted out of the reading band.
        func scroll(to p: Int, animated: Bool, force: Bool, band: CGFloat = 0.18) {
            // Not laid out yet: the held place is applied when the width arrives.
            guard let tv, tv.bounds.width > 0, tv.bounds.height > 0, let r = rect(of: p) else { return }
            let visTop = tv.contentOffset.y + tv.adjustedContentInset.top
            let h = tv.bounds.height - tv.adjustedContentInset.top - tv.adjustedContentInset.bottom
            if !force, r.minY >= visTop + h * 0.04, r.minY <= visTop + h * 0.55 { return }
            // contentSize lags TextKit's layout after a long jump, so don't clamp to it.
            let needed = r.maxY + tv.textContainerInset.bottom + h
            if tv.contentSize.height < needed { tv.contentSize.height = needed }
            let y = max(-tv.adjustedContentInset.top, r.minY - h * band - tv.adjustedContentInset.top)
            tv.setContentOffset(CGPoint(x: 0, y: y), animated: animated && !UIAccessibility.isReduceMotionEnabled)
        }

        func paragraph(at point: CGPoint) -> Int? {
            guard let tv, let flow = session.flow else { return nil }
            var pt = point
            pt.x -= tv.textContainerInset.left; pt.y -= tv.textContainerInset.top
            let i = tv.layoutManager.characterIndex(for: pt, in: tv.textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
            return flow.paragraph(forCharacter: i)
        }

        func topParagraph() -> Int? {
            guard let tv else { return nil }
            return paragraph(at: CGPoint(x: tv.bounds.midX, y: tv.contentOffset.y + tv.adjustedContentInset.top + 12))
        }

        private func reportTop() {
            guard let p = topParagraph(), let flow = session.flow else { return }
            let w = flow.paragraphs[p].firstWord
            Task { @MainActor in self.session.userScrolled(toWord: w) }
        }

        func scrollViewWillBeginDragging(_ sv: UIScrollView) {
            // Not reported here: where a drag starts isn't a place the person chose.
            userInteracting = true; userHasScrolled = true; held = nil
            Task { @MainActor in ReaderChrome.shared.userScrolled() }
        }
        func scrollViewDidEndDragging(_ sv: UIScrollView, willDecelerate: Bool) { if !willDecelerate { userInteracting = false; reportTop() } }
        func scrollViewDidEndDecelerating(_ sv: UIScrollView) { userInteracting = false; reportTop() }

        /// Reading is just reading: a tap does nothing, except put away a preview that's open (from search or
        /// Contents). Previews are only ever opened on purpose.
        @objc func tapped(_ g: UITapGestureRecognizer) {
            Task { @MainActor in
                if self.session.state.preview != nil { self.session.send(.dismissPreview) } else { ReaderChrome.shared.tapText() }
            }
        }
    }
}

/// Reports width changes from layout, which SwiftUI's update pass doesn't see on rotation.
final class ReaderTextView: UITextView {
    var onWidthChange: ((CGFloat) -> Void)?
    private var lastWidth: CGFloat = -1

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width != lastWidth else { return }
        lastWidth = bounds.width
        onWidthChange?(bounds.width)
    }
}
