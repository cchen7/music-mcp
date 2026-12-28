import Darwin
import Foundation
import MCPCore

public enum HomePodSelection {
    public static let preferenceKey = "preferredHomePod"

    static func storedName(in defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: preferenceKey)
    }

    public static func nearbyNames() async throws -> [String] {
        try await HomePodDiscovery.discover().map(\.name)
    }

    // A Bonjour instance name is an identity, not a search string. Never trim it into another room.
    public static func isSelectable(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 63 &&
            name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
            !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    static func resolve(_ requested: String?, fallback: String?) throws -> String {
        guard let name = requested ?? fallback, isSelectable(name) else {
            throw AgentDJToolError(code: .invalidArguments, message: "An exact HomePod name is required.",
                                   hint: "Specify speaker, or choose a default in AgentDJ and explicitly pass use_default=true.")
        }
        return name
    }
}

struct HomePodEndpoint: Equatable, Sendable {
    let name: String
    let address: String
    let port: Int

    static func unique(named name: String, in endpoints: [Self]) throws -> Self {
        let matches = endpoints.filter { $0.name == name && HomePodSelection.isSelectable($0.name) }
        guard matches.count == 1 else {
            throw AgentDJToolError(
                code: .notFound,
                message: matches.isEmpty ? "HomePod not found." : "More than one HomePod has that name.",
                hint: "Check the exact name, Wi-Fi and Local Network access for AgentDJ. No music was sent."
            )
        }
        return matches[0]
    }

    static func validateCatalogIDs(_ ids: [String]) throws {
        guard (1...ToolCatalog.maxQueuePlaySongs).contains(ids.count),
              ids.allSatisfy({ $0.utf8.count <= 20 && MusicKitMusicService.isValidCatalogStoreSongID($0) && (UInt64($0) ?? 0) > 0 })
        else {
            throw AgentDJToolError(code: .invalidArguments, message: "Expected 1–50 catalog song IDs.",
                                   hint: "Use playable song IDs returned by catalog_search.")
        }
    }

    static func catalogQueue(_ ids: [String]) throws -> Data {
        try validateCatalogIDs(ids)
        // Apple Music's store tracklist format. Preserve order and intentional repeats.
        return try PropertyListSerialization.data(
            fromPropertyList: ["PQty": 3, "PQst": ids, "PQip": true, "PQri": 0, "PQts": 0, "PQtr": 0] as [String: Any],
            format: .binary, options: 0
        )
    }
}

/// A fresh, bounded lookup per request. Never expose addresses or Bonjour records to the AI client.
final class HomePodDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services = [NetService]()
    private var endpoints = [NetService: HomePodEndpoint]()
    private var failed = false

    static func discover() async throws -> [HomePodEndpoint] {
        try await withCheckedThrowingContinuation { continuation in
            // Foundation Bonjour callbacks run on the thread that starts the search.
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try HomePodDiscovery().scan() })
            }
        }
    }

    private func scan() throws -> [HomePodEndpoint] {
        browser.delegate = self
        browser.searchForServices(ofType: "_airplay._tcp.", inDomain: "local.")
        defer {
            browser.stop()
            for service in services { service.stop() }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while !failed && ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        guard !failed else {
            throw AgentDJToolError(code: .appUnavailable, message: "HomePod discovery failed.",
                                   hint: "Allow AgentDJ to access the Local Network in System Settings.")
        }
        return endpoints.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        failed = true
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 2.5)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        endpoints.removeValue(forKey: service)
        services.filter { $0 == service }.forEach { $0.stop() }
        services.removeAll { $0 == service }
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services.contains(sender), (1...65535).contains(sender.port),
              let txt = sender.txtRecordData(),
              let model = NetService.dictionary(fromTXTRecord: txt)["model"],
              model.starts(with: "AudioAccessory".utf8),
              let ip = sender.addresses?.compactMap(Self.localIPv4).first else { return }
        endpoints[sender] = HomePodEndpoint(name: sender.name, address: ip, port: sender.port)
    }

    static func localIPv4(_ data: Data) -> String? {
        guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
        let entry = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
        guard entry.sin_family == AF_INET else { return nil }
        let ip = UInt32(bigEndian: entry.sin_addr.s_addr)
        guard ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 || ip >> 16 == 0xa9fe else { return nil }
        return [24, 16, 8, 0].map { String((ip >> $0) & 255) }.joined(separator: ".")
    }
}
