import Foundation
import Observation

/// The one picked photo a person editor loads at a time: a selection, then its data, then a crop session. It
/// owns that lifecycle; the cropped photo and what a failure shows are up to the caller. A load that was
/// replaced, discarded or stopped ends without a word. `Item` is what the photo picker selects.
@MainActor
@Observable
final class PersonPhotoImport<Item: Equatable> {
    /// The picker's selection. The caller calls `load` whenever it changes, including to nil.
    var selection: Item?
    /// The loaded photo waiting to be cropped.
    var cropSession: PersonPhotoCropSession?
    private(set) var isLoading = false

    /// The running load or the last one that finished, for tests to await; nil once it was discarded or stopped.
    /// Like `loadID`, it only does bookkeeping between loads, so no view has to follow it.
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    @ObservationIgnored private var loadID = UUID()

    /// Loads `item` instead of whatever was loading, and opens a crop session with it; nil only stops the load.
    /// `onFailure` gets the error of a photo that could not be read, before the selection clears so that the same
    /// photo can be picked again.
    func load(
        _ item: Item?,
        data: @escaping @MainActor (Item) async throws -> Data?,
        onFailure: @escaping @MainActor (Error) -> Void
    ) {
        stop()
        guard let item else { return }
        let id = loadID
        isLoading = true
        task = Task {
            defer {
                if isCurrent(id, item) { isLoading = false }
            }
            do {
                guard let data = try await data(item),
                    let image = PersonPhotoImageProcessor.normalizedImage(from: data),
                    !Task.isCancelled
                else { throw CocoaError(.fileReadCorruptFile) }
                guard isCurrent(id, item) else { return }
                cropSession = PersonPhotoCropSession(image: image)
            } catch is CancellationError {
                return
            } catch {
                // A photo removed or replaced mid-load is not a failure; only the current load reports.
                guard !Task.isCancelled, isCurrent(id, item) else { return }
                onFailure(error)
                isLoading = false
                selection = nil
            }
        }
    }

    /// Ends the crop, whether it was confirmed or cancelled.
    func finishCrop() {
        selection = nil
        cropSession = nil
    }

    /// Drops the picked photo along with its load.
    func discard() {
        stop()
        selection = nil
    }

    /// Stops the load, and leaves the selection and an open crop session alone.
    func stop() {
        task?.cancel()
        task = nil
        loadID = UUID()
        isLoading = false
    }

    /// The picker may already have written a new selection that `load` has not been called with yet, so the load's
    /// own identity is not enough.
    private func isCurrent(_ id: UUID, _ item: Item) -> Bool {
        loadID == id && selection == item
    }
}
