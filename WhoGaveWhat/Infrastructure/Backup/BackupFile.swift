import Foundation

/// The exported `.whogavewhat` file: one self-contained JSON with inline photos, written for the share
/// sheet and read back from a file the user picks. Export refuses a file that import would not read, so
/// every exported file can be restored.
///
/// `folder` and `maximumSize` are seams for tests; the app always uses the defaults.
enum BackupFile {
    /// Where exports are written. Only the latest export stays on the device.
    static let exportFolder = FileManager.default.temporaryDirectory.appending(
        path: "Export", directoryHint: .isDirectory)

    /// The exported file's name, from the time its backup was made, so names sort by time.
    static func name(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "WhoGaveWhat-\(formatter.string(from: date)).\(DataBackupCodec.fileExtension)"
    }

    /// Writes the backup, named by its `createdAt`, into an emptied `folder` and returns the file.
    /// Throws `CocoaError(.fileWriteOutOfSpace)` for a file larger than `maximumSize`.
    static func write(
        _ backup: DataBackup, in folder: URL = exportFolder, maximumSize: Int = DataBackupCodec.maximumFileSize
    ) async throws -> URL {
        let url = folder.appending(path: name(for: backup.createdAt))
        try await Task.detached(priority: .userInitiated) {
            // Only the latest export stays on the device.
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let json = try DataBackupCodec.encode(backup, photos: .inline).json
            // Import would refuse it, so a file this large would be a backup that cannot be restored.
            guard json.count <= maximumSize else { throw CocoaError(.fileWriteOutOfSpace) }
            try json.write(to: url, options: .atomic)
        }.value
        return url
    }

    /// Reads a file the user picked, e.g. from Files or iCloud Drive, downloading it first if needed.
    /// Throws `DataBackupError.unreadable` for a file larger than `maximumSize`, and the codec's errors.
    static func read(at url: URL, maximumSize: Int = DataBackupCodec.maximumFileSize) async throws -> DataBackup {
        try await Task.detached(priority: .userInitiated) {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?
            var result: Result<Data, Error> = .failure(DataBackupError.unreadable)
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
                result = Result {
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    // Far beyond any real journal; export refuses to write a larger file.
                    guard size <= maximumSize else { throw DataBackupError.unreadable }
                    return try Data(contentsOf: url)
                }
            }
            if let coordinationError { throw coordinationError }
            return try DataBackupCodec.decode(try result.get())
        }.value
    }
}
