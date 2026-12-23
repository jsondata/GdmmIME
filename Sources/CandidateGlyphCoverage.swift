import AppKit
import CoreText

struct CandidateGlyphCoverage {
    private var fontName: String?
    private var cache = [String: Bool]()

    mutating func supports(_ word: String, font: NSFont) -> Bool {
        if fontName != font.fontName {
            fontName = font.fontName
            cache.removeAll(keepingCapacity: true)
        }
        if let supported = cache[word] { return supported }
        let supported = Self.hasGlyphs(word, font: font)
        if cache.count >= 4096 { cache.removeAll(keepingCapacity: true) }
        cache[word] = supported
        return supported
    }

    private static func hasGlyphs(_ word: String, font: NSFont) -> Bool {
        guard !word.allSatisfy(\.isWhitespace), !word.contains("\u{fffd}") else { return false }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [.font: font]))
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        guard !runs.isEmpty else { return false }
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let font = attributes[kCTFontAttributeName] else { return false }
            let name = CTFontCopyPostScriptName(font as! CTFont) as String
            // macOS can use a nonzero glyph from LastResort to draw tofu.
            guard name.trimmingCharacters(in: CharacterSet(charactersIn: ".")) != "LastResort" else { return false }
            let count = CTRunGetGlyphCount(run)
            if let glyphs = CTRunGetGlyphsPtr(run) {
                if UnsafeBufferPointer(start: glyphs, count: count).contains(0) { return false }
            } else if count > 0 {
                var glyphs = Array(repeating: CGGlyph(0), count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
                if glyphs.contains(0) { return false }
            }
        }
        return CTLineGetGlyphCount(line) > 0
    }
}
