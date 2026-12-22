import Foundation

extension Palette {
    /// How well what's typed matches a title, and the offsets of the letters it matched, or nil when it doesn't. Its
    /// letters match in order, ignoring case and accents. A match at the title's start ranks 3, at a word's start 2,
    /// letters in order from a word's start 1, as initials are, and anywhere else 0.
    static func match(_ title: String, for typed: String) -> (rank: Int, letters: [Int])? {
        let query = Array(fold(typed))
        guard !query.isEmpty else { return (0, []) }
        let letters = Array(title)
        let folded = letters.map { fold(String($0)).first ?? $0 }
        // A word starts after anything but a letter or a digit, and at a capital after a small letter, as in camelCase.
        func startsWord(_ i: Int) -> Bool {
            i == 0 || !(letters[i - 1].isLetter || letters[i - 1].isNumber)
                || (letters[i].isUppercase && letters[i - 1].isLowercase)
        }
        /// The letters that spell the query in order from `start`, taking each as early as it comes.
        func spelling(from start: Int) -> [Int]? {
            var matched = [start]
            for i in folded.indices.dropFirst(start + 1) where matched.count < query.count {
                if folded[i] == query[matched.count] { matched.append(i) }
            }
            return matched.count == query.count ? matched : nil
        }
        let starts = folded.indices.filter { folded[$0] == query[0] }
        let run = { (start: Int) in Array(start..<start + query.count) }
        if folded.starts(with: query) { return (3, run(0)) }
        if let start = starts.first(where: { startsWord($0) && folded[$0...].starts(with: query) }) {
            return (2, run(start))
        }
        if let letters = starts.lazy.filter(startsWord).compactMap(spelling).first { return (1, letters) }
        return starts.lazy.compactMap(spelling).first.map { (0, $0) }
    }

    /// Each section's rows that match what's typed, the best first and otherwise in the order given, and the sections
    /// in the order of their best rows, so the first row is the best match. With nothing typed everything keeps its
    /// order.
    static func rank(_ sections: [Section], for typed: String) -> [Section] {
        guard !typed.isEmpty else { return sections.filter { !$0.rows.isEmpty } }
        let ranked = sections.compactMap { section -> (section: Section, best: Int)? in
            let rows = section.rows.enumerated()
                .compactMap { index, row -> (row: Row, score: Int, index: Int)? in
                    guard let (rank, letters) = match(row.title, for: typed) else { return nil }
                    var row = row
                    row.matched = letters
                    return (row, rank, index)
                }
                .sorted { ($0.score, -$0.index) > ($1.score, -$1.index) }
            guard let best = rows.first?.score else { return nil }
            return (Section(title: section.title, rows: rows.map(\.row)), best)
        }
        return ranked.enumerated().sorted { ($0.element.best, -$0.offset) > ($1.element.best, -$1.offset) }
            .map(\.element.section)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
