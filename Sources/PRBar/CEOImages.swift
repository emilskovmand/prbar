import AppKit
import ImageIO
import UniformTypeIdentifiers

/// The images you share with the CEO. They're kept as files, so an agent on this Mac can open one when the
/// CEO passes on its path.
struct CEOImages {
    let folder: URL

    /// Types Claude reads as they are; the rest are saved as PNG.
    private static let sendable: [UTType: String] = [.png: "png", .jpeg: "jpg", .gif: "gif", .webP: "webp"]
    /// Claude scales larger images down itself, so more pixels only make the message slower.
    private static let sentPixels = 2000

    /// Saves an image, or gives nil when `data` isn't one.
    func save(_ data: Data) throws -> URL? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) else { return nil }
        var data = data
        var ending = Self.sendable[type]
        if ending == nil {
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
            data = png
            ending = "png"
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)", timeZone: .current, calendar: .current))
        let file = folder.appendingPathComponent("\(stamp)-\(UUID().uuidString.prefix(8)).\(ending ?? "png")")
        try data.write(to: file, options: .atomic)
        return file
    }

    /// The image as Claude gets it: a content block with the picture itself.
    static func block(for file: URL) -> [String: Any]? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: sentPixels,
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: image)
        var type = "image/png"
        var data = bitmap.representation(using: .png, properties: [:])
        // Photos are much smaller as JPEG, and Claude takes at most 5 MB.
        if (data?.count ?? 0) > 2_000_000 {
            type = "image/jpeg"
            data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
        }
        guard let data else { return nil }
        return ["type": "image", "source": ["type": "base64", "media_type": type, "data": data.base64EncodedString()]]
    }

    /// The images on a pasteboard: image files, or else a picture. Nil when it's text that only comes with
    /// a picture of itself, which should paste as text.
    static func images(on pasteboard: NSPasteboard) -> [Data]? {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]) as? [URL] ?? []
        if !files.isEmpty { return files.compactMap { try? Data(contentsOf: $0) } }
        guard let picture = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) else { return nil }
        // Browsers put the picture's address next to it.
        if let text = pasteboard.string(forType: .string), !text.isEmpty, URL(string: text)?.scheme == nil { return nil }
        return [picture]
    }
}
