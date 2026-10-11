import AVFoundation
import CryptoKit
import Foundation
import PDFKit
import UniformTypeIdentifiers

/// A staged, inspected import waiting for the person to review it. Nothing here is in the library yet.
struct ImportDraft: Identifiable, Sendable {
    struct File: Identifiable, Sendable {
        var id = UUID()
        var role: AssetRole
        var stagedURL: URL
        var originalFilename: String
        var byteCount: Int64
        var sha256: String
        var duration: Double?
        var pageCount: Int?
    }
    let id: UUID
    let stagingDir: URL
    var title: String
    var author: String
    var pdf: File?
    var audio: [File]
    var alignment: File?
    var alignmentSummary: String?
    var warnings: [String]
    var errors: [String]
    var pdfHasText: Bool
    var duplicateOf: UUID?

    var totalDuration: Double { audio.reduce(0) { $0 + ($1.duration ?? 0) } }
    var totalBytes: Int64 { ([pdf, alignment].compactMap { $0 } + audio).reduce(0) { $0 + $1.byteCount } }
    var isUsable: Bool { pdf != nil || !audio.isEmpty }
    var needsEditionConfirmation: Bool { pdf != nil && !audio.isEmpty }
}

enum ImportError: LocalizedError {
    case nothingUsable, insufficientSpace(needed: Int64, free: Int64), copyFailed(String, String)
    var errorDescription: String? {
        switch self {
        case .nothingUsable: "Choose a PDF, an MP3 or M4A audiobook, or both."
        case .insufficientSpace(let n, let f):
            "This import needs \(ByteCountFormatter.string(fromByteCount: n, countStyle: .file)); \(ByteCountFormatter.string(fromByteCount: f, countStyle: .file)) is free."
        case .copyFailed(let name, let why): "“\(name)” couldn’t be copied: \(why)"
        }
    }
}

/// Copies chosen files into a unique staging folder while security-scoped access is valid,
/// inspects them off the main actor, and commits atomically: move folder, then save metadata.
struct ImportCoordinator: Sendable {
    static let manifestName = "book.json"
    let paths: AppPaths

    static let audioTypes: [UTType] = [.mp3, .mpeg4Audio, UTType("public.mpeg-4-audio") ?? .audio, UTType("com.apple.m4a-audio") ?? .audio]
    static let allowedTypes: [UTType] = [.pdf, .json] + audioTypes + [.audio]

    func stage(_ urls: [URL], move: Bool = false, progress: @Sendable (String) -> Void) async throws -> ImportDraft {
        let op = UUID()
        let dir = paths.staging.appendingPathComponent(op.uuidString, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            let needed = urls.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            if let free = try? paths.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               needed > 0, needed + 50_000_000 > free {
                throw ImportError.insufficientSpace(needed: needed, free: free)
            }
            var files: [ImportDraft.File] = []
            var warnings: [String] = []
            for (n, url) in urls.enumerated() {
                try Task.checkCancellation()
                let name = url.lastPathComponent
                guard let role = Self.role(of: url) else { warnings.append("“\(name)” isn’t a PDF, MP3, M4A or alignment file, so it was skipped."); continue }
                progress("Copying \(n + 1) of \(urls.count): \(name)")
                let dest = dir.appendingPathComponent("\(files.count)-" + Self.safeName(name))
                if move { try FileManager.default.moveItem(at: url, to: dest) } else { try Self.copySecurityScoped(url, to: dest) }
                try Task.checkCancellation()
                progress("Checking \(name)")
                let size = Int64((try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                let hash = try Self.sha256(dest)
                files.append(.init(role: role, stagedURL: dest, originalFilename: name, byteCount: size, sha256: hash))
            }
            return try await inspect(files, op: op, dir: dir, warnings: warnings)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }

    private func inspect(_ files: [ImportDraft.File], op: UUID, dir: URL, warnings: [String]) async throws -> ImportDraft {
        var warnings = warnings, errors: [String] = []
        var pdf: ImportDraft.File?, audio: [ImportDraft.File] = [], alignment: ImportDraft.File?
        var title = "", author = "", hasText = false

        for var f in files {
            try Task.checkCancellation()
            switch f.role {
            case .pdf:
                if pdf != nil { warnings.append("Only one PDF can be used; “\(f.originalFilename)” was skipped."); continue }
                guard let doc = PDFDocument(url: f.stagedURL) else { errors.append("“\(f.originalFilename)” couldn’t be opened as a PDF."); continue }
                if doc.isLocked { errors.append("“\(f.originalFilename)” is password protected. Calliope doesn’t unlock PDFs."); continue }
                f.pageCount = doc.pageCount
                let probe = (0..<min(doc.pageCount, 12)).compactMap { doc.page(at: $0)?.string }.joined()
                hasText = probe.contains { $0.isLetter }
                if !hasText { warnings.append("This PDF has no selectable text (it may be scanned). You can still read the pages and listen, but text won’t follow the narrator.") }
                let attrs = doc.documentAttributes ?? [:]
                if let t = attrs[PDFDocumentAttribute.titleAttribute] as? String, t.count > 1 { title = t }
                if let a = attrs[PDFDocumentAttribute.authorAttribute] as? String { author = a }
                pdf = f
            case .audio:
                let asset = AVURLAsset(url: f.stagedURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                do {
                    let playable = try await asset.load(.isPlayable)
                    let d = try await asset.load(.duration).seconds
                    guard playable, d.isFinite, d > 0 else { errors.append("“\(f.originalFilename)” isn’t audio this device can play."); continue }
                    f.duration = d
                    audio.append(f)
                } catch {
                    errors.append("“\(f.originalFilename)” isn’t audio this device can play.")
                }
            case .alignment:
                if alignment != nil { warnings.append("Only one alignment file can be used; “\(f.originalFilename)” was skipped."); continue }
                alignment = f
            }
        }

        audio = Self.ordered(audio, transcriptNames: nil)
        var summary: String?
        if let a = alignment {
            do {
                let t = try TranscriptValidator.decode(try Data(contentsOf: a.stagedURL))
                if let names = t.files?.map(\.name) { audio = Self.ordered(audio, transcriptNames: names) }
                if audio.isEmpty {
                    warnings.append("The alignment file needs audio to be useful; it will be kept with the book.")
                    summary = "\(t.words.count.formatted()) timed words"
                } else {
                    let v = TranscriptValidator.validate(t, actualDuration: audio.reduce(0) { $0 + ($1.duration ?? 0) })
                    warnings += v.warnings
                    summary = "\(v.words.count.formatted()) timed words"
                }
            } catch {
                warnings.append("The alignment file was left out: \(error.localizedDescription) The PDF and audio still work.")
                alignment = nil
            }
        }

        if title.isEmpty {
            let base = (pdf ?? audio.first)?.originalFilename ?? "Untitled"
            title = Self.titleFromFilename(base)
        }
        let draft = ImportDraft(id: op, stagingDir: dir, title: title, author: author, pdf: pdf, audio: audio,
                                alignment: alignment, alignmentSummary: summary, warnings: warnings, errors: errors,
                                pdfHasText: hasText, duplicateOf: nil)
        guard draft.isUsable else { throw ImportError.nothingUsable }
        return draft
    }

    /// Moves the staged folder into Books/<id>, writing the manifest first so a crash can be recovered.
    func commit(_ d: ImportDraft) throws -> Book {
        let fm = FileManager.default
        let id = UUID()
        func asset(_ f: ImportDraft.File) -> Asset {
            Asset(id: f.id, role: f.role, relativePath: f.stagedURL.lastPathComponent, originalFilename: f.originalFilename,
                  byteCount: f.byteCount, sha256: f.sha256, duration: f.duration, pageCount: f.pageCount)
        }
        let book = Book(id: id, title: d.title.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled" : d.title,
                        author: d.author.trimmingCharacters(in: .whitespaces), createdAt: .now, lastOpenedAt: nil,
                        pdf: d.pdf.map(asset), audio: d.audio.map(asset), alignment: d.alignment.map(asset))
        // Drop staged files the person isn't keeping.
        let keep = Set(book.allAssets.map(\.relativePath))
        for u in (try? fm.contentsOfDirectory(at: d.stagingDir, includingPropertiesForKeys: nil)) ?? [] where !keep.contains(u.lastPathComponent) {
            try? fm.removeItem(at: u)
        }
        try JSONEncoder.iso.encode(book).write(to: d.stagingDir.appendingPathComponent(Self.manifestName), options: .atomic)
        try fm.moveItem(at: d.stagingDir, to: paths.folder(for: id))
        return book
    }

    func discard(_ d: ImportDraft) { try? FileManager.default.removeItem(at: d.stagingDir) }

    // MARK: helpers

    static func role(of url: URL) -> AssetRole? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if ["mp3", "m4a", "m4b", "aac", "mp4"].contains(ext) { return .audio }
        if ext == "json" { return .alignment }
        if let t = UTType(filenameExtension: ext) {
            if t.conforms(to: .pdf) { return .pdf }
            if t.conforms(to: .audio) { return .audio }
        }
        return nil
    }

    static func copySecurityScoped(_ src: URL, to dest: URL) throws {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        var coordError: NSError?, copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: src, options: [.withoutChanges], error: &coordError) { readURL in
            do { try FileManager.default.copyItem(at: readURL, to: dest) } catch { copyError = error }
        }
        if let e = coordError ?? copyError as NSError? {
            throw ImportError.copyFailed(src.lastPathComponent, e.localizedDescription)
        }
    }

    static func sha256(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try h.read(upToCount: 4 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Transcript order when every name matches uniquely, otherwise natural numeric filename order.
    static func ordered(_ audio: [ImportDraft.File], transcriptNames: [String]?) -> [ImportDraft.File] {
        if let names = transcriptNames, names.count == audio.count, Set(names).count == names.count {
            let byName = Dictionary(audio.map { ($0.originalFilename, $0) }, uniquingKeysWith: { a, _ in a })
            let mapped = names.compactMap { byName[$0] }
            if mapped.count == audio.count { return mapped }
        }
        return audio.sorted { $0.originalFilename.localizedStandardCompare($1.originalFilename) == .orderedAscending }
    }

    static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        return s.components(separatedBy: bad).joined(separator: "-")
    }

    static func titleFromFilename(_ name: String) -> String {
        var s = (name as NSString).deletingPathExtension
        for suffix in ["-book", "_book", ".words"] where s.lowercased().hasSuffix(suffix) { s.removeLast(suffix.count) }
        s = s.replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "Untitled" : s.prefix(1).uppercased() + s.dropFirst()
    }
}
