import Foundation
import Testing
@testable import ReaderCore

@Test func positionsAreSharedPerDeviceAndOfferedOnlyWhenNewerAndElsewhere() async {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = PositionStore(root: root)
    let now = Date()
    await store.save(SyncedPosition(page: 3, progress: 0, label: "p. 4", updated: now.addingTimeInterval(-3600), device: "iPad", deviceID: "ipad"), documentID: "doc")
    await store.save(SyncedPosition(page: 119, progress: 0, label: "p. 120", updated: now, device: "Mac", deviceID: "mac"), documentID: "doc")

    // The iPad sees only the Mac's position, and vice versa.
    let seenByIPad = await store.others(documentID: "doc", excluding: "ipad")
    #expect(seenByIPad.map(\.device) == ["Mac"])
    #expect(await store.others(documentID: "doc", excluding: "mac").map(\.label) == ["p. 4"])

    let mac = seenByIPad[0]
    #expect(mac.shouldOffer(over: 3, 0, savedAt: now.addingTimeInterval(-3600)))     // newer and elsewhere
    #expect(!mac.shouldOffer(over: 119, 0.01, savedAt: nil))                         // same place
    #expect(!mac.shouldOffer(over: 3, 0, savedAt: now.addingTimeInterval(60)))       // local is newer
    #expect(await store.others(documentID: "other", excluding: "ipad").isEmpty)
}

@Test func historyListsEachBookOnceAtItsLatestPositionNewestFirst() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = PositionStore(root: root)
    let now = Date()
    await store.save(SyncedPosition(page: 3, progress: 0, label: "p. 4", updated: now.addingTimeInterval(-7200), device: "iPad", deviceID: "ipad",
                                    title: "Thermodynamics", path: "Physics/Thermodynamics.pdf", fraction: 0.1), documentID: "thermo")
    await store.save(SyncedPosition(page: 9, progress: 0, label: "p. 10", updated: now.addingTimeInterval(-60), device: "Mac", deviceID: "mac",
                                    title: "Thermodynamics", path: "Physics/Thermodynamics.pdf", fraction: 0.3), documentID: "thermo")
    await store.save(SyncedPosition(page: 2, progress: 0.5, label: "p. 40", updated: now.addingTimeInterval(-600), device: "iPhone", deviceID: "iphone",
                                    title: "Pride and Prejudice", path: "Fiction/Pride.epub", fraction: 0.08), documentID: "pride")
    // A position saved before the history existed (no title or path) still decodes.
    let old = root.appending(path: "Positions/legacy")
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try Data(#"{"page":1,"progress":0,"label":"p. 2","updated":"2026-01-01T00:00:00Z","device":"iPad","deviceID":"ipad"}"#.utf8)
        .write(to: old.appending(path: "ipad.json"))

    let history = await store.history()
    #expect(history.map(\.documentID) == ["thermo", "pride", "legacy"])
    #expect(history[0].position.device == "Mac" && history[0].position.fraction == 0.3)
    #expect(history[2].position.title == nil)

    // Opening Pride on the iPad (without moving) puts it first, but doesn't make that position newer for offers.
    await store.save(SyncedPosition(page: 2, progress: 0.5, label: "p. 40", updated: now.addingTimeInterval(-3000), device: "iPad", deviceID: "ipad",
                                    title: "Pride and Prejudice", path: "Fiction/Pride.epub", fraction: 0.08, opened: now), documentID: "pride")
    #expect(await store.history().map(\.documentID) == ["pride", "thermo", "legacy"])
    let ipad = await store.others(documentID: "pride", excluding: "iphone").first
    // A newer position from a device on an older build (no path) keeps the book findable.
    await store.save(SyncedPosition(page: 20, progress: 0, label: "p. 21", updated: now.addingTimeInterval(60), device: "Old Mac", deviceID: "oldmac"),
                     documentID: "thermo")
    let thermo = await store.history().first { $0.documentID == "thermo" }
    #expect(thermo?.position.device == "Old Mac" && thermo?.position.path == "Physics/Thermodynamics.pdf")
    #expect(abs((ipad?.updated ?? .distantPast).timeIntervalSince(now.addingTimeInterval(-3000))) < 1)
}
