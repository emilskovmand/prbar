import AppKit

/// A message split into what's drawn differently: running text, quotes, code and tables that can scroll sideways, and images.
enum Markdown {
    enum Segment: Equatable {
        case text(NSAttributedString)
        case quote(NSAttributedString)
        case code(String)
        case table(Table)
        case image(URL)

        /// With the names of threads and pull requests as badges.
        fileprivate func with(_ threads: Threads, _ names: PullRequestNames, said: inout Set<String>) -> Segment {
            switch self {
            case .text(let text): return .text(Badges.applied(to: text, threads, names, said: &said))
            case .quote(let text): return .quote(Badges.applied(to: text, threads, names, said: &said))
            case .table(var table):
                table.rows = table.rows.map { $0.map { Badges.applied(to: $0, threads, names, said: &said) } }
                return .table(table)
            case .code, .image: return self
            }
        }
    }

    struct Table: Equatable {
        enum Alignment { case left, center, right }

        var alignments: [Alignment]
        /// The first is the header.
        var rows: [[NSAttributedString]]
    }

    private final class Cached {
        let segments: [Segment]
        init(_ segments: [Segment]) { self.segments = segments }
    }

    private static let cache: NSCache<NSString, Cached> = {
        let cache = NSCache<NSString, Cached>()
        cache.countLimit = 600
        return cache
    }()

    static func segments(_ text: String, threads: Threads = .shared, names: PullRequestNames = .shared) -> [Segment] {
        // The threads and pull requests there are decide what's a badge.
        let key = "\(threads.version) \(names.version) \(text)" as NSString
        if let cached = cache.object(forKey: key) { return cached.segments }
        var said: Set<String> = []
        let segments = parse(text).map { $0.with(threads, names, said: &said) }
        cache.setObject(Cached(segments), forKey: key)
        return segments
    }

    // MARK: Parsing

    static let size: CGFloat = 13

    private static func parse(_ text: String) -> [Segment] {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let source = try? AttributedString(markdown: text, options: options) else { return [.text(plain(text))] }

        var builder = Builder()
        for run in source.runs {
            let blocks = run.presentationIntent?.components ?? []
            let content = String(source[run.range].characters)
            builder.add(content, run, blocks)
        }
        builder.finish()
        // Something it doesn't know how to draw is better raw than gone.
        return builder.segments.isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [.text(plain(text))] : builder.segments
    }

    private static func plain(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor])
    }

    private struct Builder {
        var segments: [Segment] = []
        private var text = NSMutableAttributedString()
        private var block: Int?         // the paragraph, heading, cell or code block being filled
        private var items: Set<Int> = [] // list items that have their mark
        private var table: (id: Int, value: Table)?
        private var row: Int?
        private var quoted = false
        private var afterItem = false

        mutating func add(_ content: String, _ run: AttributedString.Runs.Run, _ blocks: [PresentationIntent.IntentType]) {
            let kinds = blocks.map(\.kind)
            if let index = kinds.firstIndex(where: { if case .table = $0 { true } else { false } }) {
                return addCell(content, run, blocks, table: blocks[index])
            }
            closeTable()
            let isQuoted = kinds.contains { if case .blockQuote = $0 { true } else { false } }
            if isQuoted != quoted {
                closeText()
                quoted = isQuoted
                block = nil
            }
            let id = blocks.first?.identity
            if case .codeBlock? = kinds.first {
                closeText()
                segments.append(.code(content.hasSuffix("\n") ? String(content.dropLast()) : content))
                block = nil
                return
            }
            if let file = run.imageURL.flatMap(Markdown.localFile) {
                closeText()
                segments.append(.image(file))
                block = nil
                return
            }
            if case .thematicBreak? = kinds.first {
                startParagraph()
                text.append(NSAttributedString(string: "\u{00A0}", attributes: [.font: NSFont.systemFont(ofSize: 4), .paragraphStyle: Markdown.dividerStyle()]))
                block = nil
                return
            }
            var style = Style(blocks)
            if id == block ? spaced : style.item == nil && afterItem { style = Style(blocks, afterList: true) }
            if id != block || id == nil && text.length == 0 {
                startParagraph()
                block = id
                spaced = style.item == nil && afterItem
                afterItem = style.item != nil
                if let item = style.item, items.insert(item).inserted { appendMark(style, content) }
            }
            var content = content
            if style.item != nil, let task = ["[ ] ", "[x] ", "[X] "].first(where: content.hasPrefix), atItemStart { content = String(content.dropFirst(task.count)) }
            atItemStart = false
            text.append(Markdown.inline(content, run, size: style.size, weight: style.weight, color: style.color, paragraph: style.paragraph))
        }

        /// This paragraph follows a list, so it gets some room above.
        private var spaced = false
        /// Right after a list item's mark, where "[x]" is a checkbox.
        private var atItemStart = false

        private mutating func appendMark(_ style: Style, _ content: String) {
            let task = ["[ ] ": "☐", "[x] ": "☑", "[X] ": "☑"].first { content.hasPrefix($0.key) }?.value
            text.append(NSAttributedString(string: "\t\(task ?? style.mark)\t", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: Markdown.size, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: style.paragraph,
            ]))
            atItemStart = true
        }

        private mutating func startParagraph() {
            guard text.length > 0 else { return }
            var attributes = text.attributes(at: text.length - 1, effectiveRange: nil)
            // A link or name at the end of a paragraph stops there.
            for key in [.link, .strongText] as [NSAttributedString.Key] { attributes[key] = nil }
            text.append(NSAttributedString(string: "\n", attributes: attributes))
        }

        private mutating func closeText() {
            guard text.length > 0 else { return }
            segments.append(quoted ? .quote(text) : .text(text))
            text = NSMutableAttributedString()
        }

        private mutating func addCell(_ content: String, _ run: AttributedString.Runs.Run, _ blocks: [PresentationIntent.IntentType], table kind: PresentationIntent.IntentType) {
            guard case .table(let columns) = kind.kind else { return }
            if table?.id != kind.identity {
                closeTable()
                closeText()
                table = (kind.identity, Table(alignments: columns.map {
                    switch $0.alignment {
                    case .center: .center
                    case .right: .right
                    default: .left
                    }
                }, rows: []))
                row = nil
            }
            var column = 0, header = false, rowID = 0
            for block in blocks {
                switch block.kind {
                case .tableCell(let index): column = index
                case .tableHeaderRow: (header, rowID) = (true, block.identity)
                case .tableRow: rowID = block.identity
                default: break
                }
            }
            guard var value = table?.value else { return }
            if row != rowID {
                value.rows.append(Array(repeating: NSAttributedString(), count: columns.count))
                row = rowID
            }
            if column < columns.count, let last = value.rows.indices.last {
                let cell = NSMutableAttributedString(attributedString: value.rows[last][column])
                cell.append(Markdown.inline(content, run, size: Markdown.size - 1, weight: header ? .semibold : .regular, color: .labelColor, paragraph: nil))
                value.rows[last][column] = cell
            }
            table?.value = value
        }

        private mutating func closeTable() {
            guard let table else { return }
            segments.append(.table(table.value))
            self.table = nil
            block = nil
        }

        mutating func finish() {
            closeTable()
            closeText()
        }
    }

    /// How a paragraph looks, from the blocks it's in.
    private struct Style {
        var size = Markdown.size
        var weight = NSFont.Weight.regular
        var color = NSColor.labelColor
        var item: Int?
        var mark = "•"
        let paragraph: NSParagraphStyle

        init(_ blocks: [PresentationIntent.IntentType], afterList: Bool = false) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 7
            if afterList { style.paragraphSpacingBefore = 5 }
            var depth = 0
            for (i, block) in blocks.enumerated() {
                switch block.kind {
                case .header(let level):
                    size = Markdown.size + CGFloat(max(0, 4 - level))
                    weight = .semibold
                    style.paragraphSpacingBefore = 5
                    style.paragraphSpacing = 4
                case .listItem(let ordinal):
                    if item == nil {
                        item = block.identity
                        if i + 1 < blocks.count, case .orderedList = blocks[i + 1].kind { mark = "\(ordinal)." }
                    }
                    depth += 1
                case .blockQuote: color = .secondaryLabelColor
                default: break
                }
            }
            if depth > 0 {
                // The mark hangs to the left of the text, also of its later lines.
                let indent = CGFloat(depth - 1) * 16, textAt = indent + 20
                style.headIndent = textAt
                style.firstLineHeadIndent = 0
                style.tabStops = [NSTextTab(textAlignment: .right, location: indent + 13), NSTextTab(textAlignment: .left, location: textAt)]
                style.paragraphSpacing = 3
                if depth > 1, mark == "•" { mark = "◦" }
            }
            paragraph = style
        }
    }

    private static func dividerStyle() -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        let line = NSTextBlock()
        line.setBorderColor(.separatorColor)
        line.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
        line.setWidth(7, type: .absoluteValueType, for: .margin, edge: .minY)
        line.setContentWidth(100, type: .percentageValueType)
        style.textBlocks = [line]
        return style
    }

    private static func inline(_ content: String, _ run: AttributedString.Runs.Run, size: CGFloat, weight: NSFont.Weight, color: NSColor, paragraph: NSParagraphStyle?) -> NSAttributedString {
        let intent = run.inlinePresentationIntent ?? []
        // A line break inside a paragraph, which Markdown would join with a space.
        let content = intent.contains(.softBreak) || intent.contains(.lineBreak) ? "\u{2028}" : content
        var font = intent.contains(.code)
            ? NSFont.monospacedSystemFont(ofSize: size - 0.5, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: intent.contains(.stronglyEmphasized) ? .semibold : weight)
        if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if let paragraph { attributes[.paragraphStyle] = paragraph }
        if let link = run.link { attributes[.link] = link }
        if intent.contains(.stronglyEmphasized) { attributes[.strongText] = true }
        if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return NSAttributedString(string: content, attributes: attributes)
    }

    /// An image on this Mac; others aren't loaded.
    private static func localFile(_ url: URL) -> URL? {
        let path = url.isFileURL ? url.path : url.scheme == nil ? url.path(percentEncoded: false) : ""
        return path.hasPrefix("/") && FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    // MARK: Tables

    /// The table as text a text view lays out in rows and columns.
    static func laidOut(_ table: Table, width: CGFloat) -> NSAttributedString {
        let grid = NSTextTable()
        grid.numberOfColumns = max(table.alignments.count, 1)
        grid.layoutAlgorithm = .automaticLayoutAlgorithm
        grid.collapsesBorders = true
        grid.hidesEmptyCells = false
        let result = NSMutableAttributedString()
        let widths = columnWidths(table, in: width)
        for (r, row) in table.rows.enumerated() {
            let hasBadge = row.contains(where: Badges.has)
            for (c, cell) in row.enumerated() {
                let block = NSTextTableBlock(table: grid, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
                block.setBorderColor(.separatorColor)
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setWidth(cellPadding, type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(cellPadding, type: .absoluteValueType, for: .padding, edge: .maxX)
                // Words beside a badge stand on the same line as its name, which has room above it.
                block.setWidth(hasBadge && !Badges.has(cell) ? 7 : 4, type: .absoluteValueType, for: .padding, edge: .minY)
                block.setWidth(4, type: .absoluteValueType, for: .padding, edge: .maxY)
                block.verticalAlignment = .topAlignment
                block.setContentWidth(floor(widths[c]) - 2 * cellPadding - 1, type: .absoluteValueType)
                if r == 0 { block.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06) }
                let style = NSMutableParagraphStyle()
                style.textBlocks = [block]
                switch table.alignments[c] {
                case .left: style.alignment = .left
                case .center: style.alignment = .center
                case .right: style.alignment = .right
                }
                let text = NSMutableAttributedString(attributedString: cell)
                // The last cell goes without, or an empty line follows the table; an empty one needs something in it.
                let isLast = r == table.rows.count - 1 && c == row.count - 1
                if !isLast || cell.length == 0 {
                    text.append(NSAttributedString(string: isLast ? "\u{00A0}" : "\n", attributes: [.font: NSFont.systemFont(ofSize: size - 1)]))
                }
                text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
                result.append(text)
            }
        }
        return result
    }

    private static let cellPadding: CGFloat = 7

    /// Every column gets room for its longest word, and the rest of the width goes to those with long cells.
    static func columnWidths(_ table: Table, in width: CGFloat) -> [CGFloat] {
        let least = leastWidths(table)
        let wishes = zip(table.alignments.indices, least).map { column, least in
            max(least, min(table.rows.map { ceil($0[column].size().width) }.max() ?? 0, 320) + 2 * cellPadding + 2)
        }
        let spare = width - least.reduce(0, +)
        guard spare > 0 else { return least }
        let wanted = zip(wishes, least).map { $0 - $1 }, total = wanted.reduce(0, +)
        // When every cell fits on one line, the columns share what's left over evenly.
        if total <= spare { return wishes.map { $0 + (spare - total) / CGFloat(max(wishes.count, 1)) } }
        return zip(least, wanted).map { $0 + spare * $1 / total }
    }

    /// The width below which words in the table would break: it scrolls sideways then.
    static func leastWidth(_ table: Table) -> CGFloat { leastWidths(table).reduce(0, +) + 1 }

    private static func leastWidths(_ table: Table) -> [CGFloat] {
        table.alignments.indices.map { column in
            let widest = table.rows.map { row -> CGFloat in
                let cell = row[column], text = cell.string as NSString
                var widest: CGFloat = 0, start = 0
                for word in cell.string.components(separatedBy: .whitespacesAndNewlines) {
                    let length = (word as NSString).length
                    if length > 0, start + length <= text.length {
                        let word = cell.attributedSubstring(from: NSRange(location: start, length: length)), width = ceil(word.size().width)
                        // A badge is shortened before the table gets wider for it.
                        widest = max(widest, Badges.has(word) ? min(width, 150) : width)
                    }
                    start += length + 1
                }
                // Room for a few words a line, so a long cell doesn't become a tall ribbon.
                return max(widest, min(ceil(cell.size().width), 84))
            }.max() ?? 0
            return min(widest, 260) + 2 * cellPadding + 2
        }
    }
}
