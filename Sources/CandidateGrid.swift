import AppKit

/// Tab stops shared by every expanded row. Each column reserves a number
/// slot even when its row isn't active. The stored candidates stay intact.
struct CandidateGrid {
    let stops: [NSTextTab]
    let gap: CGFloat
    let words: [String]
    let hints: [String]

    init?(words: [String], hints: [String], rowStarts: Set<Int>, font: NSFont,
          labelFont: NSFont, commentFont: NSFont? = nil, availableWidth: CGFloat) {
        guard !rowStarts.isEmpty, !words.isEmpty else { return nil }
        let starts = [0] + rowStarts.sorted()
        let ends = starts.dropFirst() + [words.count]
        let rows = zip(starts, ends).map { $0..<$1 }
        guard let count = rows.map(\.count).max(), count > 0 else { return nil }

        func width(_ string: String, _ font: NSFont) -> CGFloat {
            ceil((string as NSString).size(withAttributes: [.font: font]).width)
        }
        // Measure the longest word and hint independently so moving the
        // prediction label between rows doesn't change the column positions.
        let wordWidths = words.map { width($0, font) }
        let hintFont = commentFont ?? labelFont
        let hintWidths = hints.map { $0.isEmpty ? 0 : width(" " + $0, hintFont) }
        var widths = [CGFloat]()
        for column in 0..<count {
            let indices = rows.filter { $0.count > column }.map { $0.lowerBound + column }
            let word = indices.map { wordWidths[$0] }.max() ?? 0
            let hint = indices.map { hintWidths[$0] }.max() ?? 0
            widths.append(max(2 * font.pointSize, word + hint))
        }
        let number = width("8", labelFont) + ceil(font.pointSize / 3)
        gap = ceil(font.pointSize * 0.85)
        // On small displays, give short columns their natural width first,
        // then share the remaining space among the longer ones.
        var budget = max(CGFloat(count), availableWidth - CGFloat(count) * (number + gap))
        var remaining = count
        for column in widths.indices.sorted(by: { widths[$0] < widths[$1] }) {
            let share = max(1, floor(budget / CGFloat(remaining)))
            widths[column] = min(widths[column], share)
            budget -= widths[column]
            remaining -= 1
        }
        var tabs = [NSTextTab]()
        var x: CGFloat = 0
        for column in 0..<count {
            if column > 0 { tabs.append(NSTextTab(textAlignment: .left, location: x)) }
            x += number
            tabs.append(NSTextTab(textAlignment: .left, location: x))
            x += widths[column] + gap
        }
        stops = tabs
        var display = words
        var comments = hints
        for row in rows {
            for (column, i) in row.enumerated() {
                let limit = widths[column]
                if wordWidths[i] + hintWidths[i] > limit { comments[i] = "" }
                guard wordWidths[i] > limit else { continue }
                var low = 0, high = words[i].count
                while low < high {
                    let mid = (low + high + 1) / 2
                    if width(String(words[i].prefix(mid)) + "…", font) <= limit { low = mid }
                    else { high = mid - 1 }
                }
                display[i] = String(words[i].prefix(low)) + "…"
            }
        }
        self.words = display
        self.hints = comments
    }
}
