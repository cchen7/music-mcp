import CryptoKit
import Foundation
import MCP
import MCPCore
@testable import Music
import Transport
import XCTest

final class HomePodTests: XCTestCase {
    private typealias F = MediaFields

    func testExactNameRequiredAndDuplicatesFailClosed() throws {
        let endpoint = HomePodEndpoint(name: "Studio", address: "192.168.2.4", port: 7000)
        XCTAssertEqual(try HomePodEndpoint.unique(named: "Studio", in: [endpoint]), endpoint)
        for name in ["studio", "Stu", "Other"] {
            XCTAssertThrowsError(try HomePodEndpoint.unique(named: name, in: [endpoint]))
        }
        XCTAssertThrowsError(try HomePodEndpoint.unique(named: "Studio", in: [endpoint, endpoint]))
        XCTAssertNil(HomePodDiscovery.localIPv4(Data()))
    }

    func testExplicitRoomOverridesDefaultAndBlankNeverFallsThrough() throws {
        XCTAssertEqual(try HomePodSelection.resolve(nil, fallback: "Studio"), "Studio")
        XCTAssertEqual(try HomePodSelection.resolve("Den", fallback: "Studio"), "Den")
        XCTAssertThrowsError(try HomePodSelection.resolve(" ", fallback: "Studio"))
        XCTAssertThrowsError(try HomePodSelection.resolve(nil, fallback: nil))
        XCTAssertThrowsError(try HomePodSelection.resolve("Desk\nSpeaker", fallback: "Studio"))
        for invalid in ["Studio ", " Studio", "Studio\n", "\tStudio", "Studio\u{00a0}"] {
            XCTAssertFalse(HomePodSelection.isSelectable(invalid))
            XCTAssertThrowsError(try HomePodSelection.resolve(invalid, fallback: "Studio"))
            XCTAssertThrowsError(try HomePodSelection.resolve(nil, fallback: invalid))
        }
        XCTAssertEqual(try HomePodSelection.resolve("North Studio", fallback: nil), "North Studio")
    }

    func testRequireExplicitRemoteIntentAndPreserveMacQueue() async throws {
        let service = FakeMusicService()
        let initial = try await service.playerStatus()
        let songs: Value = .array([.string("fake-song-001")])
        func call(_ name: String, _ arguments: [String: Value]) async -> CallTool.Result {
            await ToolDispatcher.execute(params: .init(name: name, arguments: arguments), service: service)
        }
        let invalid: [(String, [String: Value])] = [
            ("homepod_play", ["song_ids": songs]),
            ("homepod_pause", [:]),
            ("homepod_pause", ["speaker": .string(" ")]),
            ("homepod_play", ["song_ids": songs, "use_default": .bool(false)]),
            ("homepod_play", ["song_ids": songs, "use_default": .bool(true), "speaker": .string("Studio")]),
            ("homepod_play", ["song_ids": songs, "speaker": .string("Studio"), "position": .string("next")]),
            ("homepod_play", ["song_ids": songs, "speaker": .string("Studio"), "replace_playing": .string("yes")]),
            ("queue_play", ["song_ids": songs, "speaker": .string("Studio")]),
            ("queue_play", ["song_ids": songs, "replace_playing": .bool(true)]),
            ("player_control", ["action": .string("play"), "replace_playing": .bool(false)]),
            ("player_control", ["action": .string("play"), "use_default": .bool(true)])
        ]
        for (name, arguments) in invalid {
            let reply = await call(name, arguments)
            XCTAssertEqual(reply.isError, true, name)
        }
        let args: [String: Value] = ["song_ids": songs, "speaker": .string("Studio")]
        let remote = await call("homepod_play", args)
        XCTAssertEqual(remote.isError, false)
        let busy = await call("homepod_play", args)
        XCTAssertEqual(busy.isError, true)
        let pause = await call("homepod_pause", ["speaker": .string("Studio")])
        XCTAssertEqual(pause.isError, false)
        let after = try await service.playerStatus()
        XCTAssertEqual(after, initial)
        XCTAssertFalse(ToolDispatcher.isNowPlayingMutatingTool("homepod_play"))
        let local = await call("queue_play", ["song_ids": songs])
        XCTAssertEqual(local.isError, false)
        let playing = try await service.playerStatus()
        XCTAssertEqual(playing.state, "playing")
    }

    func testPreferredRoomAcrossReloadClearAndRegularMacRequests() async throws {
        // Reload the AppStorage preference into a fresh, volatile defaults domain per launch.
        let key = HomePodSelection.preferenceKey
        func restart(_ values: [String: String]) throws -> FakeMusicService {
            let data = try PropertyListEncoder().encode(values)
            let reloaded = try PropertyListDecoder().decode([String: String].self, from: data)
            let defaults = try XCTUnwrap(UserDefaults(suiteName: "AgentDJ.tests." + UUID().uuidString))
            defaults.setVolatileDomain(reloaded, forName: UserDefaults.argumentDomain)
            return FakeMusicService(preferredHomePod: HomePodSelection.storedName(in: defaults))
        }
        let ids: Value = .array([.string("fake-song-001")])
        let useDefault = CallTool.Parameters(name: "homepod_play", arguments: ["song_ids": ids, "use_default": .bool(true)])
        let service = try restart([key: "Studio"])
        let local = await ToolDispatcher.execute(params: .init(name: "queue_play", arguments: ["song_ids": ids]), service: service)
        XCTAssertEqual(local.isError, false)
        let before = try await service.playerStatus()
        XCTAssertEqual(before.state, "playing")
        let played = await ToolDispatcher.execute(params: useDefault, service: service)
        XCTAssertEqual(played.isError, false)
        let sameRoom = await ToolDispatcher.execute(
            params: .init(name: "homepod_play", arguments: ["song_ids": ids, "speaker": .string("Studio")]), service: service
        )
        XCTAssertEqual(sameRoom.isError, true)
        let paused = await ToolDispatcher.execute(
            params: .init(name: "homepod_pause", arguments: ["use_default": .bool(true)]), service: service
        )
        XCTAssertEqual(paused.isError, false)
        let after = try await service.playerStatus()
        XCTAssertEqual(after, before)
        for values in [[key: ""], [:], [key: "Studio "]] {
            let cleared = try restart(values)
            let rejected = await ToolDispatcher.execute(params: useDefault, service: cleared)
            XCTAssertEqual(rejected.isError, true)
        }
    }

    func testRemotePlaybackRequiresAccessAndSubscription() async {
        for service in [FakeMusicService(authorizationStatus: "denied"), FakeMusicService(hasSubscription: false)] {
            let result = await ToolDispatcher.execute(
                params: .init(name: "homepod_play", arguments: [
                    "speaker": .string("Studio"), "song_ids": .array([.string("fake-song-001")])
                ]), service: service
            )
            XCTAssertEqual(result.isError, true)
        }
    }

    func testBusySpeakerAndUnsupportedCommands() throws {
        var state = HomePodState()
        try state.consume(F(F.envelope(15, 20, F.str(2, "Studio"), id: "hello")))
        XCTAssertThrowsError(try state.permits(.play(["123"], replace: true)))
        let supported = F.int(1, 48) + F.int(2, 1) + F.int(17, 3)
        let active = F.blob(9, state.path) + F.int(6, 1) + F.blob(2, F.blob(1, supported))
        try state.consume(F(F.envelope(4, 9, active, id: "state")))
        XCTAssertThrowsError(try state.permits(.play(["123"], replace: false)))
        try state.permits(.play(["123"], replace: true))
        XCTAssertThrowsError(try state.permits(.pause))
    }

    func testCatalogQueueIsOrderedAndContainsNoLibraryOperation() throws {
        let ids = ["123", "456", "123"]
        let payload = try HomePodEndpoint.catalogQueue(ids)
        let queue = try payload.plist()
        XCTAssertTrue(payload.starts(with: "bplist00".utf8))
        XCTAssertEqual(queue["PQst"] as? [String], ids)
        XCTAssertEqual(queue["PQty"] as? Int, 3)
        XCTAssertEqual(queue["PQip"] as? Bool, true)
        for invalid in [[], ["0"], ["not-a-catalog-id"], ["１２"], Array(repeating: "123", count: 51)] {
            XCTAssertThrowsError(try HomePodEndpoint.catalogQueue(invalid))
        }
    }

    func testQueueRequestMatchesReferenceWireTypes() {
        // Generated independently from the reference schema for a catalog queue of ten.
        let request = HomePodMessages.queueRequest(length: 10, path: HomePodState().path)
        XCTAssertEqual(request.map { String(format: "%02x", $0) }.joined(),
                       "0800100a18012100000000000000002900000000000000003000380040014800680172131211120f636f6d2e6170706c652e4d75736963880100900100b00100")
    }

    func testMalformedResponsesAndAuthenticationFailuresStopTheSession() throws {
        for bytes: [UInt8] in [[0], [8, 128], [18, 4, 1], [13, 1], [9, 1], Array(repeating: 255, count: 11)] {
            XCTAssertThrowsError(try F(Data(bytes)))
        }
        XCTAssertThrowsError(try HomePodConnection.fields(Data([6, 1, 2, 7, 1, 2]), state: 2))
        XCTAssertThrowsError(try HomePodConnection.fields(Data([6, 1, 4]), state: 2))
        let secret = SymmetricKey(size: .bits256)
        var sender = HomePodCipher(secret: secret, salt: "example", purpose: "test")
        var receiver = HomePodCipher(secret: secret, salt: "example", purpose: "test")
        let body = Data(repeating: 1, count: 100)
        let packet = try sender.encode(body)
        XCTAssertEqual(try receiver.decode(size: Data(packet.prefix(2)), payload: Data(packet.dropFirst(2))), body)
        var modified = try sender.encode(body)
        modified[modified.endIndex - 1] ^= 1
        XCTAssertThrowsError(try receiver.decode(size: Data(modified.prefix(2)), payload: Data(modified.dropFirst(2))))
    }

    func testRejectGroupAndQueueCommandErrors() throws {
        var state = HomePodState()
        XCTAssertFalse(state.single)
        for group in [F.blob(28, Data()), F.str(35, "cluster"), F.int(51, 2), F.int(23, 1), F.int(24, 1)] {
            let frame = F.envelope(15, 20, group, id: "test")
            XCTAssertThrowsError(try state.consume(F(frame)))
        }
        let denied = F.blob(6, F.blob(3, F.int(1, 401)))
        XCTAssertThrowsError(try HomePodState.checkResult(F(denied)))
        XCTAssertThrowsError(try HomePodState.checkResult(F(F.int(2, 104))))
        XCTAssertThrowsError(try HomePodState.checkResult(F(F.blob(2, Data([0, 104]))))) {
            XCTAssertEqual($0 as? HomePodFailure, .commandRefused)
        }
        XCTAssertThrowsError(try HomePodState.checkResult(F(F.blob(2, Data([0x80]))))) {
            XCTAssertEqual($0 as? HomePodFailure, .malformed)
        }
        try HomePodState.checkResult(F(F.blob(2, Data([0, 0]))))
        try HomePodState.checkResult(F(F.int(2, 0)))
    }

    func testProgressNeedsTwoConsecutiveMatchingSamplesFromTheMusicPlayer() throws {
        var state = HomePodState()
        let path = state.path
        func sample(_ id: UInt64, _ seconds: Double) throws -> HomePodQueue {
            let entry = F.blob(2, F.blob(2, F.int(54, id) + F.double(35, seconds)))
            return try HomePodQueue(F(F.blob(9, path) + F.blob(3, F.blob(5, path) + entry)))
        }
        func player(_ name: String) throws -> MediaFields {
            try F(F.envelope(46, 50, F.blob(1, F.str(2, name)), id: "primary"))
        }
        func status(_ code: UInt64) throws -> MediaFields {
            try F(F.envelope(4, 9, F.blob(9, path) + F.int(6, code), id: "state"))
        }
        var progress = HomePodProgress(ids: ["101"])
        try state.consume(player("other.player"))
        try state.consume(status(1))
        XCTAssertNil(progress.observe(try sample(101, 0), state: state))
        try state.consume(player(HomePodState.music))
        XCTAssertNil(progress.observe(try sample(101, 1), state: state))
        XCTAssertNil(progress.observe(try sample(101, 1), state: state))
        XCTAssertNil(progress.observe(try sample(102, 2), state: state))
        XCTAssertNil(progress.observe(try sample(101, 3), state: state))
        try state.consume(status(2))
        XCTAssertNil(progress.observe(try sample(101, 4), state: state))
        try state.consume(status(1))
        XCTAssertNil(progress.observe(try sample(101, 5), state: state))
        XCTAssertNil(progress.observe(try sample(101, .nan), state: state))
        XCTAssertNil(progress.observe(try sample(101, 6), state: state))
        XCTAssertEqual(progress.observe(try sample(101, 7), state: state), 7)
    }

    func testBusyOrUnknownCurrentSourceCannotBeSilentlyReplaced() throws {
        var state = HomePodState()
        try state.consume(F(F.envelope(15, 20, F.str(2, "Studio"), id: "hello")))
        let command = F.int(1, 48) + F.int(2, 1) + F.blob(17, Data([7, 3]))
        let capabilities = F.blob(9, state.path) + F.blob(2, F.blob(1, command))
        try state.consume(F(F.envelope(72, 75, capabilities, id: "caps")))
        XCTAssertThrowsError(try state.permits(.play(["101"], replace: false)))
        let otherClient = F.blob(1, F.str(2, "other.player"))
        try state.consume(F(F.envelope(46, 50, otherClient, id: "primary")))
        XCTAssertThrowsError(try state.permits(.play(["101"], replace: false)))
        let route = F.blob(2, F.str(2, "other.player"))
        for value: UInt64 in [0, 1, 4, 5, 99] {
            try state.consume(F(F.envelope(4, 9, F.blob(9, route) + F.int(6, value), id: "busy")))
            XCTAssertThrowsError(try state.permits(.play(["101"], replace: false)))
        }
        try state.permits(.play(["101"], replace: true))
        try state.consume(F(F.envelope(4, 9, F.blob(9, route) + F.int(6, 2), id: "paused")))
        try state.permits(.play(["101"], replace: false))
        try state.consume(F(F.envelope(4, 9, F.blob(9, route) + F.int(6, 3), id: "stopped")))
        try state.permits(.play(["101"], replace: false))
        XCTAssertThrowsError(try state.permits(.pause))
    }

    func testPausedPrimaryCannotOverrideBusyMusicPlayer() throws {
        var state = HomePodState()
        try state.consume(F(F.envelope(15, 20, F.str(2, "Studio"), id: "hello")))
        let other = F.blob(2, F.str(2, "other.player"))
        try state.consume(F(F.envelope(47, 51, F.blob(1, other), id: "primary")))
        try state.consume(F(F.envelope(4, 9, F.blob(9, other) + F.int(6, 2), id: "paused")))
        let command = F.blob(1, F.int(1, 48) + F.int(2, 1) + F.int(17, 3))
        let music = F.blob(9, state.path) + F.blob(2, command)
        for value: UInt64 in [0, 1, 4, 5, 6, 99] {
            try state.consume(F(F.envelope(4, 9, music + F.int(6, value), id: "busy")))
            XCTAssertThrowsError(try state.permits(.play(["101"], replace: false)), "state \(value)")
            try state.permits(.play(["101"], replace: true))
        }
        for value: UInt64 in [2, 3] {
            try state.consume(F(F.envelope(4, 9, music + F.int(6, value), id: "idle")))
            try state.permits(.play(["101"], replace: false))
        }
    }

    func testSameBundleDifferentPlayersCannotReplaceEachOther() throws {
        var state = HomePodState()
        let client = F.blob(2, F.str(2, HomePodState.music))
        let a = client + F.blob(3, F.str(1, "A"))
        let b = client + F.blob(3, F.str(1, "B"))
        try state.consume(F(F.envelope(15, 20, F.str(2, "Studio"), id: "hello")))
        try state.consume(F(F.envelope(47, 51, F.blob(1, a), id: "active")))
        let capability = F.blob(1, F.int(1, 48) + F.int(2, 1) + F.int(17, 3))
        try state.consume(F(F.envelope(72, 75, F.blob(9, client) + F.blob(2, capability), id: "capabilities")))
        try state.consume(F(F.envelope(4, 9, F.blob(9, a) + F.int(6, 1), id: "playing")))
        XCTAssertTrue(state.canQueue)
        XCTAssertThrowsError(try state.consume(F(F.envelope(4, 9, F.blob(9, b) + F.int(6, 2), id: "other"))))
        XCTAssertTrue(state.playing)
        XCTAssertFalse(state.paused)
        XCTAssertThrowsError(try state.permits(.play(["101"], replace: false)))
        XCTAssertThrowsError(try state.consume(F(F.envelope(47, 51, F.blob(1, b), id: "changed"))))
        XCTAssertThrowsError(try HomePodQueue(F(F.blob(9, a) + F.blob(3, F.blob(5, b)))))
        let mismatched = try HomePodQueue(F(F.blob(9, b) + F.blob(3, F.blob(5, b))))
        XCTAssertThrowsError(try state.verify(mismatched.player))
    }

    func testMidSessionGroupAndSharedQueueStopControl() throws {
        var initial = HomePodState()
        try initial.consume(F(F.envelope(15, 20, F.str(2, "Studio"), id: "hello")))
        XCTAssertTrue(initial.single)
        let outputs = F.blob(1, Data()) + F.blob(1, Data())
        for message in [F.envelope(37, 20, F.blob(28, Data()), id: "group"),
                        F.envelope(65, 69, outputs, id: "outputs")] {
            var state = initial
            XCTAssertThrowsError(try state.consume(F(message))) { XCTAssertEqual($0 as? HomePodFailure, .grouped) }
            XCTAssertFalse(state.single)
            XCTAssertThrowsError(try state.permits(.play(["101"], replace: true)))
        }
        let path = initial.path
        let shared = F.blob(3, F.blob(5, path) + F.blob(8, Data()))
        XCTAssertThrowsError(try HomePodQueue(F(F.blob(9, path) + shared))) {
            XCTAssertEqual($0 as? HomePodFailure, .grouped)
        }
    }

    func testSharedQueuePushInvalidatesMatchingReplyInSameBatch() throws {
        var initial = HomePodState()
        let path = initial.path
        try initial.consume(F(F.envelope(15, 20, F.str(2, "Studio"), id: "hello")))
        try initial.consume(F(F.envelope(47, 51, F.blob(1, path), id: "primary")))
        func packet(_ body: Data, id: String) -> Data {
            let frame = F.envelope(4, 9, body, id: id)
            return F.encoded(UInt64(frame.count)) + frame
        }
        let route = F.blob(9, path)
        let command = F.blob(1, F.int(1, 48) + F.int(2, 1) + F.int(17, 3))
        let normal = route + F.int(6, 2) + F.blob(2, command) + F.blob(3, F.blob(5, path))
        let reply = packet(normal, id: "query")
        let match = try XCTUnwrap(initial.consumeBatch(reply, matching: "query"))
        let queue = try HomePodQueue(XCTUnwrap(match.nested(9)))
        try initial.verify(queue.player)
        try initial.permits(.play(["101"], replace: false))

        let shared = F.blob(3, F.blob(5, path) + F.blob(8, Data()))
        for push in [route + shared, shared] {
            var state = initial
            let batch = reply + packet(push, id: "notification")
            XCTAssertThrowsError(try state.consumeBatch(batch, matching: "query")) {
                XCTAssertEqual($0 as? HomePodFailure, .grouped)
            }
            XCTAssertFalse(state.single)
            XCTAssertThrowsError(try state.verify(queue.player))
            XCTAssertThrowsError(try state.permits(.play(["101"], replace: true)))
            XCTAssertThrowsError(try state.permits(.pause))
        }
    }

    func testClockAndDuplicateMetadataCannotProveProgress() throws {
        var state = HomePodState()
        let path = state.path
        try state.consume(F(F.envelope(47, 51, F.blob(1, path), id: "music")))
        try state.consume(F(F.envelope(4, 9, F.blob(9, path) + F.int(6, 1), id: "playing")))
        var progress = HomePodProgress(ids: ["101"])
        let rate = F.encoded(39 * 8 + 5) + Data.integer(Float(1).bitPattern.littleEndian)
        let timestamp = Date().timeIntervalSinceReferenceDate - 30
        func sample(_ seconds: Double) throws -> HomePodQueue {
            let metadata = F.int(54, 101) + F.double(35, seconds) + F.double(74, timestamp) + rate
            let item = F.blob(2, F.blob(2, metadata))
            return try HomePodQueue(F(F.blob(9, path) + F.blob(3, F.blob(5, path) + item)))
        }
        let original = try sample(5)
        XCTAssertEqual(original.position, 5)
        XCTAssertNil(progress.observe(original, state: state))
        XCTAssertNil(progress.observe(try sample(5), state: state))
        XCTAssertEqual(progress.observe(try sample(6), state: state), 6)
    }

    func testQueueReceiptRequiresFreshPlayerStateButDoesNotInventProgress() throws {
        var state = HomePodState()
        let path = state.path
        try state.consume(F(F.envelope(15, 20, F.str(2, "Studio"), id: "hello")))
        try state.consume(F(F.envelope(47, 51, F.blob(1, path), id: "primary")))
        let playing = try F(F.envelope(4, 9, F.blob(9, path) + F.int(6, 1), id: "playing"))
        try state.consume(playing)
        try state.beginCommand(on: HomePodPlayer(path))
        XCTAssertFalse(state.playing)
        func sample(_ id: UInt64, _ position: Double?) throws -> HomePodQueue {
            let fields = F.int(54, id) + (position.map { F.double(35, $0) } ?? Data())
            let queue = F.blob(5, path) + F.blob(2, F.blob(2, fields))
            return try HomePodQueue(F(F.blob(9, path) + F.blob(3, queue)))
        }
        let first = try sample(101, 0)
        var monitor = HomePodProgress(ids: ["101"])
        for _ in 0..<3 { XCTAssertNil(monitor.receipt(for: first, state: state)) }
        try state.consume(playing)
        XCTAssertNil(monitor.receipt(for: first, state: state))
        XCTAssertNil(monitor.receipt(for: first, state: state))
        XCTAssertNil(monitor.receipt(for: try sample(202, 2), state: state))
        XCTAssertNil(monitor.receipt(for: first, state: state))
        XCTAssertNil(monitor.receipt(for: first, state: state))
        let partial = try XCTUnwrap(monitor.receipt(for: first, state: state))
        XCTAssertEqual(partial.state, "queue_confirmed")
        XCTAssertEqual(partial.speaker_state, "playing")
        XCTAssertEqual(partial.message, "已投送，音箱报告播放中，进度未确认")
        XCTAssertEqual(partial.progress_verified, false)
        XCTAssertNil(partial.elapsed_s)
        let json = try JSONEncoder().encode(partial)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("elapsed_s"))
        var missing = HomePodProgress(ids: ["101"])
        let bare = try sample(101, nil)
        XCTAssertNil(missing.receipt(for: bare, state: state))
        XCTAssertNil(missing.receipt(for: bare, state: state))
        XCTAssertEqual(missing.receipt(for: bare, state: state)?.state, "queue_confirmed")
        var live = HomePodProgress(ids: ["101"])
        XCTAssertNil(live.receipt(for: first, state: state))
        let progressed = try XCTUnwrap(live.receipt(for: sample(101, 2), state: state))
        XCTAssertEqual(progressed.state, "playing")
        XCTAssertEqual(progressed.progress_verified, true)
        XCTAssertEqual(progressed.elapsed_s, 2)
    }

    func testReadbackRequiresMusicPlayerAndExactPrefix() throws {
        let path = HomePodState().path
        func entry(_ id: UInt64) -> Data { F.blob(2, F.blob(2, F.int(54, id))) }
        let queue = F.blob(3, F.blob(5, path) + entry(101) + entry(202) + entry(303))
        let readback = try HomePodQueue(F(F.blob(9, path) + queue))
        XCTAssertTrue(readback.matches(["101", "202"]))
        XCTAssertFalse(readback.matches(["202", "101"]))
        XCTAssertFalse(readback.matches(["101", "202", "303", "404"]))
        let otherIDs = F.int(54, 456) + F.int(103, 123) + F.int(104, 123)
        let other = F.blob(3, F.blob(5, path) + F.blob(2, F.blob(2, otherIDs)))
        XCTAssertFalse(try HomePodQueue(F(F.blob(9, path) + other)).matches(["123"]))
        XCTAssertThrowsError(try HomePodQueue(F(F.blob(9, F.blob(2, F.str(2, "another.player"))) + queue)))
    }
}
