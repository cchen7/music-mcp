import Foundation
@preconcurrency import MusicKit

public struct SetEntry: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let track: TrackSummary
    public var artworkURL: URL?
    public var musicArtwork: Artwork?
    public let sourceClient: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case track
        case artworkURL
        case sourceClient
    }

    public init(
        id: String = UUID().uuidString,
        track: TrackSummary,
        artworkURL: URL? = nil,
        musicArtwork: Artwork? = nil,
        sourceClient: String? = nil
    ) {
        self.id = id
        self.track = track
        self.artworkURL = artworkURL
        self.musicArtwork = musicArtwork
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

    public var historyEntries: [SetEntry] {
        guard !entries.isEmpty, currentIndex > 0 else { return [] }
        return Array(entries[0..<min(currentIndex, entries.count)])
    }

    public var upNextEntries: [SetEntry] {
        guard !entries.isEmpty, currentIndex + 1 < entries.count else { return [] }
        return Array(entries[(currentIndex + 1)..<entries.count])
    }

    public var upNextDurationSeconds: Int {
        upNextEntries.reduce(0) { $0 + max(0, $1.track.duration_s) }
    }

    public mutating func updateTitle(_ raw: String?, clientName: String? = nil) {
        self.title = normalizedTitle(raw)
        if let clientName, !clientName.isEmpty {
            self.lastClientName = clientName
        }
    }

    public func resolveIndex(matching identifier: String, preferUpcoming: Bool = true) -> Int? {
        if let exactEntryIdx = entries.firstIndex(where: { $0.id == identifier }) {
            return exactEntryIdx
        }
        if preferUpcoming, currentIndex + 1 < entries.count {
            if let upIdx = entries[(currentIndex + 1)..<entries.count].firstIndex(where: { $0.track.id == identifier }) {
                return upIdx
            }
        }
        return entries.firstIndex(where: { $0.track.id == identifier })
    }

    public mutating func jump(toIdentifier identifier: String) -> SetEntry? {
        guard let targetIdx = resolveIndex(matching: identifier, preferUpcoming: true) else {
            return nil
        }
        currentIndex = targetIdx
        return currentEntry
    }

    public enum QueueMutationOutcome: Equatable, Sendable {
        case applied(Int)
        case targetIsCurrentTrack
        case notFound
    }

    public mutating func removeEntries(identifiers: [String]) -> QueueMutationOutcome {
        guard !entries.isEmpty, !identifiers.isEmpty else { return .notFound }
        var indicesToRemove = Set<Int>()
        for rawID in identifiers {
            if let exactIdx = entries.firstIndex(where: { $0.id == rawID }) {
                if exactIdx == currentIndex {
                    return .targetIsCurrentTrack
                }
                indicesToRemove.insert(exactIdx)
                continue
            }
            if currentIndex + 1 < entries.count,
               let upIdx = entries[(currentIndex + 1)..<entries.count].firstIndex(where: {
                   $0.track.id == rawID && !indicesToRemove.contains(entries.firstIndex(of: $0) ?? -1)
               })
            {
                indicesToRemove.insert(upIdx)
                continue
            }
            if let histIdx = entries[0..<min(currentIndex, entries.count)].firstIndex(where: {
                $0.track.id == rawID && !indicesToRemove.contains(entries.firstIndex(of: $0) ?? -1)
            }) {
                indicesToRemove.insert(histIdx)
                continue
            }
            if currentIndex < entries.count, entries[currentIndex].track.id == rawID {
                return .targetIsCurrentTrack
            }
            return .notFound
        }

        let removedBeforeCurrent = indicesToRemove.filter { $0 < currentIndex }.count
        for idx in indicesToRemove.sorted(by: >) {
            entries.remove(at: idx)
        }
        currentIndex = max(0, currentIndex - removedBeforeCurrent)
        if entries.isEmpty {
            currentIndex = 0
        } else if currentIndex >= entries.count {
            currentIndex = entries.count - 1
        }
        return .applied(indicesToRemove.count)
    }

    public mutating func moveUpcomingEntries(identifiers: [String], toUpNextIndex: Int) -> QueueMutationOutcome {
        guard !entries.isEmpty, currentIndex + 1 < entries.count, !identifiers.isEmpty else {
            if currentIndex < entries.count,
               identifiers.contains(where: { $0 == entries[currentIndex].id || $0 == entries[currentIndex].track.id })
            {
                return .targetIsCurrentTrack
            }
            return .notFound
        }

        let upcomingStart = currentIndex + 1
        let upcoming = Array(entries[upcomingStart..<entries.count])
        var pickedIndices: [Int] = []

        for rawID in identifiers {
            if rawID == entries[currentIndex].id {
                return .targetIsCurrentTrack
            }
            if let exactOff = upcoming.indices.first(where: { upcoming[$0].id == rawID && !pickedIndices.contains($0) }) {
                pickedIndices.append(exactOff)
                continue
            }
            if let songOff = upcoming.indices.first(where: { upcoming[$0].track.id == rawID && !pickedIndices.contains($0) }) {
                pickedIndices.append(songOff)
                continue
            }
            if rawID == entries[currentIndex].track.id {
                return .targetIsCurrentTrack
            }
            return .notFound
        }

        let movingItems = pickedIndices.map { upcoming[$0] }
        let pickedSet = Set(pickedIndices)
        var remaining: [SetEntry] = []
        for (offset, item) in upcoming.enumerated() where !pickedSet.contains(offset) {
            remaining.append(item)
        }

        let clampedTarget = min(max(0, toUpNextIndex), remaining.count)
        remaining.insert(contentsOf: movingItems, at: clampedTarget)
        entries.replaceSubrange(upcomingStart..<entries.count, with: remaining)
        return .applied(movingItems.count)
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
