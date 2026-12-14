import Foundation

/// Follows a JSON-lines file that is only appended to: each read returns the complete lines written
/// since the last one, at most `limit` bytes at a time, so a huge transcript is caught up with over
/// several polls instead of in one long read.
struct LineReader {
    let url: URL
    private(set) var offset: UInt64 = 0
    /// A line longer than `limit` is skipped: its start was consumed, so its rest is dropped too.
    private var skippingLine = false

    init(url: URL) {
        self.url = url
    }

    struct Read {
        var lines: [Data] = []
        /// The file got shorter, so it was rewritten and everything learned from it before is stale.
        var restarted = false
        /// More was written than `limit`; read again for the rest.
        var more = false
    }

    /// Nil when the file can't be opened.
    mutating func read(limit: Int = 8 << 20) -> Read? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var result = Read()
        let size = (try? handle.seekToEnd()) ?? 0
        if size < offset {
            offset = 0
            skippingLine = false
            result.restarted = true
        }
        guard size > offset else { return result }
        try? handle.seek(toOffset: offset)
        guard var chunk = try? handle.read(upToCount: limit), !chunk.isEmpty else { return result }
        result.more = offset + UInt64(chunk.count) < size

        if skippingLine {
            guard let end = chunk.firstIndex(of: Self.newline) else {
                offset += UInt64(chunk.count)
                return result
            }
            offset += UInt64(chunk.distance(from: chunk.startIndex, to: end) + 1)
            chunk = chunk[chunk.index(after: end)...]
            skippingLine = false
        }

        // Only complete lines; a partial last line is picked up next time, unless it alone fills the limit.
        guard let lastNewline = chunk.lastIndex(of: Self.newline) else {
            if result.more {
                offset += UInt64(chunk.count)
                skippingLine = true
            }
            return result
        }
        let complete = chunk[chunk.startIndex...lastNewline]
        offset += UInt64(complete.count)
        result.lines = complete.split(separator: Self.newline).map { Data($0) }
        return result
    }

    private static let newline = UInt8(ascii: "\n")
}
