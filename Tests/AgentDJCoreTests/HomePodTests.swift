import CryptoKit
import Foundation
import MCPCore
@testable import Music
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
        try HomePodState.checkResult(F(F.int(2, 0)))
    }

    func testReadbackRequiresMusicPlayerAndExactPrefix() throws {
        let path = HomePodState().path
        func entry(_ id: UInt64) -> Data { F.blob(2, F.blob(2, F.int(54, id))) }
        let queue = F.blob(3, F.blob(5, path) + entry(101) + entry(202) + entry(303))
        let readback = try HomePodQueue(F(F.blob(9, path) + queue))
        XCTAssertTrue(readback.matches(["101", "202"]))
        XCTAssertFalse(readback.matches(["202", "101"]))
        XCTAssertFalse(readback.matches(["101", "202", "303", "404"]))
        XCTAssertThrowsError(try HomePodQueue(F(F.blob(9, F.blob(2, F.str(2, "another.player"))) + queue)))
    }
}
