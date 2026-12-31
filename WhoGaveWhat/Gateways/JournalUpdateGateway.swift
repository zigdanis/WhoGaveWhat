/// Stores what a sync brings.
@MainActor
protocol JournalUpdateGateway: AnyObject {
    /// Stores the whole update in one save. When it fails, nothing is changed and the error is thrown. New people go to
    /// the end of the People list, photos are never touched, and a deleted person's gifts go with them.
    func apply(_ update: JournalUpdate) throws
}
