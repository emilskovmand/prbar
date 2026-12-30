import Foundation

/// Takes a before and after out of a message, for an agent that didn't hand one over: pictures that say
/// "before" and "after", or a table with those columns. Anything less clear is left alone.
enum ProofFinder {
    private enum Moment { case before, after, both }

    /// Which of the two a label is about. Danish too, since a label often quotes the app.
    private static func moment(_ label: String) -> Moment? {
        func has(_ words: String) -> Bool { label.range(of: "(?i)(^|[^\\p{L}])(\(words))([^\\p{L}]|$)", options: .regularExpression) != nil }
        let before = has("before|før"), after = has("after|now|efter|nu")
        return before && after ? .both : before ? .before : after ? .after : nil
    }

    private struct Found {
        var pr: String?
        var change: String
        var pair: ProofFile.Pair
    }

    /// The proofs in a message, one for each pull request it's about.
    static func proofs(in message: String) -> [ProofFile] {
        var found: [Found] = []
        var heading = "", lead = "", said = "", inCode = false
        var pr: String?
        /// A "before" picture that waits for its "after".
        var waiting: (path: String, caption: String)?
        var columns: (before: Int, after: Int)?

        func title(_ fallback: String = "") -> String { [lead, heading, fallback].first { !$0.isEmpty } ?? "Before and after" }

        for line in message.components(separatedBy: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inCode.toggle() }
            guard !inCode, !line.isEmpty else { continue }

            if line.hasPrefix("#") {
                (heading, lead, pr, waiting, columns) = (plain(line).replacing(#/^\d+\.\s+/#, with: ""), "", number(in: line), nil, nil)
                continue
            }
            if line.hasPrefix("|") {
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "| ")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ $0.range(of: "^:?-+:?$", options: .regularExpression) != nil }) { continue }
                // An empty first heading goes with the bars around it.
                let all = line.hasPrefix("| |") || line.hasPrefix("||") ? [""] + cells : cells
                if let columns {
                    guard all.count > max(columns.before, columns.after) else { continue }
                    let before = plain(all[columns.before]), after = plain(all[columns.after])
                    guard !before.isEmpty, !after.isEmpty else { continue }
                    let label = min(columns.before, columns.after) > 0 ? plain(all[0]) : ""
                    let own = number(in: line)
                    found.append(Found(pr: own ?? pr, change: own == nil ? title(label) : label.ifEmpty(title()),
                                       pair: .init(before: side(before, label), after: side(after, label))))
                } else {
                    let moments = all.map(moment)
                    if let before = moments.firstIndex(of: .before), let after = moments.firstIndex(of: .after) { columns = (before, after) }
                    // Rows of another table aren't compared.
                    else { columns = nil }
                }
                continue
            }
            columns = nil

            let pictures = line.matches(of: #/!\[([^\]]*)\]\((/[^)\n]+)\)/#)
            guard !pictures.isEmpty else {
                if line.hasPrefix("**"), moment(line) == nil { lead = plain(line) }
                said = plain(line)
                if let own = number(in: line) { pr = own }
                continue
            }
            for picture in pictures {
                let alt = String(picture.1), path = String(picture.2)
                switch moment(alt) ?? moment(said) {
                case .both:
                    found.append(Found(pr: pr, change: title(plain(alt)), pair: .init(picture: path)))
                case .before:
                    waiting = (path, plain(alt))
                case .after:
                    guard let before = waiting else { continue }
                    found.append(Found(pr: pr, change: title(plain(alt)), pair: .init(before: .init(image: before.path, caption: before.caption),
                                                                                      after: .init(image: path, caption: plain(alt)))))
                    waiting = nil
                case nil: break
                }
            }
        }

        // Pictures say more than a table about the same.
        var order: [String?] = []
        for one in found where !order.contains(one.pr) { order.append(one.pr) }
        return order.map { pr in
            let mine = found.filter { $0.pr == pr }
            let sorted = mine.filter { $0.pair.picture != nil || $0.pair.before?.image != nil } + mine.filter { $0.pair.picture == nil && $0.pair.before?.image == nil }
            var file = ProofFile()
            file.change = String(sorted[0].change.prefix(150))
            file.pr = pr
            (file.before, file.after, file.picture) = (sorted[0].pair.before, sorted[0].pair.after, sorted[0].pair.picture)
            file.more = sorted.count > 1 ? sorted.dropFirst().map(\.pair) : nil
            file.found = true
            return file
        }
    }

    private static func side(_ text: String, _ label: String) -> ProofFile.Side {
        let isNumber = text.count <= 10 && text.first?.isNumber == true
        return .init(text: isNumber ? nil : text, number: isNumber ? text : nil, caption: label.isEmpty ? nil : String(label.prefix(120)))
    }

    private static func number(in text: String) -> String? {
        let addresses = Set(text.matches(of: #/github\.com/([\w.-]+/[\w.-]+)/pull/(\d+)/#).map { "\($0.1.lowercased())#\($0.2)" })
        // A line about several doesn't say which one the pictures belong to.
        return addresses.count == 1 ? addresses.first : nil
    }

    private static func plain(_ text: String) -> String {
        text.replacing(#/!?\[([^\]]*)\]\([^)]*\)/#) { $0.1 }
            .replacing(#/^[#>\s]+|\*\*|`/#, with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " :"))
    }
}
