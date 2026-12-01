import SwiftUI
import AppKit

/// How the detail photo is scaled.
enum ZoomMode: Equatable {
    /// Whole photo visible; re-fits when the view is resized.
    case fit
    /// One image pixel per screen pixel, to judge focus.
    case actual
    /// Whatever the user pinched to.
    case custom
}

/// Detail photo that can be zoomed (pinch, double-click, `ZoomMode`) and panned (drag, scroll).
///
/// Shows the cached 2400 px preview immediately, then swaps in the full-resolution
/// decode so 100 % really shows the original pixels.
struct ZoomableImage: View {
    let url: URL
    @Binding var zoom: ZoomMode
    @State private var loaded: LoadedImage?

    var body: some View {
        ZoomableImageView(url: url, loaded: loaded, zoom: $zoom)
            .task(id: url) {
                let size = await Task.detached { ImageTools.orientedPixelSize(of: url) }.value
                guard let preview = await ImageTools.load(url, maxPixel: 2400), !Task.isCancelled else { return }
                let pixelSize = size ?? preview.size
                loaded = LoadedImage(url: url, image: preview, pixelSize: pixelSize)

                let longest = Int(max(pixelSize.width, pixelSize.height))
                guard longest > 2400,
                      let full = await ImageTools.loadFull(url, longestSide: longest),
                      !Task.isCancelled
                else { return }
                loaded = LoadedImage(url: url, image: full, pixelSize: pixelSize)
            }
    }
}

struct LoadedImage {
    let url: URL
    let image: NSImage
    /// Size of the original in pixels, after EXIF orientation.
    let pixelSize: CGSize
}

private struct ZoomableImageView: NSViewRepresentable {
    let url: URL
    let loaded: LoadedImage?
    @Binding var zoom: ZoomMode

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ZoomScrollView {
        let scrollView = ZoomScrollView()
        scrollView.contentView = CenteringClipView()
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.allowsMagnification = true

        let imageView = PannableImageView()
        imageView.imageScaling = .scaleAxesIndependently
        imageView.frame = .zero
        scrollView.documentView = imageView

        let coordinator = context.coordinator
        imageView.onDoubleClick = { [weak coordinator] point in
            coordinator?.toggleZoom(at: point)
        }
        NotificationCenter.default.addObserver(
            coordinator,
            selector: #selector(Coordinator.didEndMagnify),
            name: NSScrollView.didEndLiveMagnifyNotification,
            object: scrollView
        )
        return scrollView
    }

    func updateNSView(_ scrollView: ZoomScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.zoom = $zoom
        guard let imageView = scrollView.documentView as? PannableImageView else { return }

        // Until the new photo's preview arrives, the previous one stays on screen.
        if let loaded, loaded.url == url {
            if coordinator.url != url {
                coordinator.url = url
                coordinator.applied = nil
                imageView.image = loaded.image
                imageView.frame = NSRect(origin: .zero, size: loaded.pixelSize)
            } else if imageView.image !== loaded.image {
                imageView.image = loaded.image
            }
        }

        scrollView.fitsOnResize = zoom == .fit
        guard coordinator.url != nil, coordinator.applied != zoom else { return }
        switch zoom {
        case .fit:
            scrollView.fit()
        case .actual:
            let visible = scrollView.contentView.bounds
            let center = coordinator.pendingCenter ?? NSPoint(x: visible.midX, y: visible.midY)
            scrollView.setMagnification(scrollView.actualSizeMagnification, centeredAt: center)
        case .custom:
            break
        }
        coordinator.pendingCenter = nil
        coordinator.applied = zoom
    }

    static func dismantleNSView(_ scrollView: ZoomScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject {
        var zoom: Binding<ZoomMode>?
        var url: URL?
        var applied: ZoomMode?
        var pendingCenter: NSPoint?

        func toggleZoom(at point: NSPoint) {
            guard let zoom else { return }
            if zoom.wrappedValue == .fit {
                pendingCenter = point
                zoom.wrappedValue = .actual
            } else {
                zoom.wrappedValue = .fit
            }
        }

        @objc func didEndMagnify() {
            applied = .custom
            zoom?.wrappedValue = .custom
        }
    }
}

final class ZoomScrollView: NSScrollView {
    var fitsOnResize = true

    /// Magnification at which one image pixel covers one physical screen pixel.
    var actualSizeMagnification: CGFloat {
        1 / (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }

    func fit() {
        guard let document = documentView,
              document.bounds.width > 0, document.bounds.height > 0,
              contentSize.width > 0, contentSize.height > 0
        else { return }
        let scale = min(contentSize.width / document.bounds.width,
                        contentSize.height / document.bounds.height)
        minMagnification = min(scale, actualSizeMagnification)
        maxMagnification = max(actualSizeMagnification * 8, scale)
        magnification = scale
    }

    override func layout() {
        super.layout()
        if fitsOnResize { fit() }
    }
}

/// Keeps the photo centered when it is smaller than the visible area.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView else { return rect }
        if rect.width > document.frame.width {
            rect.origin.x = (document.frame.width - rect.width) / 2
        }
        if rect.height > document.frame.height {
            rect.origin.y = (document.frame.height - rect.height) / 2
        }
        return rect
    }
}

/// Image view that pans its scroll view by dragging and reports double-clicks.
final class PannableImageView: NSImageView {
    var onDoubleClick: ((NSPoint) -> Void)?
    private var lastDrag: NSPoint?

    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?(convert(event.locationInWindow, from: nil))
            return
        }
        lastDrag = event.locationInWindow
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let last = lastDrag,
              let scrollView = enclosingScrollView
        else { return }
        let clip = scrollView.contentView
        let point = event.locationInWindow
        let scale = scrollView.magnification
        var origin = clip.bounds.origin
        origin.x -= (point.x - last.x) / scale
        origin.y -= (point.y - last.y) / scale
        let constrained = clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size))
        clip.scroll(to: constrained.origin)
        scrollView.reflectScrolledClipView(clip)
        lastDrag = point
    }

    override func mouseUp(with event: NSEvent) {
        if lastDrag != nil { NSCursor.pop() }
        lastDrag = nil
    }
}
