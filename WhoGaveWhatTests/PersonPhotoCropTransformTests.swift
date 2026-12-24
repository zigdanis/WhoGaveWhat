import CoreGraphics
import Testing

@testable import WhoGaveWhat

/// With the default layout the zoom bottoms out at 0.5, and the offset can reach 25 points
/// each way at zoom 1 and 75 at zoom 2.
struct PersonPhotoCropTransformTests {
    private let layout = Self.makeLayout(cropSide: 50)

    @Test func dragContinuesFromTheLastCommittedOffset() {
        var transform = PersonPhotoCropTransform()
        transform.drag(by: CGSize(width: 10, height: -4), in: layout)
        transform.endDrag()
        transform.drag(by: CGSize(width: 5, height: -3), in: layout)

        #expect(transform.offset == CGSize(width: 15, height: -7))
    }

    @Test func dragTranslationIsCumulativeWithinAGesture() {
        var transform = PersonPhotoCropTransform()
        transform.drag(by: CGSize(width: 10, height: -4), in: layout)
        transform.drag(by: CGSize(width: 12, height: -6), in: layout)

        #expect(transform.offset == CGSize(width: 12, height: -6))
    }

    @Test func dragStopsAtTheCropEdgeForTheCurrentZoom() {
        var transform = PersonPhotoCropTransform()
        transform.drag(by: CGSize(width: 1_000, height: -1_000), in: layout)
        #expect(transform.offset == CGSize(width: 25, height: -25))

        transform.magnify(by: 2, in: layout)
        transform.drag(by: CGSize(width: 1_000, height: -1_000), in: layout)
        #expect(transform.offset == CGSize(width: 75, height: -75))
    }

    @Test func pinchStopsAtTheMaximumAndTheLayoutMinimum() {
        var transform = PersonPhotoCropTransform()
        transform.magnify(by: 100, in: layout)
        #expect(transform.zoom == 6)

        transform.magnify(by: 0.01, in: layout)
        #expect(transform.zoom == 0.5)

        transform.magnify(by: 0.01, in: Self.makeLayout(cropSide: 75))
        #expect(transform.zoom == 0.75)
    }

    @Test func secondPinchMultipliesTheCommittedZoom() {
        var transform = PersonPhotoCropTransform()
        transform.magnify(by: 1.5, in: layout)
        transform.magnify(by: 2, in: layout)
        #expect(transform.zoom == 2)

        transform.endMagnify()
        transform.magnify(by: 1.5, in: layout)
        #expect(transform.zoom == 3)
    }

    @Test func zoomingOutPullsTheOffsetBackIn() {
        var transform = PersonPhotoCropTransform()
        transform.magnify(by: 2, in: layout)
        transform.endMagnify()
        transform.drag(by: CGSize(width: 75, height: -75), in: layout)
        transform.endDrag()
        transform.magnify(by: 0.5, in: layout)

        #expect(transform.offset == CGSize(width: 25, height: -25))
    }

    @Test func endingADragDoesNotCommitThePinchInProgress() {
        var transform = PersonPhotoCropTransform()
        transform.magnify(by: 2, in: layout)
        transform.endDrag()
        transform.magnify(by: 1.5, in: layout)

        #expect(transform.zoom == 1.5)
    }

    @Test func pinchEndingMidDragMovesTheStartOfTheDrag() {
        var transform = PersonPhotoCropTransform()
        transform.drag(by: CGSize(width: 10, height: -4), in: layout)
        transform.magnify(by: 2, in: layout)
        transform.endMagnify()
        transform.drag(by: CGSize(width: 12, height: -6), in: layout)

        #expect(transform.offset == CGSize(width: 22, height: -10))
    }

    @Test func fitRaisesTheZoomBeforeClampingTheOffset() {
        let imageSize = CGSize(width: 200, height: 100)
        let small = Self.makeLayout(cropSide: 50, imageSize: imageSize)
        let large = Self.makeLayout(cropSide: 75, imageSize: imageSize)
        var transform = PersonPhotoCropTransform()
        transform.magnify(by: 0.5, in: small)
        transform.endMagnify()
        transform.drag(by: CGSize(width: 25, height: 0), in: small)
        transform.endDrag()

        transform.fit(in: large)
        #expect(transform.zoom == 0.75)
        // At the old zoom the larger circle would only allow 12.5.
        #expect(transform.offset == CGSize(width: 25, height: 0))

        transform.magnify(by: 2, in: large)
        #expect(transform.zoom == 1.5)
    }

    @Test func fitClampsAndCommitsTheOffset() {
        let large = Self.makeLayout(cropSide: 80)
        var transform = PersonPhotoCropTransform()
        transform.drag(by: CGSize(width: 25, height: -25), in: layout)
        transform.endDrag()

        transform.fit(in: large)
        #expect(transform.offset == CGSize(width: 10, height: -10))

        transform.drag(by: CGSize(width: -5, height: 5), in: large)
        #expect(transform.offset == CGSize(width: 5, height: -5))
    }

    /// A 100-point square viewport with the crop square in its center.
    private static func makeLayout(
        cropSide: CGFloat,
        imageSize: CGSize = CGSize(width: 100, height: 100)
    ) -> PersonPhotoCropLayout {
        PersonPhotoCropLayout(
            viewportSize: CGSize(width: 100, height: 100),
            imageSize: imageSize,
            cropRect: CGRect(x: 50 - cropSide / 2, y: 50 - cropSide / 2, width: cropSide, height: cropSide)
        )
    }
}
