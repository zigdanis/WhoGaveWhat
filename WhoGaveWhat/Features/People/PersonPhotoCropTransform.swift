import CoreGraphics

/// The pan and zoom of a person photo under the crop circle. Each gesture continues from the values
/// committed when the last one ended, and the photo always covers the circle.
struct PersonPhotoCropTransform {
    static let maximumZoom: CGFloat = 6

    private(set) var zoom: CGFloat = 1
    private(set) var offset = CGSize.zero
    private var committedZoom: CGFloat = 1
    private var committedOffset = CGSize.zero

    /// `translation` is measured from the start of the gesture.
    mutating func drag(by translation: CGSize, in layout: PersonPhotoCropLayout) {
        offset = layout.clampedOffset(
            CGSize(
                width: committedOffset.width + translation.width,
                height: committedOffset.height + translation.height
            ),
            zoom: zoom
        )
    }

    mutating func endDrag() {
        committedOffset = offset
    }

    /// `magnification` is measured from the start of the gesture.
    mutating func magnify(by magnification: CGFloat, in layout: PersonPhotoCropLayout) {
        zoom = Self.clampedZoom(committedZoom * magnification, in: layout)
        offset = layout.clampedOffset(offset, zoom: zoom)
    }

    mutating func endMagnify() {
        committedZoom = zoom
        committedOffset = offset
    }

    mutating func fit(in layout: PersonPhotoCropLayout) {
        // Unfolding or rotating can enlarge the circle past the zoomed-out photo, so the zoom
        // is clamped to the new minimum before the offset.
        zoom = Self.clampedZoom(zoom, in: layout)
        committedZoom = zoom
        offset = layout.clampedOffset(offset, zoom: zoom)
        committedOffset = offset
    }

    private static func clampedZoom(_ proposed: CGFloat, in layout: PersonPhotoCropLayout) -> CGFloat {
        min(maximumZoom, max(layout.minimumZoom, proposed))
    }
}
