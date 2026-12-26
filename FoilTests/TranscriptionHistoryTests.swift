import XCTest
@testable import Foil

@MainActor
final class TranscriptionHistoryTests: XCTestCase {
    private var history: TranscriptionHistory!
    private var testDir: URL!

    override func setUp() {
        testDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("foil-test-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)
        history = TranscriptionHistory(storageDirectory: testDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: testDir)
    }

    func testStartsEmpty() {
        XCTAssertTrue(history.records.isEmpty)
    }

    func testRecoveredRecordTracksRetryEvenWhenAnotherTranscriptIsNewer() throws {
        history.addFailure(error: "Offline", audioFileURL: nil)
        let olderID = try XCTUnwrap(history.records.first?.id)
        history.addSuccess(text: "Newer transcript")
        history.resolveRetry(id: olderID, text: "Recovered transcript")

        XCTAssertEqual(history.lastRecoverableRecord?.id, olderID)
        XCTAssertEqual(history.lastRecoverableText, "Recovered transcript")
        history.delete(id: olderID)
        XCTAssertEqual(history.lastRecoverableRecord?.text, "Newer transcript")
    }

    func testSessionOnlyResultDoesNotBorrowPreviewFromIdenticalSavedText() {
        history.addSuccess(text: "Same text")
        history.isPersistenceEnabled = false
        history.addSuccess(text: "Same text")
        history.isPersistenceEnabled = true

        XCTAssertNil(history.lastRecoverableRecord)
        XCTAssertEqual(history.lastRecoverableText, "Same text")
        XCTAssertEqual(history.records.count, 1)
    }

    func testAddSuccess() {
        history.addSuccess(text: "hello world")
        XCTAssertEqual(history.records.count, 1)
        XCTAssertEqual(history.records.first?.text, "hello world")
        XCTAssertNil(history.records.first?.error)
    }

    func testAddTransformResultPreservesSourceAndInsertsLinkedRecord() throws {
        history.addSuccess(text: "original transcript", sourceAppName: "Mail")
        let sourceRecord = try XCTUnwrap(history.records.first)

        history.addTransformResult(
            text: "polished transcript",
            sourceRecordID: sourceRecord.id,
            transformKind: .polish,
            sourceAppName: sourceRecord.sourceAppName
        )

        XCTAssertEqual(history.records.count, 2)
        XCTAssertEqual(history.records.first?.text, "polished transcript")
        XCTAssertEqual(history.records.first?.sourceRecordID, sourceRecord.id)
        XCTAssertEqual(history.records.first?.transformKind, .polish)
        XCTAssertEqual(history.records.first?.sourceAppName, "Mail")
        XCTAssertEqual(history.records.last?.id, sourceRecord.id)
        XCTAssertEqual(history.records.last?.text, "original transcript")
    }

    func testTransformResultBecomesLastRecoverableText() throws {
        history.addSuccess(text: "original transcript")
        let sourceRecord = try XCTUnwrap(history.records.first)

        history.addTransformResult(
            text: "polished transcript",
            sourceRecordID: sourceRecord.id,
            transformKind: .polish
        )

        XCTAssertEqual(history.lastRecoverableText, "polished transcript")
    }

    func testTransformResultPersistsAndExportsAsTransform() throws {
        history.addSuccess(text: "original transcript")
        let sourceRecord = try XCTUnwrap(history.records.first)

        history.addTransformResult(
            text: "summary transcript",
            sourceRecordID: sourceRecord.id,
            transformKind: .summarize
        )

        let reloaded = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertEqual(reloaded.records.first?.text, "summary transcript")
        XCTAssertEqual(reloaded.records.first?.sourceRecordID, sourceRecord.id)
        XCTAssertEqual(reloaded.records.first?.transformKind, .summarize)

        let markdown = reloaded.exportMarkdown()
        XCTAssertTrue(markdown.contains("Summarize Transform"), markdown)
        XCTAssertTrue(markdown.contains("summary transcript"), markdown)
    }

    func testCleanupSuccessStoresOnlyFinalCleanedText() throws {
        history.addSuccess(
            text: "Cleaned final text",
            originalText: "Raw transcript before cleanup"
        )

        XCTAssertEqual(history.records.first?.text, "Cleaned final text")
        XCTAssertEqual(history.lastRecoverableOriginalText, "Raw transcript before cleanup")
        let json = try history.exportJSON()
        XCTAssertTrue(json.contains("Cleaned final text"))
        XCTAssertFalse(json.contains("Raw transcript before cleanup"))
        let persistedData = try Data(contentsOf: testDir.appendingPathComponent("history.json"))
        XCTAssertFalse(String(decoding: persistedData, as: UTF8.self).contains("Raw transcript before cleanup"))

        let reloaded = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertNil(reloaded.lastRecoverableOriginalText)
    }

    func testOriginalRecoveryClearsWithHistoryAndWhenFinalMatches() {
        history.addSuccess(text: "Supabase", originalText: "super base")
        XCTAssertEqual(history.lastRecoverableOriginalText, "super base")

        history.clear()
        XCTAssertNil(history.lastRecoverableOriginalText)

        history.addSuccess(text: "unchanged", originalText: "unchanged")
        XCTAssertNil(history.lastRecoverableOriginalText)
    }

    func testDeletingLatestSuccessClearsSessionRecovery() throws {
        history.addSuccess(text: "Supabase", originalText: "super base")
        let id = try XCTUnwrap(history.records.first?.id)

        history.delete(id: id)

        XCTAssertNil(history.lastRecoverableText)
        XCTAssertNil(history.lastRecoverableOriginalText)
    }

    func testBulkDeletingLatestSuccessClearsSessionRecovery() throws {
        history.addSuccess(text: "Supabase", originalText: "super base")
        let id = try XCTUnwrap(history.records.first?.id)

        history.deleteAll(ids: [id])

        XCTAssertNil(history.lastRecoverableText)
        XCTAssertNil(history.lastRecoverableOriginalText)
    }

    func testEditingLatestSuccessClearsOriginalRecovery() throws {
        history.addSuccess(text: "Supabase", originalText: "super base")
        let id = try XCTUnwrap(history.records.first?.id)

        history.updateSuccess(id: id, text: "Supabase project")

        XCTAssertEqual(history.lastRecoverableText, "Supabase project")
        XCTAssertNil(history.lastRecoverableOriginalText)
    }

    func testOriginalRecoveryPreservesCanonicallyEquivalentDifferentBytes() {
        let decomposed = "Cafe\u{301}"
        let composed = "Caf\u{E9}"
        XCTAssertEqual(decomposed, composed)
        XCTAssertFalse(decomposed.utf8.elementsEqual(composed.utf8))

        history.addSuccess(text: composed, originalText: decomposed)

        XCTAssertEqual(Array(history.lastRecoverableOriginalText?.utf8 ?? "".utf8), Array(decomposed.utf8))
    }

    func testCleanupFallbackStoresOnlyRawFinalText() throws {
        history.addSuccess(text: "Raw fallback text")

        XCTAssertEqual(history.records.first?.text, "Raw fallback text")
        let json = try history.exportJSON()
        XCTAssertTrue(json.contains("Raw fallback text"))
        XCTAssertFalse(json.contains("Failed cleaned text"))
    }

    func testAddFailure() throws {
        let audioURL = testDir.appendingPathComponent("test.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))

        history.addFailure(error: "API error (429)", audioFileURL: audioURL)
        XCTAssertEqual(history.records.count, 1)
        XCTAssertNil(history.records.first?.text)
        XCTAssertEqual(history.records.first?.error, "API error (429)")
        let retainedURL = try XCTUnwrap(history.records.first?.audioFileURL)
        XCTAssertTrue(retainedURL.path.contains("/retry-audio/"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: retainedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
    }

    func testFailurePersistsFullSourceAppContextForRetry() throws {
        let audioURL = testDir.appendingPathComponent("scoped-retry.wav")
        try Data([0x00]).write(to: audioURL)

        history.addFailure(
            error: "offline",
            audioFileURL: audioURL,
            sourceAppName: "Renamed Terminal",
            sourceAppBundleIdentifier: "com.apple.Terminal",
            sourceAppPath: "/System/Applications/Utilities/Terminal.app"
        )

        let reloaded = TranscriptionHistory(storageDirectory: testDir)
        let context = try XCTUnwrap(reloaded.retryableRecord?.sourceAppContext)
        XCTAssertEqual(context.displayName, "Renamed Terminal")
        XCTAssertEqual(context.bundleIdentifier, "com.apple.Terminal")
        XCTAssertEqual(context.appPath, "/System/Applications/Utilities/Terminal.app")
    }

    func testCapsAt500() {
        for i in 0..<505 {
            history.addSuccess(text: "entry \(i)")
        }
        XCTAssertEqual(history.records.count, 500)
        // Oldest entries should be removed — first remaining should be "entry 5"
        XCTAssertEqual(history.records.last?.text, "entry 5")
        // Newest should be "entry 504"
        XCTAssertEqual(history.records.first?.text, "entry 504")
    }

    func testPersistsToDisk() {
        history.addSuccess(text: "persisted")
        // Create a new instance reading from the same directory
        let history2 = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertEqual(history2.records.count, 1)
        XCTAssertEqual(history2.records.first?.text, "persisted")
    }

    func testSuccessPersistsSourceAppName() {
        history.addSuccess(text: "persisted", sourceAppName: "  Mail  ")

        let history2 = TranscriptionHistory(storageDirectory: testDir)

        XCTAssertEqual(history2.records.first?.sourceAppName, "Mail")
    }

    func testRetryCanStoreSourceAppName() {
        history.addFailure(error: "timeout", audioFileURL: nil)
        let recordID = history.records.first!.id

        history.resolveRetry(id: recordID, text: "retried text", sourceAppName: "Messages")

        XCTAssertEqual(history.records.first?.text, "retried text")
        XCTAssertEqual(history.records.first?.sourceAppName, "Messages")
    }

    func testFailureAudioPersistsAcrossReloadFromRetryAudioDirectory() throws {
        let audioURL = testDir.appendingPathComponent("reload-source.wav")
        try Data([0x00, 0x01]).write(to: audioURL)

        history.addFailure(error: "timeout", audioFileURL: audioURL)
        let retainedURL = try XCTUnwrap(history.records.first?.audioFileURL)

        XCTAssertTrue(retainedURL.path.contains("/retry-audio/"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: retainedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))

        let reloaded = TranscriptionHistory(storageDirectory: testDir)

        XCTAssertEqual(reloaded.records.first?.error, "timeout")
        XCTAssertEqual(reloaded.records.first?.audioFileURL, retainedURL)
        XCTAssertNotNil(reloaded.retryableRecord)
    }

    func testRetryUpdatesRecord() {
        let audioURL = testDir.appendingPathComponent("retry.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))

        history.addFailure(error: "timeout", audioFileURL: audioURL)
        let recordID = history.records.first!.id
        let retainedURL = history.records.first!.audioFileURL!

        history.resolveRetry(id: recordID, text: "retried text")

        XCTAssertEqual(history.records.first?.text, "retried text")
        XCTAssertNil(history.records.first?.error)
        XCTAssertNil(history.records.first?.audioFileURL)
        // Audio file should be deleted
        XCTAssertFalse(FileManager.default.fileExists(atPath: retainedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
    }

    func testRetryFailureUpdatesError() {
        let audioURL = testDir.appendingPathComponent("retry2.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))

        history.addFailure(error: "timeout", audioFileURL: audioURL)
        let recordID = history.records.first!.id
        let retainedURL = history.records.first!.audioFileURL!

        history.resolveRetryFailure(id: recordID, error: "still broken")

        XCTAssertEqual(history.records.first?.error, "still broken")
        // Audio file should still exist for another retry attempt
        XCTAssertTrue(FileManager.default.fileExists(atPath: retainedURL.path))
    }

    func testRetryableRecord() {
        let audioURL = testDir.appendingPathComponent("retryable.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))

        history.addFailure(error: "fail", audioFileURL: audioURL)
        XCTAssertNotNil(history.retryableRecord)

        history.addSuccess(text: "ok")
        // Most recent is a success — no retryable record
        XCTAssertNil(history.retryableRecord)
    }

    func testCapCleanupDeletesAudioFiles() {
        // Fill history with failures that have audio files
        for i in 0..<TranscriptionHistory.maxRecords {
            let audioURL = testDir.appendingPathComponent("audio-\(i).wav")
            FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))
            history.addFailure(error: "fail \(i)", audioFileURL: audioURL)
        }
        // All retained audio files should exist
        XCTAssertEqual(history.records.count, TranscriptionHistory.maxRecords)

        // Adding one more should evict the oldest and delete its audio file
        let evictedURL = history.records.last!.audioFileURL!
        XCTAssertTrue(FileManager.default.fileExists(atPath: evictedURL.path))

        history.addSuccess(text: "new")
        XCTAssertEqual(history.records.count, TranscriptionHistory.maxRecords)
        XCTAssertFalse(FileManager.default.fileExists(atPath: evictedURL.path))
    }

    func testDeleteRemovesRecordAndAudioFile() {
        let audioURL = testDir.appendingPathComponent("delete-me.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))
        history.addFailure(error: "fail", audioFileURL: audioURL)
        let id = history.records.first!.id
        let retainedURL = history.records.first!.audioFileURL!

        history.delete(id: id)

        XCTAssertTrue(history.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: retainedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
    }

    func testClearRemovesAllRecordsAndAudioFiles() {
        let audioURL = testDir.appendingPathComponent("clear-me.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))
        history.addFailure(error: "fail", audioFileURL: audioURL)
        let retainedURL = history.records.first!.audioFileURL!
        history.addSuccess(text: "ok")

        history.clear()

        XCTAssertTrue(history.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: retainedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
    }

    func testUpdateSuccessEditsTranscript() {
        history.addSuccess(text: "original")
        let id = history.records.first!.id

        history.updateSuccess(id: id, text: " edited ")

        XCTAssertEqual(history.records.first?.text, "edited")
        XCTAssertEqual(history.lastRecoverableText, "edited")
    }

    func testUpdateSuccessPreservesSourceAppName() {
        history.addSuccess(text: "original", sourceAppName: "Mail")
        let id = history.records.first!.id

        history.updateSuccess(id: id, text: "re-cleaned")

        XCTAssertEqual(history.records.first?.text, "re-cleaned")
        XCTAssertEqual(history.records.first?.sourceAppName, "Mail")
    }

    func testUpdateSuccessIgnoresFailures() {
        history.addFailure(error: "fail", audioFileURL: nil)
        let id = history.records.first!.id

        history.updateSuccess(id: id, text: "not allowed")

        XCTAssertEqual(history.records.first?.error, "fail")
        XCTAssertNil(history.records.first?.text)
    }

    func testRetentionLimitTrimsRecordsAndAudio() {
        let audioURL = testDir.appendingPathComponent("old.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))
        history.addFailure(error: "old", audioFileURL: audioURL)
        history.addSuccess(text: "middle")
        history.addSuccess(text: "new")

        history.retentionLimit = 2

        XCTAssertEqual(history.records.count, 2)
        XCTAssertEqual(history.records.last?.text, "middle")
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
    }

    func testDisabledPersistenceDoesNotStoreRecords() {
        let disabled = TranscriptionHistory(
            storageDirectory: testDir,
            retentionLimit: 500,
            isPersistenceEnabled: false
        )

        disabled.addSuccess(text: "private")

        XCTAssertTrue(disabled.records.isEmpty)
    }

    func testHistoryOffSurvivesReconstructionAndKeepsRecoveryInMemory() throws {
        history.isPersistenceEnabled = false
        let reloaded = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertFalse(reloaded.isPersistenceEnabled)
        reloaded.addSuccess(
            text: "Supabase session only",
            originalText: "super base session only"
        )
        XCTAssertEqual(reloaded.lastRecoverableText, "Supabase session only")
        XCTAssertEqual(reloaded.lastRecoverableOriginalText, "super base session only")
        XCTAssertTrue(reloaded.records.isEmpty)
        XCTAssertTrue(reloaded.canClear)
        XCTAssertFalse(FileManager.default.fileExists(atPath: testDir.appendingPathComponent("history.json").path))
        let audio = testDir.appendingPathComponent("private.wav")
        try Data([1, 2]).write(to: audio)
        reloaded.addFailure(error: "offline", audioFileURL: audio)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.path))
        XCTAssertTrue(reloaded.records.isEmpty)
        XCTAssertNil(TranscriptionHistory(storageDirectory: testDir).lastRecoverableText)
        XCTAssertNil(TranscriptionHistory(storageDirectory: testDir).lastRecoverableOriginalText)
        reloaded.clear()
        XCTAssertFalse(reloaded.canClear)
        XCTAssertNil(reloaded.lastRecoverableText)
        XCTAssertNil(reloaded.lastRecoverableOriginalText)
    }

    func testRetentionChoicesSurviveReconstruction() {
        for limit in [100, 500, 1000] {
            history.retentionLimit = limit
            XCTAssertEqual(TranscriptionHistory(storageDirectory: testDir).retentionLimit, limit)
        }
        XCTAssertNil(history.preferencesError)
    }

    func testTurningOffPreservesPastRecordsUntilExplicitClear() {
        history.addSuccess(text: "previously stored")
        history.isPersistenceEnabled = false
        let reloaded = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertEqual(reloaded.records.first?.text, "previously stored")
        reloaded.addSuccess(text: "not persisted")
        XCTAssertEqual(reloaded.lastRecoverableText, "not persisted")
        XCTAssertEqual(TranscriptionHistory(storageDirectory: testDir).records.count, 1)
        reloaded.clear()
        XCTAssertNil(reloaded.lastRecoverableText)
        XCTAssertTrue(TranscriptionHistory(storageDirectory: testDir).records.isEmpty)
    }

    func testUnreadablePrivacyPreferenceFailsClosed() throws {
        try Data("invalid".utf8).write(to: testDir.appendingPathComponent("history-preferences.json"))
        let reloaded = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertFalse(reloaded.isPersistenceEnabled)
        XCTAssertNotNil(reloaded.preferencesError)
        reloaded.addSuccess(text: "not persisted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: testDir.appendingPathComponent("history.json").path))
    }

    func testHistoryClearDoesNotResetPrivacyPreference() {
        history.isPersistenceEnabled = false
        history.clear()
        XCTAssertFalse(TranscriptionHistory(storageDirectory: testDir).isPersistenceEnabled)
    }

    func testClearRetainedFailedAudioRemovesAudioButKeepsFailureRecord() {
        let audioURL = testDir.appendingPathComponent("retained.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))
        history.addFailure(error: "fail", audioFileURL: audioURL)

        XCTAssertEqual(history.retainedFailedAudioCount, 1)

        history.clearRetainedFailedAudio()

        XCTAssertEqual(history.records.count, 1)
        XCTAssertEqual(history.records.first?.error, "fail")
        XCTAssertNil(history.records.first?.audioFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
        XCTAssertEqual(history.retainedFailedAudioCount, 0)
    }

    func testExportMarkdownIncludesTranscriptsAndFailures() {
        history.addFailure(error: "timeout", audioFileURL: nil)
        history.addSuccess(text: "hello")

        let markdown = history.exportMarkdown()

        XCTAssertTrue(markdown.contains("## Transcript"))
        XCTAssertTrue(markdown.contains("hello"))
        XCTAssertTrue(markdown.contains("## Failure"))
        XCTAssertTrue(markdown.contains("timeout"))
    }

    func testExportJSONContainsRecords() throws {
        history.addSuccess(text: "hello")

        let json = try history.exportJSON()

        XCTAssertTrue(json.contains("hello"))
        XCTAssertTrue(json.contains("timestamp"))
    }

    func testPreviewText() {
        history.addSuccess(text: "This is a long transcription that should be truncated for display in the menu")
        let record = history.records.first!
        XCTAssertTrue(record.previewText.count <= 43) // 40 chars + "..."
    }

    // MARK: - Additional edge cases

    func testPreviewTextShortStringNotTruncated() {
        history.addSuccess(text: "short")
        XCTAssertEqual(history.records.first?.previewText, "short")
    }

    func testPreviewTextExactly40CharsNotTruncated() {
        let text = String(repeating: "a", count: 40)
        history.addSuccess(text: text)
        XCTAssertEqual(history.records.first?.previewText, text)
    }

    func testPreviewTextForFailedRecordShowsError() {
        history.addFailure(error: "API error (429)", audioFileURL: nil)
        XCTAssertEqual(history.records.first?.previewText, "API error (429)")
    }

    func testNewestRecordIsFirst() {
        history.addSuccess(text: "first")
        history.addSuccess(text: "second")
        history.addSuccess(text: "third")
        XCTAssertEqual(history.records[0].text, "third")
        XCTAssertEqual(history.records[1].text, "second")
        XCTAssertEqual(history.records[2].text, "first")
    }

    func testRetryableRecordNilWhenNoAudioFile() {
        history.addFailure(error: "fail", audioFileURL: nil)
        XCTAssertNil(history.retryableRecord, "Should not be retryable without audio file")
    }

    func testRetryableRecordNilWhenAudioFileDeleted() {
        let audioURL = testDir.appendingPathComponent("deleted.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))
        history.addFailure(error: "fail", audioFileURL: audioURL)
        let retainedURL = history.records.first!.audioFileURL!

        // Delete the file externally
        try? FileManager.default.removeItem(at: retainedURL)

        XCTAssertNil(history.retryableRecord, "Should not be retryable when file is gone")
    }

    func testRetryableRecordOnlyChecksNewest() {
        // Old failure with audio
        let oldAudio = testDir.appendingPathComponent("old.wav")
        FileManager.default.createFile(atPath: oldAudio.path, contents: Data([0x00]))
        history.addFailure(error: "old fail", audioFileURL: oldAudio)

        // Newer success
        history.addSuccess(text: "ok")

        // Most recent is success — no retryable, even though older failure has audio
        XCTAssertNil(history.retryableRecord)
    }

    func testResolveRetryPreservesTimestamp() {
        let audioURL = testDir.appendingPathComponent("ts.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))
        history.addFailure(error: "fail", audioFileURL: audioURL)

        let originalTimestamp = history.records.first!.timestamp
        let recordID = history.records.first!.id

        // Small delay to ensure timestamps would differ
        Thread.sleep(forTimeInterval: 0.01)
        history.resolveRetry(id: recordID, text: "fixed")

        XCTAssertEqual(history.records.first?.timestamp, originalTimestamp,
                       "Retry should preserve the original timestamp")
    }

    func testResolveRetryPreservesID() {
        let audioURL = testDir.appendingPathComponent("id.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))
        history.addFailure(error: "fail", audioFileURL: audioURL)

        let originalID = history.records.first!.id
        history.resolveRetry(id: originalID, text: "fixed")
        XCTAssertEqual(history.records.first?.id, originalID)
    }

    func testResolveRetryWithInvalidIDDoesNothing() {
        history.addSuccess(text: "original")
        history.resolveRetry(id: UUID(), text: "ghost")
        XCTAssertEqual(history.records.count, 1)
        XCTAssertEqual(history.records.first?.text, "original")
    }

    func testPersistencePreservesOrder() {
        history.addSuccess(text: "A")
        history.addSuccess(text: "B")
        history.addSuccess(text: "C")

        let history2 = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertEqual(history2.records.count, 3)
        XCTAssertEqual(history2.records[0].text, "C")
        XCTAssertEqual(history2.records[1].text, "B")
        XCTAssertEqual(history2.records[2].text, "A")
    }

    func testPersistencePreservesFailureState() {
        history.addFailure(error: "timeout", audioFileURL: nil)

        let history2 = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertEqual(history2.records.first?.error, "timeout")
        XCTAssertTrue(history2.records.first!.isFailure)
        XCTAssertNil(history2.records.first?.text)
    }

    func testIsFailureProperty() {
        history.addSuccess(text: "ok")
        XCTAssertFalse(history.records.first!.isFailure)

        history.addFailure(error: "fail", audioFileURL: nil)
        XCTAssertTrue(history.records.first!.isFailure)
    }

    func testRelativeTimestampJustNow() {
        history.addSuccess(text: "now")
        let ts = history.records.first!.relativeTimestamp
        XCTAssertEqual(ts, "just now")
    }

    // MARK: - Bulk delete operations

    func testDeleteOlderThanRemovesOldRecords() {
        history.addSuccess(text: "old record")
        history.deleteOlderThan(Date())
        XCTAssertTrue(history.records.isEmpty)
    }

    func testDeleteOlderThanKeepsRecentRecords() {
        history.addSuccess(text: "recent")
        let cutoff = Date(timeIntervalSinceNow: -86400) // 1 day ago
        history.deleteOlderThan(cutoff)
        XCTAssertEqual(history.records.count, 1) // just added, newer than cutoff
    }

    func testDeleteAllByIDs() {
        history.addSuccess(text: "keep")
        history.addSuccess(text: "delete1")
        history.addSuccess(text: "delete2")
        let ids = Set(history.records.filter { $0.text != "keep" }.map(\.id))
        history.deleteAll(ids: ids)
        XCTAssertEqual(history.records.count, 1)
        XCTAssertEqual(history.records.first?.text, "keep")
    }

    func testDeleteFilteredRemovesMatchingRecords() {
        history.addSuccess(text: "success")
        history.addFailure(error: "fail", audioFileURL: nil)
        let failures = history.records.filter { $0.isFailure }
        history.deleteFiltered(failures)
        XCTAssertEqual(history.records.count, 1)
        XCTAssertFalse(history.records.first!.isFailure)
    }

    // MARK: - Outcome enum

    func testSuccessRecordHasNoAudioFile() {
        history.addSuccess(text: "test")
        XCTAssertNil(history.records.first?.audioFileURL)
        XCTAssertFalse(history.records.first!.isFailure)
    }

    func testFailureRecordHasNoText() {
        history.addFailure(error: "err", audioFileURL: nil)
        XCTAssertNil(history.records.first?.text)
        XCTAssertTrue(history.records.first!.isFailure)
    }

    func testResolveRetryFailurePreservesAudioFile() throws {
        let audioURL = testDir.appendingPathComponent("preserve.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data([0x00]))
        history.addFailure(error: "first error", audioFileURL: audioURL)
        let recordID = history.records.first!.id

        history.resolveRetryFailure(id: recordID, error: "second error")

        XCTAssertEqual(history.records.first?.error, "second error")
        let retainedURL = try XCTUnwrap(history.records.first?.audioFileURL)
        XCTAssertNotEqual(retainedURL, audioURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: retainedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
    }

    // MARK: - Corrupted JSON resilience

    func testCorruptedJSONLoadsAsEmpty() {
        let historyFile = testDir.appendingPathComponent("history.json")
        try! Data("not valid json {{{}".utf8).write(to: historyFile)

        let history2 = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertTrue(history2.records.isEmpty,
                      "Corrupted JSON should result in empty records, not a crash")
    }

    func testEmptyFileLoadsAsEmpty() {
        let historyFile = testDir.appendingPathComponent("history.json")
        try! Data().write(to: historyFile)

        let history2 = TranscriptionHistory(storageDirectory: testDir)
        XCTAssertTrue(history2.records.isEmpty)
    }
}
