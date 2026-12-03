import Foundation
import MCP
import MCPCore
import Music
import Transport
import XCTest

private actor Counter {
    private(set) var count = 0
    private(set) var recordedClientName: String?

    func increment(clientName: String?) {
        count += 1
        recordedClientName = clientName
    }
}

final class AgentDJCoreTests: XCTestCase {
    func testToolAnnotationsFollowPRDSection543() {
        let toolsByName = Dictionary(uniqueKeysWithValues: ToolCatalog.allTools.map { ($0.name, $0) })
        XCTAssertEqual(Set(toolsByName.keys), ["player_status", "player_control"])

        let statusTool = try! XCTUnwrap(toolsByName["player_status"])
        XCTAssertEqual(statusTool.annotations.readOnlyHint, true)
        XCTAssertEqual(statusTool.annotations.destructiveHint, false)

        let controlTool = try! XCTUnwrap(toolsByName["player_control"])
        XCTAssertEqual(controlTool.annotations.readOnlyHint, false)
        XCTAssertEqual(controlTool.annotations.destructiveHint, false)

        for name in toolsByName.keys {
            XCTAssertFalse(name.contains("delete"))
            XCTAssertFalse(name.contains("remove_library"))
            XCTAssertFalse(name.contains("rename"))
        }
    }

    func testInitializeAndListToolsDoNotConnectBackendUntilCallTool() async throws {
        let (clientTransport, serverTransport) = await InMemoryTransport.createConnectedPair()
        let counter = Counter()
        let fakeService = FakeMusicService()
        let recorder = ClientHandshakeRecorder()

        let server = await MCPServerFactory.makeServer(recorder: recorder) { params, clientInfo in
            await counter.increment(clientName: clientInfo?.name)
            return await ToolDispatcher.execute(params: params, service: fakeService)
        }

        try await server.start(transport: serverTransport) { clientInfo, _ in
            await recorder.record(clientInfo)
        }

        let client = Client(name: "UnitTestClient", version: "0.1.0")
        _ = try await client.connect(transport: clientTransport)
        let afterInit = await counter.count
        XCTAssertEqual(afterInit, 0, "initialize must not trigger resident backend connection (F-ARCH-03)")

        let (tools, _) = try await client.listTools()
        XCTAssertEqual(tools.count, 2)
        let afterList = await counter.count
        XCTAssertEqual(afterList, 0, "tools/list must not trigger resident backend connection (F-ARCH-03)")

        let (content, isError) = try await client.callTool(name: "player_status", arguments: [:])
        XCTAssertEqual(isError, false)
        let afterCall = await counter.count
        let seenClient = await counter.recordedClientName
        XCTAssertEqual(afterCall, 1)
        XCTAssertEqual(seenClient, "UnitTestClient")

        guard case .text(let json, _, _) = content.first else {
            return XCTFail("Expected text tool output")
        }
        let decoded = try JSONDecoder().decode(PlayerStatusSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.state, "paused")
        XCTAssertEqual(decoded.current_track?.title, "Blue in Green")

        await client.disconnect()
        await server.stop()
    }

    func testPlaybackControlTransitionsAndInvalidActionError() async throws {
        let fakeService = FakeMusicService()

        let playResult = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("play")]),
            service: fakeService
        )
        XCTAssertEqual(playResult.isError, false)
        XCTAssertNotNil(playResult.structuredContent)

        let nextResult = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("next")]),
            service: fakeService
        )
        guard case .text(let nextJSON, _, _) = nextResult.content.first else {
            return XCTFail("Expected JSON text")
        }
        let nextSnapshot = try JSONDecoder().decode(PlayerStatusSnapshot.self, from: Data(nextJSON.utf8))
        XCTAssertEqual(nextSnapshot.state, "playing")
        XCTAssertEqual(nextSnapshot.current_track?.title, "Waltz for Debby")

        let invalidResult = await ToolDispatcher.execute(
            params: CallTool.Parameters(name: "player_control", arguments: ["action": .string("destroy")]),
            service: fakeService
        )
        XCTAssertEqual(invalidResult.isError, true)
        guard case .text(let errText, _, _) = invalidResult.content.first else {
            return XCTFail("Expected error text")
        }
        XCTAssertTrue(errText.contains("INVALID_ARGUMENTS"))
    }

    func testCodexInitializeWithObjectExperimentalCapabilitiesSucceeds() async throws {
        let (bridgeSide, serverSide) = await InMemoryTransport.createConnectedPair()
        let recorder = ClientHandshakeRecorder()
        let fakeService = FakeMusicService()
        let server = await MCPServerFactory.makeServer(recorder: recorder) { params, _ in
            await ToolDispatcher.execute(params: params, service: fakeService)
        }

        try await bridgeSide.connect()
        try await server.start(transport: serverSide) { clientInfo, _ in
            await recorder.record(clientInfo)
        }

        let codexRawInit = Data(
            #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{"experimental":{"codex/auth-change":{}},"elicitation":{"form":{},"url":{}}},"clientInfo":{"name":"codex-mcp-client","title":"Codex","version":"0.172.0"}}}"#
                .utf8
        )
        let normalized = MCPCompatNormalizer.normalizeIncomingFrame(codexRawInit)
        try await bridgeSide.send(normalized)

        var iterator = await bridgeSide.receive().makeAsyncIterator()
        let nextReply = try await iterator.next()
        let reply = try XCTUnwrap(nextReply)
        let replyObj = try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? [String: Any])
        XCTAssertNil(replyObj["error"], "Expected initialize success, got \(replyObj)")
        XCTAssertNotNil(replyObj["result"])

        let recorded = await recorder.lastClientInfo
        XCTAssertEqual(recorded?.name, "codex-mcp-client")
        XCTAssertEqual(recorded?.version, "0.172.0")

        await bridgeSide.disconnect()
        await server.stop()
    }

    func testCatalogStoreQueueBridgeIsAvailableOnMacOS() {
        XCTAssertTrue(
            CatalogStoreQueueBridge.isAvailable,
            "MPMusicPlayerStoreQueueDescriptor bridge must be available on macOS to avoid ITLibrary folder TCC prompts"
        )
        // Missing ivar lookup must return nil safely rather than throwing NSUnknownKeyException
        let dummy = NSObject()
        XCTAssertNil(CatalogStoreQueueBridge.safeObjectIvar(from: dummy, named: "_nonExistentPrivateIvar"))
    }
}
