import SwiftUI

/// Cards in as many equal columns as fit, each row as tall as its tallest card. SwiftUI's lazy grid prepares
/// cards ahead of time, and could get stuck doing that over and over, which froze the window. There are only
/// ever a few cards, so these are simply all laid out.
struct CardGrid: Layout {
    var least: CGFloat = 430
    var spacing: CGFloat = 18
    var rowSpacing: CGFloat

    private func columns(in width: CGFloat) -> (count: Int, width: CGFloat) {
        let count = max(1, Int((width + spacing) / (least + spacing)))
        return (count, max(0, (width - CGFloat(count - 1) * spacing) / CGFloat(count)))
    }

    private func rowHeights(_ subviews: Subviews, _ columns: (count: Int, width: CGFloat)) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: columns.count).map { start in
            subviews[start..<min(start + columns.count, subviews.count)].map { $0.sizeThatFits(.init(width: columns.width, height: nil)).height }.max() ?? 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? least
        guard !subviews.isEmpty else { return CGSize(width: width, height: 0) }
        let rows = rowHeights(subviews, columns(in: width))
        return CGSize(width: width, height: rows.reduce(0, +) + CGFloat(rows.count - 1) * rowSpacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columns(in: bounds.width)
        var y = bounds.minY
        for (row, height) in rowHeights(subviews, columns).enumerated() {
            for column in 0..<columns.count where row * columns.count + column < subviews.count {
                subviews[row * columns.count + column].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (columns.width + spacing), y: y),
                                                             proposal: .init(width: columns.width, height: nil))
            }
            y += height + rowSpacing
        }
    }
}
