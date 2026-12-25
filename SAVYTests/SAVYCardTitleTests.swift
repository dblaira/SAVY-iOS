import XCTest
@testable import SAVY

final class SAVYCardTitleTests: XCTestCase {
    @MainActor
    func testTitlesKeepIdentityExactWritingAndOriginalContentAcrossRelaunch() throws {
        let suite = "savy-title-test-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var reminder = Reminder()
        reminder.title = "Original entry"
        reminder.notes = "Original writing.\nDo not change it."
        let before = try SyncJSON.encode(reminder)
        let card = SavyCardTitle.reminder(reminder)
        let store = SavyCardTitleStore(defaults: defaults)
        let chosen = "My title — “exactly” ✨"
        XCTAssertTrue(store.rename(card, to: chosen))
        let reopened = SavyCardTitleStore(defaults: defaults)
        XCTAssertEqual(reopened.title(for: card), chosen)
        XCTAssertEqual(reopened.title(for: .reminder(reminder, title: "Home Theme answer")), chosen)
        XCTAssertEqual(reopened.title(for: SavyCardTitle(id: "other", original: card.original)), card.original)
        XCTAssertEqual(try SyncJSON.encode(reminder), before)
        XCTAssertFalse(reopened.rename(card, to: " \n "))
        XCTAssertEqual(reopened.title(for: card), chosen)
        reopened.restoreOriginal(card)
        XCTAssertEqual(SavyCardTitleStore(defaults: defaults).title(for: card), "Original entry")
    }

    @MainActor
    func testIndependentOfflineTitlesAndResetMergeThroughCloudJournal() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("savy-titles-\(UUID())")
        let phoneSuite = "savy-title-phone-\(UUID())"
        let macSuite = "savy-title-mac-\(UUID())"
        let phoneDefaults = try XCTUnwrap(UserDefaults(suiteName: phoneSuite))
        let macDefaults = try XCTUnwrap(UserDefaults(suiteName: macSuite))
        defer {
            phoneDefaults.removePersistentDomain(forName: phoneSuite)
            macDefaults.removePersistentDomain(forName: macSuite)
            try? FileManager.default.removeItem(at: folder)
        }
        let phone = SavyCardTitleStore(defaults: phoneDefaults)
        let mac = SavyCardTitleStore(defaults: macDefaults)
        let phoneAdapter = CardTitlesSyncAdapter(store: phone)
        let macAdapter = CardTitlesSyncAdapter(store: mac)
        let phoneState = try SavyCloudSyncState(fileURL: folder.appendingPathComponent("phone/state.json"))
        let macState = try SavyCloudSyncState(fileURL: folder.appendingPathComponent("mac/state.json"))
        try phoneState.accountChanged(to: "test-owner")
        try macState.accountChanged(to: "test-owner")
        let first = SavyCardTitle(id: "home:beliefs", original: "Connection")
        let second = SavyCardTitle(id: "source:example", original: "Source title")
        _ = try phoneState.observeLocal(adapter: phoneAdapter, legacyDevice: false, now: 10)
        _ = try macState.observeLocal(adapter: macAdapter, legacyDevice: false, now: 10)
        phone.rename(first, to: "My connections")
        mac.rename(second, to: "My source title")
        let phoneChanges = try phoneState.observeLocal(adapter: phoneAdapter, legacyDevice: false, now: 20)
        let macChanges = try macState.observeLocal(adapter: macAdapter, legacyDevice: false, now: 21)
        try phoneState.retainIncoming(macChanges, generation: phoneState.generation)
        try macState.retainIncoming(phoneChanges, generation: macState.generation)
        _ = try phoneState.replayIncoming(using: [phoneAdapter.documentKey: phoneAdapter], generation: phoneState.generation)
        _ = try macState.replayIncoming(using: [macAdapter.documentKey: macAdapter], generation: macState.generation)
        XCTAssertEqual(phone.title(for: second), "My source title")
        XCTAssertEqual(mac.title(for: first), "My connections")
        XCTAssertEqual(phone.titles, mac.titles)
        mac.restoreOriginal(first)
        let reset = try macState.observeLocal(adapter: macAdapter, legacyDevice: false, now: 30)
        try phoneState.retainIncoming(reset, generation: phoneState.generation)
        _ = try phoneState.replayIncoming(using: [phoneAdapter.documentKey: phoneAdapter], generation: phoneState.generation)
        XCTAssertEqual(phone.title(for: first), "Connection")
        XCTAssertEqual(phone.title(for: second), "My source title")
    }

    @MainActor
    func testPressRevealSessionTransitionsToEditingAndDismissesCleanly() {
        let card = SavyCardTitle(id: "source:reveal-test", original: "Original Title")
        let other = SavyCardTitle(id: "source:reveal-other", original: "Other Title")
        let firstSession = SavyCardTitleSession()
        let secondSession = SavyCardTitleSession()

        XCTAssertFalse(firstSession.isPressRevealing)
        XCTAssertFalse(firstSession.isEditing)

        firstSession.revealEditOption(card)
        XCTAssertTrue(firstSession.isPressRevealing)
        XCTAssertFalse(firstSession.isEditing)

        // Revealing another card closes the previous reveal cleanly.
        secondSession.revealEditOption(other)
        XCTAssertFalse(firstSession.isPressRevealing)
        XCTAssertTrue(secondSession.isPressRevealing)

        secondSession.begin(other)
        XCTAssertFalse(secondSession.isPressRevealing)
        XCTAssertTrue(secondSession.isEditing)
        XCTAssertEqual(secondSession.draft, "Other Title")

        secondSession.cancel()
        XCTAssertFalse(secondSession.isEditing)
        XCTAssertFalse(secondSession.isPressRevealing)
    }

    func testWatchCaptureReplacingTitlePreservesWordsAndRoundTripsJSON() throws {
        let original = WatchCapture(kind: .post, words: "Original spoken words", source: .wrist, audioFileName: "clip.m4a", audioDuration: 4.5)
        XCTAssertNil(original.customTitle)

        let renamed = original.replacingTitle("  Sharper Headline  ")
        XCTAssertEqual(renamed.id, original.id)
        XCTAssertEqual(renamed.words, "Original spoken words")
        XCTAssertEqual(renamed.audioFileName, "clip.m4a")
        XCTAssertEqual(renamed.customTitle, "Sharper Headline")

        let data = try JSONEncoder().encode(renamed)
        let decoded = try JSONDecoder().decode(WatchCapture.self, from: data)
        XCTAssertEqual(decoded, renamed)
        XCTAssertEqual(decoded.customTitle, "Sharper Headline")
    }

    @MainActor
    func testHoverDelayMatchesMomentumAndSuppressesScrollTriggers() async {
        XCTAssertEqual(SavyHoverDelayController<SavyCardHoverZone>.defaultDelay, 0.5)
        XCTAssertEqual(SavyHoverDelayController<SavyCardHoverZone>.scrollJitterCooldown, 0.25)

        var transitions: [SavyCardHoverZone] = []
        let controller = SavyHoverDelayController<SavyCardHoverZone>(
            emptyTarget: .none,
            delay: 0.12
        ) { zone in
            transitions.append(zone)
        }

        // Hovering does not trigger immediately.
        controller.updatePointer(target: .title, location: CGPoint(x: 40, y: 20), now: 100)
        XCTAssertEqual(controller.reportedTarget, .none)

        // Leaving before the delay cancels the pending reveal.
        try? await Task.sleep(nanoseconds: 50_000_000)
        controller.updatePointer(target: .none, now: 100.05)
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(controller.reportedTarget, .none)
        XCTAssertTrue(transitions.isEmpty)

        // Dwelling past the delay reveals the heading edit affordance.
        controller.updatePointer(target: .title, location: CGPoint(x: 40, y: 20), now: 101)
        try? await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(controller.reportedTarget, .title)
        XCTAssertEqual(transitions, [.title])

        // Scrolling immediately hides the active affordance and ignores stationary jitter during cooldown.
        controller.handleScroll(pointerLocation: CGPoint(x: 40, y: 20), now: 101.2)
        XCTAssertEqual(controller.reportedTarget, .none)
        controller.updatePointer(target: .body, location: CGPoint(x: 40.5, y: 20.5), now: 101.3)
        try? await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(controller.reportedTarget, .none)

        // Moving the pointer intentionally onto the body triggers the body edit affordance after the delay.
        controller.updatePointer(target: .body, location: CGPoint(x: 80, y: 90), now: 101.6)
        try? await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(controller.reportedTarget, .body)
        XCTAssertEqual(transitions, [.title, .none, .body])
    }
}
