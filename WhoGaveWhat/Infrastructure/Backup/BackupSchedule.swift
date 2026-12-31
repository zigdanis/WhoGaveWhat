import UIKit

/// When the iCloud backup is written: once changes stop for a moment, or right away, and never twice at once.
/// `write` makes one pass over the journal as it is at that moment. Agent access paces its syncs the same way.
@MainActor
final class BackupSchedule {
    private let debounce: Duration
    private let write: @MainActor () async -> Void
    private let onFinish: @MainActor () -> Void
    private var pending: Task<Void, Never>?
    private var needsAnotherPass = false
    private var running: Task<Void, Never>?

    /// - Parameter onFinish: Runs when writing stops, once however many calls joined it.
    init(
        debounce: Duration,
        write: @escaping @MainActor () async -> Void,
        onFinish: @escaping @MainActor () -> Void
    ) {
        self.debounce = debounce
        self.write = write
        self.onFinish = onFinish
    }

    /// Writes once the changes stop for a moment.
    func writeAfterPause() {
        pending?.cancel()
        pending = Task { [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            await self?.writeNow()
        }
    }

    /// Drops the write waiting for its pause and says whether one was scheduled since the last cancel, even
    /// if it has already run. A write already running goes on.
    @discardableResult
    func cancelPending() -> Bool {
        guard let pending else { return false }
        pending.cancel()
        self.pending = nil
        return true
    }

    /// The app is going to the background: writes what waits for its pause now and lets a running write end, with time
    /// from the system to finish.
    func flushInBackground(taskName: String) {
        let hasPending = cancelPending()
        guard hasPending || running != nil else { return }
        let application = UIApplication.shared
        var taskID = UIBackgroundTaskIdentifier.invalid
        taskID = application.beginBackgroundTask(withName: taskName) {
            application.endBackgroundTask(taskID)
            taskID = .invalid
        }
        Task {
            if hasPending { await writeNow() } else { await running?.value }
            if taskID != .invalid { application.endBackgroundTask(taskID) }
        }
    }

    /// Writes now. A call while a write runs waits for it and one more pass, so the backup always ends up
    /// with the journal as it was when the last call came in. A call that comes in just as the writing
    /// stops may return first; the call that started the writing then makes that pass.
    func writeNow() async {
        if let running {
            needsAnotherPass = true
            await running.value
            return
        }
        let passes = Task {
            repeat {
                needsAnotherPass = false
                await write()
            } while needsAnotherPass
        }
        running = passes
        await passes.value
        running = nil
        // A call that came in after the last pass decided to stop, but before this point, joined a finished
        // task; it still needs its pass.
        if needsAnotherPass {
            await writeNow()
            return
        }
        onFinish()
    }
}
