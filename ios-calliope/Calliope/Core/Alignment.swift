import Foundation

/// Global audiobook time ↔ (track, local time), from measured track durations.
struct TrackMap: Equatable, Sendable {
    let durations: [Double]
    let offsets: [Double]
    let total: Double

    init(durations: [Double]) {
        self.durations = durations
        var acc = 0.0, offs: [Double] = []
        for d in durations { offs.append(acc); acc += d }
        offsets = offs
        total = acc
    }

    /// At a boundary the next track wins; past the end clamps to the end of the last track.
    func locate(_ global: Double) -> (track: Int, local: Double) {
        guard !durations.isEmpty else { return (0, 0) }
        let t = min(max(0, global.isFinite ? global : 0), total)
        if t >= total { return (durations.count - 1, durations[durations.count - 1]) }
        var lo = 0, hi = offsets.count - 1
        while lo < hi { let mid = (lo + hi + 1) / 2; if offsets[mid] <= t { lo = mid } else { hi = mid - 1 } }
        return (lo, t - offsets[lo])
    }

    func global(track: Int, local: Double) -> Double {
        guard offsets.indices.contains(track) else { return 0 }
        return offsets[track] + max(0, local)
    }
}

/// Text normalization shared with the web reader: NFKD, lowercase, ASCII letters and digits only.
enum TextNorm {
    static let version = 1
    static func norm(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars
        where (u.value >= 97 && u.value <= 122) || (u.value >= 48 && u.value <= 57) { out.append(u) }
        return String(out)
    }
}

enum AlignmentQuality: Equatable, Sendable {
    case ready(coverage: Double)
    case partial(coverage: Double)
    case estimated          // audio but no usable alignment: proportional
    case unavailable        // no audio

    var label: String {
        switch self {
        case .ready: "Synced"
        case .partial(let c): "Partly synced · \(Int((c * 100).rounded()))%"
        case .estimated: "Estimated"
        case .unavailable: "No audio"
        }
    }
    var isMapped: Bool { if case .ready = self { true } else if case .partial = self { true } else { false } }
}

/// Book word index ↔ source audio time. A port of the web reader's alignment, unchanged:
/// unique 4-gram matches → longest increasing subsequence → exact extension → interpolation.
struct AlignmentMap: Sendable {
    /// (book word index, source time), strictly increasing in both.
    let anchors: [(word: Int, time: Double)]
    let wordCount: Int
    let duration: Double

    static let gram = 4

    init(anchors: [(word: Int, time: Double)], wordCount: Int, duration: Double) {
        self.anchors = anchors; self.wordCount = wordCount; self.duration = duration
    }

    init(bookNorms: [String], transcript: [ValidatedTranscript.Word], duration: Double) {
        self.init(anchors: Self.buildAnchors(book: bookNorms, transcript: transcript),
                  wordCount: bookNorms.count, duration: duration)
    }

    static func buildAnchors(book B: [String], transcript T: [ValidatedTranscript.Word]) -> [(word: Int, time: Double)] {
        let Tn = T.map { TextNorm.norm($0.text) }
        let N = gram
        func grams(_ a: [String]) -> [String: Int] {
            var m: [String: Int] = [:]
            guard a.count >= N else { return m }
            for i in 0...(a.count - N) where !a[i].isEmpty {
                let k = a[i..<(i + N)].joined(separator: " ")
                m[k] = m[k] == nil ? i : -1
            }
            return m
        }
        let gb = grams(B), gt = grams(Tn)
        var cand: [(i: Int, j: Int)] = []
        for (k, j) in gt where j >= 0 { if let i = gb[k], i >= 0 { cand.append((i, j)) } }
        cand.sort { $0.j < $1.j }
        // longest strictly increasing subsequence on book index
        var tails: [Int] = [], tailIdx: [Int] = [], prev = [Int](repeating: -1, count: cand.count)
        for c in cand.indices {
            let v = cand[c].i
            var lo = 0, hi = tails.count
            while lo < hi { let mid = (lo + hi) >> 1; if tails[mid] < v { lo = mid + 1 } else { hi = mid } }
            if lo == tails.count { tails.append(v); tailIdx.append(c) } else { tails[lo] = v; tailIdx[lo] = c }
            prev[c] = lo > 0 ? tailIdx[lo - 1] : -1
        }
        var lis: [(i: Int, j: Int)] = []
        var c = tailIdx.last ?? -1
        while c >= 0 { lis.append(cand[c]); c = prev[c] }
        lis.reverse()
        var out: [(word: Int, time: Double)] = [], lastI = -1, lastT = -Double.infinity
        for (i0, j0) in lis {
            var k = 0
            while i0 + k < B.count, j0 + k < Tn.count, B[i0 + k] == Tn[j0 + k], k <= 40 {
                let t = T[j0 + k].start
                if i0 + k > lastI, t >= lastT { out.append((i0 + k, t)); lastI = i0 + k; lastT = t }
                k += 1
            }
        }
        return out
    }

    var coverage: Double { wordCount > 0 ? Double(anchors.count) / Double(wordCount) : 0 }

    var quality: AlignmentQuality {
        if anchors.count > 50 && coverage >= 0.5 { return .ready(coverage: coverage) }
        if anchors.count > 50 { return .partial(coverage: coverage) }
        return .estimated
    }

    /// Source time for a book word (no correction applied).
    func time(forWord i: Int) -> Double {
        let n = Double(wordCount)
        guard wordCount > 0, duration > 0 else { return 0 }
        let A = anchors
        guard !A.isEmpty else { return Double(i) / n * duration }
        let k = lowerBound(A.count) { A[$0].word < i }
        if k == 0 { return max(0, A[0].time - Double(A[0].word - i) / n * duration) }
        if k >= A.count { let a = A[A.count - 1]; return min(duration, a.time + Double(i - a.word) / n * duration) }
        let (i0, t0) = A[k - 1], (i1, t1) = A[k]
        return i1 == i0 ? t0 : t0 + (t1 - t0) * Double(i - i0) / Double(i1 - i0)
    }

    /// Book word for a source time.
    func word(forTime t: Double) -> Int {
        guard wordCount > 0 else { return 0 }
        let n = Double(wordCount)
        guard duration > 0 else { return 0 }
        let A = anchors
        var w: Double
        if A.isEmpty { w = t / duration * n }
        else {
            let k = lowerBound(A.count) { A[$0].time < t }
            // Before the first matched word the narrator is on credits or an intro: hold at the first match.
            if k == 0 { w = Double(A[0].word) }
            else if k >= A.count { let a = A[A.count - 1]; w = Double(a.word) + (t - a.time) / duration * n }
            else {
                let (i0, t0) = A[k - 1], (i1, t1) = A[k]
                w = t1 == t0 ? Double(i0) : Double(i0) + Double(i1 - i0) * (t - t0) / (t1 - t0)
            }
        }
        return min(wordCount - 1, max(0, Int(w.rounded())))
    }
}

/// Index of the first element for which `isBefore` is false.
func lowerBound(_ count: Int, _ isBefore: (Int) -> Bool) -> Int {
    var lo = 0, hi = count
    while lo < hi { let mid = (lo + hi) >> 1; if isBefore(mid) { lo = mid + 1 } else { hi = mid } }
    return lo
}

/// A reversible constant offset over the global timeline. Imported timestamps are never rewritten.
struct SyncCorrection: Codable, Equatable, Sendable {
    var offset: Double = 0
    var anchorWord: Int?
    var createdAt: Date?

    func playback(fromSource t: Double) -> Double { t + offset }
    func source(fromPlayback t: Double) -> Double { t - offset }

    /// offset = chosen audio time − selected source time. Nil when the target would be unplayable.
    static func align(word: Int, sourceTime: Double, audioTime: Double, duration: Double, now: Date = .now) -> SyncCorrection? {
        guard sourceTime.isFinite, audioTime.isFinite, audioTime >= 0, audioTime <= duration else { return nil }
        return SyncCorrection(offset: audioTime - sourceTime, anchorWord: word, createdAt: now)
    }
}
