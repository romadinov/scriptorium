import Foundation

/// Where a device last was in a book, shared through iCloud so another device can offer to continue there.
public struct SyncedPosition: Codable, Sendable, Equatable {
    /// Page (fixed layout) or chapter (reflowable).
    public var page: Int
    /// Position within the chapter, 0…1 (reflowable); 0 for fixed layout.
    public var progress: Double
    /// As shown on that device, e.g. "p. 120".
    public var label: String
    public var updated: Date
    public var device: String
    public var deviceID: String
    /// For the reading history (absent in positions saved before it): the book's title, its library-relative
    /// path on the device that saved it, and how far through the book (0…1).
    public var title: String?
    public var path: String?
    public var fraction: Double?
    /// When the book was last opened there (opening without moving doesn't change `updated`, which decides offers).
    public var opened: Date?

    /// Last read on that device: opened or moved, whichever is later (orders the reading history).
    public var lastRead: Date { max(updated, opened ?? updated) }

    public init(page: Int, progress: Double, label: String, updated: Date = Date(), device: String, deviceID: String,
                title: String? = nil, path: String? = nil, fraction: Double? = nil, opened: Date? = nil) {
        self.page = page
        self.progress = progress
        self.label = label
        self.updated = updated
        self.device = device
        self.deviceID = deviceID
        self.title = title
        self.path = path
        self.fraction = fraction
        self.opened = opened
    }

    /// Worth offering instead of `local`: newer than the local save (with a little slack for clock skew)
    /// and actually somewhere else in the book.
    public func shouldOffer(over localPage: Int, _ localProgress: Double, savedAt localDate: Date?) -> Bool {
        guard updated > (localDate ?? .distantPast).addingTimeInterval(5) else { return false }
        return page != localPage || abs(progress - localProgress) > 0.02
    }
}

/// Reading positions in the iCloud container (hidden from Files):
///
///     <container>/Positions/<documentID>/<deviceID>.json
///
/// Each device only ever writes its own file, so devices never overwrite each other.
public actor PositionStore {
    private var directory: URL
    private let containerIdentifier: String?
    private var resolved: Bool

    public init(root: URL? = nil, containerIdentifier: String? = nil) {
        self.containerIdentifier = containerIdentifier
        directory = (root ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]).appending(path: "Positions")
        resolved = root != nil
    }

    private func resolve() {
        guard !resolved else { return }
        resolved = true
        if let container = FileManager.default.url(forUbiquityContainerIdentifier: containerIdentifier) {
            directory = container.appending(path: "Positions")
        }
    }

    public func save(_ position: SyncedPosition, documentID: String) {
        resolve()
        let folder = directory.appending(path: documentID)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(position.deviceID).json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(position) else { return }
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &error) { url in
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Reading history across devices: each book's latest position from any device, most recent first.
    public func history(limit: Int = 200) -> [(documentID: String, position: SyncedPosition)] {
        resolve()
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var result: [(documentID: String, position: SyncedPosition)] = []
        for folder in folders where !folder.lastPathComponent.hasPrefix(".") {
            let documentID = folder.lastPathComponent
            let all = positions(in: folder)
            guard var newest = all.max(by: { $0.lastRead < $1.lastRead }) else { continue }
            // A device on an older build saves no title or path: take them from another device's position.
            if newest.path == nil, let described = all.first(where: { $0.path != nil }) {
                newest.path = described.path
                newest.title = newest.title ?? described.title
            }
            result.append((documentID, newest))
        }
        return Array(result.sorted { $0.position.lastRead > $1.position.lastRead }.prefix(limit))
    }

    /// Every device's position in one book's folder, newest first (starts downloading any that aren't local yet).
    private func positions(in folder: URL, excluding deviceID: String? = nil) -> [SyncedPosition] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result: [SyncedPosition] = []
        for file in files {
            let name = file.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") {             // not downloaded yet
                try? FileManager.default.startDownloadingUbiquitousItem(at: folder.appending(path: String(name.dropFirst().dropLast(7))))
                continue
            }
            guard name.hasSuffix(".json"), name != "\(deviceID ?? "").json" else { continue }
            // Not downloaded yet (iCloud keeps the name for dataless files): a coordinated read would wait for the
            // download. Ask for it and take it next time instead.
            let values = try? file.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
            if values?.isUbiquitousItem == true, let status = values?.ubiquitousItemDownloadingStatus, status != .current {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                continue
            }
            var data: Data?
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &error) { data = try? Data(contentsOf: $0) }
            if let data, let position = try? decoder.decode(SyncedPosition.self, from: data) { result.append(position) }
        }
        return result.sorted { $0.updated > $1.updated }
    }

    /// Positions saved by other devices, newest first (starts downloading any that aren't local yet).
    public func others(documentID: String, excluding deviceID: String) -> [SyncedPosition] {
        resolve()
        return positions(in: directory.appending(path: documentID), excluding: deviceID)
    }
}
