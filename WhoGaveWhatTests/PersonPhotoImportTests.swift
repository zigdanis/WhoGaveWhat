import Foundation
import Testing
import UIKit

@testable import WhoGaveWhat

@MainActor
struct PersonPhotoImportTests {
    /// Picks photos by name, as the picker does, and writes down every failure.
    @MainActor
    private final class Editor {
        let photos = PersonPhotoImport<String>()
        private(set) var failures: [CocoaError.Code?] = []
        private(set) var wasLoadingDuringFailure: Bool?
        private(set) var selectionDuringFailure: String?

        func pick(_ item: String?, data: @escaping @MainActor (String) async throws -> Data?) {
            photos.selection = item
            photos.load(item, data: data) { error in
                self.failures.append((error as? CocoaError)?.code)
                self.wasLoadingDuringFailure = self.photos.isLoading
                self.selectionDuringFailure = self.photos.selection
            }
        }
    }

    /// Photo data that arrives only when the test says so.
    @MainActor
    private final class SlowPhoto {
        private var continuation: CheckedContinuation<Data?, Never>?
        private var result: Data??

        func data() async -> Data? {
            if let result { return result }
            return await withCheckedContinuation { continuation = $0 }
        }

        func arrive(_ data: Data?) {
            result = .some(data)
            continuation?.resume(returning: data)
            continuation = nil
        }
    }

    private static func photo(width: CGFloat) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: 10), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: 10))
        }
        return try #require(image.pngData())
    }

    @Test func aPickedPhotoOpensTheCrop() async throws {
        let editor = Editor()
        let photo = try Self.photo(width: 20)

        editor.pick("beach") { _ in photo }
        #expect(editor.photos.isLoading)
        #expect(editor.photos.cropSession == nil)
        await editor.photos.task?.value

        #expect(editor.photos.cropSession?.image.size.width == 20)
        #expect(!editor.photos.isLoading)
        #expect(editor.photos.selection == "beach")
        #expect(editor.failures.isEmpty)
    }

    @Test func aLaterPickWinsOverASlowOne() async throws {
        let editor = Editor()
        let slow = SlowPhoto()
        let second = try Self.photo(width: 30)

        editor.pick("slow") { _ in await slow.data() }
        let slowLoad = try #require(editor.photos.task)
        editor.pick("second") { _ in second }
        #expect(slowLoad.isCancelled)
        await editor.photos.task?.value
        slow.arrive(try Self.photo(width: 20))
        await slowLoad.value

        #expect(editor.photos.cropSession?.image.size.width == 30)
        #expect(editor.photos.selection == "second")
        #expect(editor.failures.isEmpty)
    }

    /// The picker writes its selection before the sheet hears of the change.
    @Test func aLoadIsStaleAsSoonAsTheSelectionMovesOn() async throws {
        let editor = Editor()
        let slow = SlowPhoto()

        editor.pick("slow") { _ in await slow.data() }
        editor.photos.selection = "next"
        slow.arrive(nil)
        await editor.photos.task?.value

        #expect(editor.photos.cropSession == nil)
        #expect(editor.photos.isLoading)
        #expect(editor.photos.selection == "next")
        #expect(editor.failures.isEmpty)
    }

    @Test func discardingMidLoadIsSilent() async throws {
        let editor = Editor()
        let slow = SlowPhoto()

        editor.pick("beach") { _ in await slow.data() }
        let load = try #require(editor.photos.task)
        editor.photos.discard()
        #expect(load.isCancelled)
        #expect(!editor.photos.isLoading)
        #expect(editor.photos.selection == nil)
        slow.arrive(try Self.photo(width: 20))
        await load.value

        #expect(editor.photos.cropSession == nil)
        #expect(editor.failures.isEmpty)
    }

    @Test func stoppingMidLoadIsSilentAndKeepsTheSelection() async throws {
        let editor = Editor()
        let slow = SlowPhoto()

        editor.pick("beach") { _ in await slow.data() }
        let load = try #require(editor.photos.task)
        editor.photos.stop()
        #expect(load.isCancelled)
        #expect(!editor.photos.isLoading)
        slow.arrive(nil)
        await load.value

        #expect(editor.photos.selection == "beach")
        #expect(editor.photos.cropSession == nil)
        #expect(!editor.photos.isLoading)
        #expect(editor.failures.isEmpty)
    }

    @Test(arguments: [nil, Data("not a photo".utf8)])
    func anUnreadablePhotoFailsOnceAndCanBePickedAgain(data: Data?) async {
        let editor = Editor()

        editor.pick("broken") { _ in data }
        await editor.photos.task?.value

        #expect(editor.failures == [.fileReadCorruptFile])
        // The failure is reported while the photo still counts as loading and selected.
        #expect(editor.wasLoadingDuringFailure == true)
        #expect(editor.selectionDuringFailure == "broken")
        #expect(!editor.photos.isLoading)
        #expect(editor.photos.selection == nil)
        #expect(editor.photos.cropSession == nil)

        // The picker's change to nil comes back as one more load.
        editor.pick(nil) { _ in data }
        #expect(editor.photos.task == nil)
        #expect(!editor.photos.isLoading)
        #expect(editor.failures.count == 1)
    }

    @Test func aLoadErrorIsPassedOn() async {
        let editor = Editor()

        editor.pick("offline") { _ in throw CocoaError(.fileReadNoPermission) }
        await editor.photos.task?.value

        #expect(editor.failures == [.fileReadNoPermission])
        #expect(editor.photos.selection == nil)
    }

    @Test func aCancellationIsNotAFailure() async {
        let editor = Editor()

        editor.pick("beach") { _ in throw CancellationError() }
        await editor.photos.task?.value

        #expect(editor.failures.isEmpty)
        #expect(!editor.photos.isLoading)
        #expect(editor.photos.selection == "beach")
    }

    @Test func finishingTheCropClearsTheSelectionAndTheSession() async throws {
        let editor = Editor()
        let photo = try Self.photo(width: 20)
        editor.pick("beach") { _ in photo }
        await editor.photos.task?.value
        #expect(editor.photos.cropSession != nil)

        editor.photos.finishCrop()

        #expect(editor.photos.cropSession == nil)
        #expect(editor.photos.selection == nil)
    }
}
