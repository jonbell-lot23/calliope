import PDFKit
import SwiftUI

/// PDFKit bridge. Highlights come from real PDF selections over original character ranges.
/// Following narration moves only the view; user scrolling reports a reading place and disengages follow.
struct PDFReaderView: UIViewRepresentable {
    let session: ReaderSession

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.autoScales = true
        v.pageShadowsEnabled = true
        v.backgroundColor = Theme.paperUI
        v.document = session.doc
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = context.coordinator
        v.addGestureRecognizer(tap)
        context.coordinator.attach(to: v)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        let c = context.coordinator
        if v.document !== session.doc { v.document = session.doc }
        // Read these here so SwiftUI re-runs this on change.
        let showNarrator = session.state.mode != .read
        let narrator = session.narratorWord
        let preview = session.state.preview.flatMap { session.text?.resolve($0) }
        let follow = session.state.follow && session.state.mode == .both
        c.paint(narrator: showNarrator ? narrator : nil, preview: preview)
        if let r = session.scrollRequest, r.id != c.lastRequest {
            c.lastRequest = r.id
            c.scroll(to: r.word, animated: r.animated, force: true)
        } else if follow, let n = narrator, n != c.lastFollowed, !c.userInteracting {
            c.lastFollowed = n
            c.scroll(to: n, animated: true, force: false)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let session: ReaderSession
        weak var view: PDFView?
        var lastRequest: UUID?
        var lastFollowed: Int?
        var userInteracting = false
        private var painted: (Int?, Int?) = (nil, nil)
        private var settle: DispatchWorkItem?

        init(session: ReaderSession) { self.session = session }

        func attach(to v: PDFView) {
            view = v
            // PDFView's scroll view is private; watch its pan to tell people scrolling from programmatic moves.
            DispatchQueue.main.async { [weak self, weak v] in
                guard let self, let v, let sv = Self.scrollView(in: v) else { return }
                sv.panGestureRecognizer.addTarget(self, action: #selector(self.panned(_:)))
            }
        }

        static func scrollView(in v: UIView) -> UIScrollView? {
            if let s = v as? UIScrollView { return s }
            for sub in v.subviews { if let s = scrollView(in: sub) { return s } }
            return nil
        }

        /// The word's box from its PDF selection. `characterBounds(at:)` uses a different index space from
        /// `page.string` in some PDFs, so it can't place a word; but its heights tell us when a font reports
        /// a selection box several lines tall, and then we keep only the top of it.
        func wordBox(_ word: Int) -> (PDFPage, CGRect)? {
            guard let text = session.text, text.words.indices.contains(word), let doc = view?.document,
                  let page = doc.page(at: text.words[word].page),
                  let sel = page.selection(for: text.words[word].range) else { return nil }
            var box = (sel.selectionsByLine().first ?? sel).bounds(for: page)
            guard !box.isNull, box.width > 0 else { return nil }
            let glyph = glyphHeight(page, index: text.words[word].page)
            if glyph > 0, box.height > glyph * 3 {
                let h = glyph * 2.2
                box = CGRect(x: box.minX, y: box.maxY - h, width: box.width, height: h)
            }
            return (page, box.insetBy(dx: -1, dy: -0.5))
        }

        private var glyphHeights: [Int: CGFloat] = [:]
        private func glyphHeight(_ page: PDFPage, index: Int) -> CGFloat {
            if let h = glyphHeights[index] { return h }
            var hs: [CGFloat] = []
            let n = min(page.numberOfCharacters, 600)
            for i in 0..<n { let c = page.characterBounds(at: i); if c.height > 0 { hs.append(c.height) } }
            hs.sort()
            let h = hs.isEmpty ? 0 : hs[hs.count / 2]
            glyphHeights[index] = h
            return h
        }

        private var marks: [PDFAnnotation] = []

        func paint(narrator: Int?, preview: Int?) {
            guard painted != (narrator, preview), view != nil else { return }
            painted = (narrator, preview)
            for m in marks { m.page?.removeAnnotation(m) }
            marks = []
            func mark(_ w: Int, _ color: UIColor) {
                guard let (page, rect) = wordBox(w) else { return }
                let a = PDFAnnotation(bounds: rect, forType: .highlight, withProperties: nil)
                a.color = color
                a.shouldDisplay = true
                a.shouldPrint = false
                page.addAnnotation(a)
                marks.append(a)
            }
            if let n = narrator { mark(n, Theme.narratorHighlight) }
            if let p = preview, p != narrator { mark(p, Theme.previewHighlight) }
        }

        /// With `force` false, only moves when the word has drifted out of the comfortable reading band.
        func scroll(to word: Int, animated: Bool, force: Bool) {
            guard let v = view, let (page, b) = wordBox(word) else { return }
            let inView = v.convert(b, from: page)
            let h = v.bounds.height
            if !force, inView.minY > h * 0.12, inView.maxY < h * 0.66 { return }
            // Put the word about a third of the way down. A destination's point lands at the top of the view.
            let pageTop = page.bounds(for: v.displayBox).maxY
            let y = min(pageTop, b.maxY + (h * 0.3) / max(v.scaleFactor, 0.01))
            let dest = PDFDestination(page: page, at: CGPoint(x: kPDFDestinationUnspecifiedValue, y: y))
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.35) { v.go(to: dest) }
            } else {
                v.go(to: dest)
            }
        }

        /// The first word at the top of the visible area.
        func topWord() -> Int? {
            guard let v = view, let text = session.text else { return nil }
            let probe = CGPoint(x: v.bounds.midX, y: v.bounds.minY + v.bounds.height * 0.12)
            guard let page = v.page(for: probe, nearest: true), let doc = v.document else { return nil }
            let p = doc.index(for: page)
            var rect = v.convert(v.bounds, to: page).intersection(page.bounds(for: v.displayBox))
            if rect.isNull || rect.isEmpty { rect = page.bounds(for: v.displayBox) }
            if let sel = page.selection(for: rect), sel.numberOfTextRanges(on: page) > 0 {
                let r = sel.range(at: 0, on: page)
                if r.location != NSNotFound { return text.word(page: p, character: r.location) }
            }
            return text.pageStarts.indices.contains(p) ? min(text.pageStarts[p], max(0, text.words.count - 1)) : nil
        }

        @objc func panned(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began:
                userInteracting = true
                settle?.cancel()
                if let w = topWord() { Task { @MainActor in self.session.userScrolled(toWord: w) } }
            case .ended, .cancelled, .failed:
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.userInteracting = false
                    if let w = self.topWord() { Task { @MainActor in self.session.userScrolled(toWord: w) } }
                }
                settle = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
            default: break
            }
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = view, let text = session.text, let doc = v.document else { return }
            let pt = g.location(in: v)
            guard let page = v.page(for: pt, nearest: false) else { return }
            // selectionForWord's ranges are in page.string's index space; characterIndex(at:) isn't always.
            let sel = page.selectionForWord(at: v.convert(pt, to: page))
            let r = sel.map { $0.numberOfTextRanges(on: page) > 0 ? $0.range(at: 0, on: page) : NSRange(location: NSNotFound, length: 0) }
            guard let r, r.location != NSNotFound, r.length > 0,
                  let w = text.word(page: doc.index(for: page), character: r.location) else {
                Task { @MainActor in if self.session.state.preview != nil { self.session.send(.dismissPreview) } }
                return
            }
            Task { @MainActor in self.session.preview(word: w) }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
