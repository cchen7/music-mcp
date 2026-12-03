import Foundation

public struct SetEntry: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let track: TrackSummary
    public var artworkURL: URL?
    public let sourceClient: String?

    public init(
        id: String = UUID().uuidString,
        track: TrackSummary,
        artworkURL: URL? = nil,
        sourceClient: String? = nil
    ) {
        self.id = id
        self.track = track
        self.artworkURL = artworkURL
        self.sourceClient = sourceClient
    }
}

public struct SetSession: Sendable {
    public private(set) var title: String?
    public private(set) var entries: [SetEntry]
    public private(set) var currentIndex: Int
    public private(set) var startedAt: Date?
    public private(set) var lastClientName: String?

    public init(
        title: String? = nil,
        entries: [SetEntry] = [],
        currentIndex: Int = 0,
        startedAt: Date? = nil,
        lastClientName: String? = nil
    ) {
        self.title = title
        self.entries = entries
        self.currentIndex = entries.isEmpty ? 0 : min(max(0, currentIndex), entries.count - 1)
        self.startedAt = startedAt
        self.lastClientName = lastClientName
    }

    public var currentEntry: SetEntry? {
        guard entries.indices.contains(currentIndex) else { return nil }
        return entries[currentIndex]
    }

    public var oneBasedPosition: Int? {
        guard !entries.isEmpty, entries.indices.contains(currentIndex) else { return nil }
        return currentIndex + 1
    }

    public var count: Int? {
        entries.isEmpty ? nil : entries.count
    }

    public var totalDurationSeconds: Int {
        entries.reduce(0) { $0 + max(0, $1.track.duration_s) }
    }

    public mutating func replaceQueue(
        entries newEntries: [SetEntry],
        setTitle: String?,
        clientName: String?,
        now: Date = Date()
    ) {
        self.entries = newEntries
        self.currentIndex = 0
        self.title = normalizedTitle(setTitle)
        self.startedAt = newEntries.isEmpty ? nil : now
        if let clientName, !clientName.isEmpty {
            self.lastClientName = clientName
        }
    }

    public mutating func insertNext(
        entries newEntries: [SetEntry],
        setTitle: String?,
        clientName: String?,
        now: Date = Date()
    ) {
        guard !newEntries.isEmpty else { return }
        if entries.isEmpty {
            replaceQueue(entries: newEntries, setTitle: setTitle, clientName: clientName, now: now)
            return
        }
        let insertionIndex = min(currentIndex + 1, entries.count)
        entries.insert(contentsOf: newEntries, at: insertionIndex)
        if let updatedTitle = normalizedTitle(setTitle) {
            self.title = updatedTitle
        }
        if let clientName, !clientName.isEmpty {
            self.lastClientName = clientName
        }
    }

    public mutating func appendEnd(
        entries newEntries: [SetEntry],
        setTitle: String?,
        clientName: String?,
        now: Date = Date()
    ) {
        guard !newEntries.isEmpty else { return }
        if entries.isEmpty {
            replaceQueue(entries: newEntries, setTitle: setTitle, clientName: clientName, now: now)
            return
        }
        entries.append(contentsOf: newEntries)
        if let updatedTitle = normalizedTitle(setTitle) {
            self.title = updatedTitle
        }
        if let clientName, !clientName.isEmpty {
            self.lastClientName = clientName
        }
    }

    @discardableResult
    public mutating func stepNext(repeatAll: Bool = false) -> SetEntry? {
        guard !entries.isEmpty else { return nil }
        if currentIndex + 1 < entries.count {
            currentIndex += 1
        } else if repeatAll {
            currentIndex = 0
        }
        return currentEntry
    }

    @discardableResult
    public mutating func stepPrevious(elapsedBeforeSkip: Double = 0, repeatAll: Bool = false) -> SetEntry? {
        guard !entries.isEmpty else { return nil }
        if elapsedBeforeSkip > 3.0 {
            return currentEntry
        }
        if currentIndex > 0 {
            currentIndex -= 1
        } else if repeatAll {
            currentIndex = entries.count - 1
        }
        return currentEntry
    }

    public mutating func clear() {
        entries.removeAll()
        currentIndex = 0
        title = nil
        startedAt = nil
    }

    public mutating func reconcileCurrentSongID(_ songID: String?, fallbackArtworkURL: URL? = nil) {
        guard let songID, !songID.isEmpty, !entries.isEmpty else { return }
        if entries.indices.contains(currentIndex), entries[currentIndex].track.id == songID {
            if entries[currentIndex].artworkURL == nil, let fallbackArtworkURL {
                entries[currentIndex].artworkURL = fallbackArtworkURL
            }
            return
        }
        if currentIndex + 1 < entries.count,
           let forwardIdx = entries[(currentIndex + 1)..<entries.count].firstIndex(where: { $0.track.id == songID })
        {
            currentIndex = forwardIdx
            if entries[currentIndex].artworkURL == nil, let fallbackArtworkURL {
                entries[currentIndex].artworkURL = fallbackArtworkURL
            }
            return
        }
        if let earlierIdx = entries[0..<min(currentIndex, entries.count)].firstIndex(where: { $0.track.id == songID }) {
            currentIndex = earlierIdx
            if entries[currentIndex].artworkURL == nil, let fallbackArtworkURL {
                entries[currentIndex].artworkURL = fallbackArtworkURL
            }
        }
    }

    private func normalizedTitle(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }
}
