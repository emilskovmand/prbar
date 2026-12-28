import AppKit
import SwiftUI

/// The images shown large over the Agents window, and which of them you're looking at.
final class ImageViewer: ObservableObject {
    static let shared = ImageViewer()

    @Published private(set) var images: [URL] = []
    @Published private(set) var index = 0

    var isShown: Bool { !images.isEmpty }
    var current: URL? { images.indices.contains(index) ? images[index] : nil }

    func show(_ image: URL, among images: [URL]) {
        self.images = images.contains(image) ? images : [image]
        index = self.images.firstIndex(of: image) ?? 0
    }

    func move(_ step: Int) { index = min(max(index + step, 0), max(images.count - 1, 0)) }

    func close() { images = [] }
}

/// An image over the whole window. Esc, ✕ or a click next to it goes back to what was there before.
struct ImageOverlay: View {
    @ObservedObject var viewer: ImageViewer

    var body: some View {
        if let file = viewer.current {
            ZStack(alignment: .top) {
                ZoomableImage(file: file) { viewer.close() }
                    .id(file)
                HStack(spacing: 14) {
                    if viewer.images.count > 1 {
                        button("chevron.left", "Previous image (←)") { viewer.move(-1) }.disabled(viewer.index == 0)
                        Text("\(viewer.index + 1) of \(viewer.images.count)").font(.system(size: 12, weight: .medium).monospacedDigit())
                        button("chevron.right", "Next image (→)") { viewer.move(1) }.disabled(viewer.index == viewer.images.count - 1)
                    }
                    Spacer()
                    button("xmark", "Close (Esc)") { viewer.close() }
                }
                .foregroundStyle(.white)
                .padding(16)
            }
            .background(Color.black.opacity(0.86))
            .background(ViewerKeys(viewer: viewer))
            .contextMenu { ImageMenu(file: file) }
            .accessibilityAddTraits(.isModal)
        }
    }

    private func button(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(0.16)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// What the right-click menu offers for an image.
struct ImageMenu: View {
    let file: URL

    var body: some View {
        Button("Copy Image") {
            guard let image = NSImage(contentsOf: file) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
        }
        Button("Open in Preview") { NSWorkspace.shared.open(file) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }
}

/// An image you can click to see large, with the others it belongs to.
struct Thumbnail: View {
    let file: URL
    let among: [URL]
    let height: CGFloat

    var body: some View {
        Button { ImageViewer.shared.show(file, among: among) } label: {
            ShotImage(shot: T3Work.Shot(path: file.path, at: nil), pixels: Int(height * 4))
                .frame(height: height)
                .frame(minWidth: 40)
                .background(Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.15)))
        }
        .buttonStyle(.plain)
        .contextMenu { ImageMenu(file: file) }
        .help("See it large")
        .accessibilityLabel("Image")
    }
}

/// Takes the keys while an image is shown, before anything underneath, and gives the cursor back after.
private struct ViewerKeys: NSViewRepresentable {
    let viewer: ImageViewer

    final class KeyView: NSView {
        weak var viewer: ImageViewer?
        private var monitor: Any?
        private weak var before: NSResponder?
        private weak var shownIn: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard let window else {
                if let before { shownIn?.makeFirstResponder(before) }
                return
            }
            shownIn = window
            before = window.firstResponder
            window.makeFirstResponder(nil)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let viewer = self.viewer, viewer.isShown, event.window === self.window,
                      event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return event }
                switch event.keyCode {
                case 53: viewer.close()
                case 123: viewer.move(-1)
                case 124: viewer.move(1)
                default: break
                }
                // Nothing reaches the text box or the view underneath.
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.viewer = viewer
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) { view.viewer = viewer }
}

/// Fits the image to begin with. Pinch or turn the mouse wheel to zoom, scroll or drag to move around, and
/// double-click for its actual size and back.
private struct ZoomableImage: NSViewRepresentable {
    let file: URL
    let close: () -> Void

    /// Leaves the mouse to the scroll view, also next to the image.
    final class ImageView: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// Keeps an image that's smaller than the window in the middle.
    final class CenteringClip: NSClipView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var bounds = super.constrainBoundsRect(proposed)
            guard let document = documentView else { return bounds }
            if document.frame.width < bounds.width { bounds.origin.x = (document.frame.width - bounds.width) / 2 }
            if document.frame.height < bounds.height { bounds.origin.y = (document.frame.height - bounds.height) / 2 }
            return bounds
        }
    }

    final class ScrollView: NSScrollView {
        var close: () -> Void = {}
        /// One image pixel on one screen pixel.
        var actual: CGFloat { 1 / (window?.backingScaleFactor ?? 2) }
        private var fitted = true
        private var dragStart: (mouse: NSPoint, origin: NSPoint)?
        private var dragged = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            // The scrollers still work; everything else is for moving, zooming and closing.
            let hit = super.hitTest(point)
            return hit is NSScroller ? hit : frame.contains(point) ? self : nil
        }

        var fit: CGFloat {
            guard let size = documentView?.frame.size, size.width > 0, size.height > 0 else { return 1 }
            let room = NSSize(width: max(bounds.width - 48, 1), height: max(bounds.height - 110, 1))
            return min(room.width / size.width, room.height / size.height, 1)
        }

        override func layout() {
            super.layout()
            minMagnification = min(fit, actual) * 0.5
            maxMagnification = 8
            if fitted, abs(magnification - fit) > 0.0001 { magnification = fit }
        }

        override func magnify(with event: NSEvent) {
            fitted = false
            super.magnify(with: event)
        }

        override func scrollWheel(with event: NSEvent) {
            // A mouse wheel has nothing better to do than zoom; a trackpad scrolls, and pinches to zoom.
            guard !event.hasPreciseScrollingDeltas, let document = documentView else { return super.scrollWheel(with: event) }
            fitted = false
            setMagnification(magnification * pow(1.1, event.scrollingDeltaY), centeredAt: document.convert(event.locationInWindow, from: nil))
        }

        override func mouseDown(with event: NSEvent) {
            dragStart = (event.locationInWindow, contentView.bounds.origin)
            dragged = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let dragStart else { return }
            let dx = event.locationInWindow.x - dragStart.mouse.x, dy = event.locationInWindow.y - dragStart.mouse.y
            if hypot(dx, dy) > 3 { dragged = true }
            contentView.scroll(to: contentView.constrainBoundsRect(NSRect(
                origin: NSPoint(x: dragStart.origin.x - dx / magnification, y: dragStart.origin.y - dy / magnification), size: contentView.bounds.size)).origin)
            reflectScrolledClipView(contentView)
        }

        override func mouseUp(with event: NSEvent) {
            guard !dragged, let document = documentView else { return }
            let point = document.convert(event.locationInWindow, from: nil)
            guard document.bounds.contains(point) else { return close() }
            guard event.clickCount == 2 else { return }
            fitted.toggle()
            // A sharp screenshot can be shown larger than its actual size already; closer is what you want then.
            setMagnification(fitted ? fit : actual > fit * 1.2 ? actual : fit * 2.5, centeredAt: point)
        }

        override var acceptsFirstResponder: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    func makeNSView(context: Context) -> ScrollView {
        let scroll = ScrollView()
        let image = NSImage(contentsOf: file) ?? NSImage()
        // In pixels, so zoom doesn't depend on the resolution the file claims.
        let pixels = image.representations.map { NSSize(width: $0.pixelsWide, height: $0.pixelsHigh) }.max { $0.width < $1.width }
        if let pixels, pixels.width > 0 { image.size = pixels }
        let view = ImageView(image: image)
        view.imageScaling = .scaleNone
        view.setFrameSize(image.size)
        view.unregisterDraggedTypes()
        scroll.contentView = CenteringClip()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.allowsMagnification = true
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.close = close
        scroll.setAccessibilityLabel("Image \(file.lastPathComponent)")
        return scroll
    }

    func updateNSView(_ scroll: ScrollView, context: Context) { scroll.close = close }
}
