import Foundation
import MCP
import MCPCore
@testable import Music
import Transport
import XCTest

private typealias F = MediaFields

private final class VolumeSession: HomePodSession {
    var playback = HomePodState()
    var events = [String]()
    var readings: [Int]
    var afterRead: ((inout HomePodState) throws -> Void)?
    var rejectPlay = false

    init(_ levels: [Int], status: UInt64 = 2, capability: UInt64 = 2) throws {
        readings = levels
        let hello = F.str(2, "Studio") + F.str(19, "output")
        try playback.consume(F(F.envelope(15, 20, hello, id: "device")))
        try playback.consume(F(F.envelope(17, 22, F.int(1, 1) + F.int(2, capability), id: "caps")))
        try playback.consume(F(F.envelope(47, 51, F.blob(1, playback.path), id: "primary")))
        try update(status)
    }

    private func update(_ status: UInt64) throws {
        let command = F.int(1, 48) + F.int(2, 1) + F.int(17, 3)
        let state = F.blob(9, playback.path) + F.int(6, status) + F.blob(2, F.blob(1, command))
        try playback.consume(F(F.envelope(4, 9, state, id: "music")))
    }

    func queue(length: Int) throws -> HomePodQueue {
        events.append("queue")
        let item = F.int(54, 101) + F.double(35, 0)
        let queue = F.blob(5, playback.path) + F.blob(2, F.blob(2, item))
        return try HomePodQueue(F(F.blob(9, playback.path) + F.blob(3, queue)))
    }

    func command(_ command: UInt64, path: Data, playlist: Data?) throws {
        events.append("command-\(command)")
        if rejectPlay { throw HomePodFailure.commandRefused }
        try update(1)
    }

    func readVolume(output: String) throws -> Int {
        XCTAssertEqual(output, "output")
        events.append("get")
        try afterRead?(&playback)
        guard !readings.isEmpty else { throw HomePodFailure.transport }
        return readings.removeFirst()
    }

    func writeVolume(_ percent: Int, output: String) throws {
        XCTAssertEqual(output, "output")
        events.append("set-\(percent)")
    }
}

final class HomePodVolumeTests: XCTestCase {
    private let play = HomePodRequest.play(["101"], replace: false, volume: 50)

    private func run(_ request: HomePodRequest, on session: VolumeSession) throws -> HomePodReceipt {
        try request.execute(wait: { _ in }, connect: { session })
    }

    func testVolumeWireFormatAndStrictResponse() throws {
        XCTAssertEqual(try HomePodVolume.setBody(50, output: "X"), Data([13, 0, 0, 0, 63, 18, 1, 88]))
        func decode(_ data: Data, type: UInt64 = 50) throws -> Int {
            try HomePodVolume.percent(from: F(F.envelope(type, 54, data, id: "get")))
        }
        for (fraction, percent): (Float, Int) in [(0, 0), (0.49999, 50), (0.602, 60), (1, 100)] {
            XCTAssertEqual(try decode(Data([13]) + Data.integer(fraction.bitPattern.littleEndian)), percent)
        }
        for invalid: Float in [.infinity, .nan, -0.1, 1.1] {
            XCTAssertThrowsError(try decode(Data([13]) + Data.integer(invalid.bitPattern.littleEndian)))
        }
        let zero = Data([13, 0, 0, 0, 0])
        for invalid in [Data(), F.int(1, 0), F.double(1, 0), zero + zero] {
            XCTAssertThrowsError(try decode(invalid))
        }
        XCTAssertThrowsError(try decode(zero, type: 51))
    }

    func testStandaloneAdjustClampsAndReadsWithoutTouchingQueue() throws {
        for (before, delta, target) in [(50, -1, 49), (98, 5, 100), (2, -5, 0)] {
            let session = try VolumeSession([before, target], status: 1)
            let receipt = try run(.volume(.adjust(delta)), on: session)
            XCTAssertEqual(receipt.volume, target)
            XCTAssertNil(receipt.speaker_state)
            XCTAssertEqual(session.events, ["get", "set-\(target)", "get"])
        }
        let same = try VolumeSession([50, 50])
        XCTAssertEqual(try run(.volume(.read), on: same).volume, 50)
        XCTAssertEqual(try run(.volume(.set(50)), on: same).volume, 50)
        XCTAssertEqual(same.events, ["get", "get"])
    }

    func testVolumeMustBeConfirmedBeforePlaybackAndNeverResent() throws {
        let session = try VolumeSession([20, 20, 50])
        let receipt = try run(play, on: session)
        XCTAssertEqual(receipt.volume, 50)
        XCTAssertEqual(receipt.state, "queue_confirmed")
        XCTAssertEqual(session.events, ["queue", "get", "set-50", "get", "get", "command-48", "queue", "queue", "queue"])
        for levels in [[20, 20, 20, 20], [20]] {
            let stalled = try VolumeSession(levels)
            XCTAssertThrowsError(try run(play, on: stalled)) {
                XCTAssertEqual($0 as? AgentDJToolError, .unconfirmedHomePodVolume)
            }
            XCTAssertEqual(stalled.events.filter { $0.hasPrefix("set") }, ["set-50"])
            XCTAssertFalse(stalled.events.contains("command-48"))
        }
        let unchanged = try VolumeSession([])
        XCTAssertNil(try run(.play(["101"], replace: false), on: unchanged).volume)
        XCTAssertFalse(unchanged.events.contains("get"))
        let denied = try VolumeSession([20, 50])
        denied.rejectPlay = true
        XCTAssertThrowsError(try run(play, on: denied)) {
            XCTAssertTrue(($0 as? AgentDJToolError)?.hint.contains("volume changed") == true)
        }
    }

    func testDefaultPlayGuardsApplyBeforeChangingVolume() throws {
        let busy = try VolumeSession([20], status: 1)
        XCTAssertThrowsError(try run(play, on: busy))
        XCTAssertEqual(busy.events, ["queue"])
        let relative = try VolumeSession([20], capability: 1)
        XCTAssertThrowsError(try run(play, on: relative))
        XCTAssertEqual(relative.events, ["queue", "get"])
        let path = busy.playback.path
        for change in [F.envelope(37, 20, F.str(19, "other"), id: "route"),
                       F.envelope(37, 20, F.blob(28, Data()), id: "group"),
                       F.envelope(4, 9, F.blob(9, path) + F.int(6, 1), id: "started"),
                       F.envelope(64, 68, F.blob(1, F.int(1, 0)) + F.str(4, "output"), id: "lost")] {
            let session = try VolumeSession([20])
            session.afterRead = { try $0.consume(F(change)) }
            XCTAssertThrowsError(try run(play, on: session))
            XCTAssertEqual(session.events, ["queue", "get"])
        }
    }
}
