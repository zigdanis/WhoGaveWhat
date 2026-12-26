import Foundation
import Testing

@testable import WhoGaveWhat

@MainActor
struct LastBackupRecordTests {
    private let writtenAt = Date(timeIntervalSince1970: 1_000)

    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "LastBackupRecordTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    /// A record as the next launch would read it.
    private func launch(_ defaults: UserDefaults) -> LastBackupRecord {
        LastBackupRecord(settings: BackupSettings(defaults: defaults, prefix: "test."))
    }

    private func rememberedAccount(_ defaults: UserDefaults) -> Data? {
        BackupSettings(defaults: defaults, prefix: "test.").accountIdentity
    }

    private func archive(_ identity: NSObject) throws -> Data {
        try NSKeyedArchiver.archivedData(withRootObject: identity, requiringSecureCoding: true)
    }

    @Test func aWriteSurvivesARelaunch() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let record = launch(defaults)
        #expect(record.date == nil)
        #expect(record.contentHash == nil)

        record.wrote(contentHash: "hash", at: writtenAt)
        for record in [record, launch(defaults)] {
            #expect(record.date == writtenAt)
            #expect(record.contentHash == "hash")
        }
    }

    @Test func forgettingSurvivesARelaunch() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let record = launch(defaults)
        record.wrote(contentHash: "hash", at: writtenAt)

        record.forget()
        for record in [record, launch(defaults)] {
            #expect(record.date == nil)
            #expect(record.contentHash == nil)
        }
    }

    @Test func theFirstAccountEverSeenForgetsNothing() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let record = launch(defaults)
        record.wrote(contentHash: "hash", at: writtenAt)

        record.noteAccount("account-a" as NSString)
        #expect(record.date == writtenAt)
        #expect(record.contentHash == "hash")
    }

    @Test func noAccountKeepsTheRecordAndTheRememberedAccount() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let record = launch(defaults)
        record.noteAccount("account-a" as NSString)
        record.wrote(contentHash: "hash", at: writtenAt)

        record.noteAccount(nil)
        #expect(record.date == writtenAt)
        #expect(record.contentHash == "hash")

        #expect(rememberedAccount(defaults) == (try archive("account-a" as NSString)))
        record.noteAccount("account-b" as NSString)
        #expect(record.date == nil)
    }

    @Test func anEqualAccountKeepsTheRecord() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        // Equal numbers whose archives differ, as two archives of one iCloud token may.
        let token = NSNumber(value: 1)
        let equalToken = NSNumber(value: 1.0)
        try #require(token.isEqual(equalToken))
        try #require(try archive(token) != archive(equalToken))
        let record = launch(defaults)
        record.noteAccount(token)
        record.wrote(contentHash: "hash", at: writtenAt)

        for identity in [token, equalToken] {
            let relaunched = launch(defaults)
            relaunched.noteAccount(identity)
            #expect(relaunched.date == writtenAt)
            #expect(relaunched.contentHash == "hash")
        }
    }

    @Test func anotherAccountForgetsTheRecordAndIsRemembered() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let record = launch(defaults)
        record.noteAccount("account-a" as NSString)
        record.wrote(contentHash: "hash", at: writtenAt)

        let relaunched = launch(defaults)
        relaunched.noteAccount("account-b" as NSString)
        #expect(relaunched.date == nil)
        #expect(relaunched.contentHash == nil)
        #expect(rememberedAccount(defaults) == (try archive("account-b" as NSString)))

        relaunched.wrote(contentHash: "other", at: writtenAt)
        let relaunchedAgain = launch(defaults)
        relaunchedAgain.noteAccount("account-b" as NSString)
        #expect(relaunchedAgain.contentHash == "other")
        relaunchedAgain.noteAccount("account-a" as NSString)
        #expect(relaunchedAgain.contentHash == nil)
    }

    @Test func theServicePublishesAChangeOfTheDate() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let record = launch(defaults)
        record.noteAccount("account-a" as NSString)
        record.wrote(contentHash: "hash", at: writtenAt)

        let service = ICloudBackupService(
            settings: BackupSettings(defaults: defaults, prefix: "test."), analytics: NoopAnalyticsGateway(),
            locateStore: { nil }, accountIdentity: { "account-b" as NSString })
        await confirmation { changed in
            withObservationTracking {
                #expect(service.lastBackupAt == writtenAt)
            } onChange: {
                changed()
            }
            await service.start { nil }
        }
        #expect(service.lastBackupAt == nil)
    }
}
