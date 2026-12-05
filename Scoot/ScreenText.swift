import AppKit
import ScreenCaptureKit
import Vision

/// Reads the text on screen with Apple's on-device text recognition, so any
/// visible text can be found and clicked, even in apps whose accessibility
/// tree exposes nothing.
enum ScreenText {

    /// One recognized word, located on screen.
    struct Word: Sendable {
        /// Character offsets of the word within its line's text.
        let range: Range<Int>
        /// The word's frame, in Cocoa screen coordinates.
        let frame: CGRect
    }

    /// One recognized line of text.
    struct Line: Sendable {
        let text: String
        let words: [Word]
    }

    /// A screen to read: its display, and its frame in Cocoa coordinates.
    struct Display: Sendable {
        let id: CGDirectDisplayID
        let frame: CGRect
        let scale: CGFloat

        @MainActor
        static var all: [Display] {
            NSScreen.screens.compactMap { screen in
                guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                    return nil
                }
                return Display(id: id, frame: screen.frame, scale: screen.backingScaleFactor)
            }
        }
    }

    enum Failure: Error {
        case noPermission
        case unsupported
    }

    /// Captures one display (leaving out Scoot's own windows) and recognizes
    /// its text.
    static func read(_ display: Display) async throws -> [Line] {
        guard #available(macOS 14, *) else {
            throw Failure.unsupported
        }
        guard CGPreflightScreenCaptureAccess() else {
            throw Failure.noPermission
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }) else {
            return []
        }
        let scoot = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: scDisplay, excludingApplications: scoot, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = Int(display.frame.width * display.scale)
        config.height = Int(display.frame.height * display.scale)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

        try Task.checkCancellation()
        let frame = display.frame
        return try await Task.detached(priority: .userInitiated) {
            try recognize(image, on: frame)
        }.value
    }

    /// The first recognition in a process loads (and the first ever compiles)
    /// the text model, which can take most of a minute: do it at launch, not
    /// on the first search.
    static func warmUp() {
        Task.detached(priority: .utility) {
            let size = CGSize(width: 240, height: 60)
            guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return
            }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(origin: .zero, size: size))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Scoot", attributes: [
                .font: CTFontCreateWithName("Helvetica" as CFString, 32, nil),
            ]))
            ctx.textPosition = CGPoint(x: 20, y: 18)
            CTLineDraw(line, ctx)
            if let image = ctx.makeImage() {
                _ = try? recognize(image, on: CGRect(origin: .zero, size: size))
            }
        }
    }

    /// Recognizes the text in a screenshot of a screen at `screenFrame`.
    static func recognize(_ image: CGImage, on screenFrame: CGRect) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Correction turns names and identifiers into dictionary words.
        request.usesLanguageCorrection = false
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        request.recognitionLanguages = ["en-US", "tr-TR"].filter { supported.contains($0) }

        try VNImageRequestHandler(cgImage: image).perform([request])

        func toScreen(_ box: CGRect) -> CGRect {
            CGRect(x: screenFrame.minX + box.minX * screenFrame.width,
                   y: screenFrame.minY + box.minY * screenFrame.height,
                   width: box.width * screenFrame.width,
                   height: box.height * screenFrame.height)
        }

        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else {
                return nil
            }
            let text = candidate.string
            var words = [Word]()
            var offset = 0
            var wordStart: (offset: Int, index: String.Index)? = nil
            func closeWord(at end: String.Index, offset endOffset: Int) {
                guard let start = wordStart else { return }
                wordStart = nil
                let box = (try? candidate.boundingBox(for: start.index..<end))?.boundingBox ?? observation.boundingBox
                words.append(Word(range: start.offset..<endOffset, frame: toScreen(box)))
            }
            var index = text.startIndex
            while index < text.endIndex {
                if text[index].isWhitespace {
                    closeWord(at: index, offset: offset)
                } else if wordStart == nil {
                    wordStart = (offset, index)
                }
                index = text.index(after: index)
                offset += 1
            }
            closeWord(at: text.endIndex, offset: offset)
            return Line(text: text, words: words)
        }
    }

    /// Every place `query` occurs (ignoring case and accents), as the frame of
    /// the words it covers: matches on `firstScreen` come first, each screen's
    /// in reading order. Matches outside `within` (the menu bar, the Dock:
    /// places the overlay doesn't cover) are left out.
    /// With `wholeWords`, a match must not start or end inside a word ("Use
    /// passkey" doesn't match "use passkeys").
    static func matches(of query: String, in lines: [Line], firstScreen: CGRect? = nil, within visible: [CGRect]? = nil, wholeWords: Bool = false) -> [CGRect] {
        let needle = foldDotlessI(query.trimmingCharacters(in: .whitespaces))
        guard !needle.isEmpty else {
            return []
        }

        var found = [CGRect]()
        for line in lines {
            // Same number of characters, so word offsets still line up.
            let text = foldDotlessI(line.text)
            var searchRange = text.startIndex..<text.endIndex
            while let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange) {
                if wholeWords,
                   (range.lowerBound > text.startIndex && isWordCharacter(text[text.index(before: range.lowerBound)]))
                    || (range.upperBound < text.endIndex && isWordCharacter(text[range.upperBound])) {
                    searchRange = range.upperBound..<text.endIndex
                    continue
                }
                let lower = text.distance(from: text.startIndex, to: range.lowerBound)
                let upper = text.distance(from: text.startIndex, to: range.upperBound)
                let covered = line.words.filter { $0.range.overlaps(lower..<upper) }
                if let first = covered.first {
                    let frame = covered.dropFirst().reduce(first.frame) { $0.union($1.frame) }
                    // "a" twice in "banana" is still one box to click.
                    if !found.contains(frame) {
                        found.append(frame)
                    }
                }
                searchRange = range.upperBound..<text.endIndex
            }
        }

        if let visible {
            found = found.filter { match in
                visible.contains { $0.contains(CGPoint(x: match.midX, y: match.midY)) }
            }
        }

        // First screen first, then row by row from the top (Cocoa's y grows
        // upwards), left to right within a row. A row is every match whose
        // centre is level with the first (highest) match of the row.
        func onFirst(_ rect: CGRect) -> Bool {
            firstScreen?.contains(CGPoint(x: rect.midX, y: rect.midY)) ?? true
        }
        var ordered = [CGRect]()
        for group in [found.filter(onFirst), found.filter { !onFirst($0) }] {
            var rest = group.sorted { $0.midY > $1.midY }
            while let top = rest.first {
                let row = rest.filter { abs($0.midY - top.midY) <= top.height / 2 }
                ordered += row.sorted { $0.minX < $1.minX }
                rest.removeAll { abs($0.midY - top.midY) <= top.height / 2 }
            }
        }
        return ordered
    }

    private static func isWordCharacter(_ c: Character) -> Bool {
        c.isLetter || c.isNumber
    }

    /// Turkish ı and İ match i and I: no case or accent folding joins them.
    static func foldDotlessI(_ text: String) -> String {
        guard text.contains(where: { $0 == "ı" || $0 == "İ" }) else {
            return text
        }
        return String(text.map { $0 == "ı" ? "i" : $0 == "İ" ? "I" : $0 })
    }

}
