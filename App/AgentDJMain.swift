import AppKit
import Foundation
import MCPCore
import Music
import SwiftUI
import Transport

private final class ResidentController: @unchecked Sendable {
    static let shared = ResidentController()
    private var server: InternalChannelServer?
    private(set) var activeService: (any MusicService)?
    private var sigtermSource: DispatchSourceSignal?
    private var sigintSource: DispatchSourceSignal?

    func startIfNeeded(directoryURL: URL, useFakeMusic: Bool) throws {
        guard server == nil else { return }
        let effectiveFake: Bool = {
            #if DEBUG
            let flagURL = directoryURL.appendingPathComponent("fake-music.flag")
            let hadFlag = FileManager.default.fileExists(atPath: flagURL.path)
            if hadFlag {
                try? FileManager.default.removeItem(at: flagURL)
            }
            return useFakeMusic || hadFlag
            #else
            return false
            #endif
        }()

        let musicService: any MusicService
        #if DEBUG
        if effectiveFake {
            musicService = FakeMusicService()
        } else {
            musicService = MusicKitMusicService()
        }
        #else
        musicService = MusicKitMusicService()
        #endif

        let channelServer = try InternalChannelServer(
            directoryURL: directoryURL,
            service: musicService,
            onShutdownRequested: { [weak self] in
                self?.stop()
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(50)) {
                    Foundation.exit(0)
                }
            }
        )
        try channelServer.start()
        self.server = channelServer
        self.activeService = musicService
        installSignalHandlers()
    }

    private func installSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { [weak self] in
            self?.stop()
            Foundation.exit(0)
        }
        term.resume()
        self.sigtermSource = term

        let intr = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intr.setEventHandler { [weak self] in
            self?.stop()
            Foundation.exit(0)
        }
        intr.resume()
        self.sigintSource = intr
    }

    func stop() {
        server?.stop()
        server = nil
    }
}

@main
enum AgentDJEntrypoint {
    static func main() {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        let ipcDir = resolveIPCDirectory(args: rawArgs)
        let useFakeMusic: Bool = {
            #if DEBUG
            return rawArgs.contains("--fake-music")
                || ProcessInfo.processInfo.environment["AGENTDJ_FAKE_MUSIC"] == "1"
            #else
            return false
            #endif
        }()

        #if DEBUG
        if rawArgs.contains("--print-ipc-dir") {
            print(ipcDir.path)
            return
        }

        if let probeIdx = rawArgs.firstIndex(of: "--spike-probe"), probeIdx + 1 < rawArgs.count {
            let probeName = rawArgs[probeIdx + 1]
            Task {
                let output = await SpikeProbeSuite.run(probe: probeName)
                print(output)
                Foundation.exit(0)
            }
            dispatchMain()
        }

        if rawArgs.contains("--resident-headless") {
            do {
                try ResidentController.shared.startIfNeeded(directoryURL: ipcDir, useFakeMusic: useFakeMusic)
                dispatchMain()
            } catch {
                FileHandle.standardError.write(Data("Resident headless startup failed: \(error)\n".utf8))
                Foundation.exit(1)
            }
        }
        #endif

        if rawArgs.contains("--stdio") {
            Task {
                await runStdioBridge(ipcDir: ipcDir, useFakeMusic: useFakeMusic, rawArgs: rawArgs)
                Foundation.exit(0)
            }
            dispatchMain()
        }

        do {
            try ResidentController.shared.startIfNeeded(directoryURL: ipcDir, useFakeMusic: useFakeMusic)
        } catch {
            FileHandle.standardError.write(Data("Resident channel startup failed: \(error)\n".utf8))
            Foundation.exit(1)
        }

        AgentDJMenuBarApp.main()
    }

    private static func resolveIPCDirectory(args: [String]) -> URL {
        #if DEBUG
        if let idx = args.firstIndex(of: "--ipc-name"), idx + 1 < args.count {
            let safeName = args[idx + 1].replacingOccurrences(of: "/", with: "_")
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".adj-\(safeName)", isDirectory: true)
        }
        if let envName = ProcessInfo.processInfo.environment["AGENTDJ_IPC_NAME"], !envName.isEmpty {
            let safeName = envName.replacingOccurrences(of: "/", with: "_")
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".adj-\(safeName)", isDirectory: true)
        }
        #endif
        #if DEBUG
        let redirectURL = InternalChannelPaths.defaultDirectory()
            .appendingPathComponent("redirect-ipc-name.txt")
        if let redirected = try? String(contentsOf: redirectURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !redirected.isEmpty
        {
            try? FileManager.default.removeItem(at: redirectURL)
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".adj-\(redirected)", isDirectory: true)
        }
        #endif
        return InternalChannelPaths.defaultDirectory()
    }

    private static func runStdioBridge(ipcDir: URL, useFakeMusic: Bool, rawArgs: [String]) async {
        let launcher = ResidentAutoLauncher(directoryURL: ipcDir) {
            try await launchResidentInstance(ipcDir: ipcDir, useFakeMusic: useFakeMusic, rawArgs: rawArgs)
        }
        do {
            try await MCPServerFactory.runStdioWithHandler { params, clientInfo in
                await launcher.ensureRunningAndCall(params: params, clientInfo: clientInfo)
            }
        } catch {
            FileHandle.standardError.write(Data("AgentDJ stdio error: \(error)\n".utf8))
            Foundation.exit(1)
        }
    }

    private static func launchResidentInstance(
        ipcDir: URL,
        useFakeMusic: Bool,
        rawArgs: [String]
    ) async throws {
        let execURL = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .resolvingSymlinksInPath()

        #if DEBUG
        try FileManager.default.createDirectory(
            at: ipcDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
        )
        if useFakeMusic {
            let flagURL = ipcDir.appendingPathComponent("fake-music.flag")
            try Data("1".utf8).write(to: flagURL, options: .atomic)
        }
        if let idx = rawArgs.firstIndex(of: "--ipc-name"), idx + 1 < rawArgs.count {
            let defaultDir = InternalChannelPaths.defaultDirectory()
            try FileManager.default.createDirectory(
                at: defaultDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
            )
            let redirectURL = defaultDir.appendingPathComponent("redirect-ipc-name.txt")
            try Data(rawArgs[idx + 1].utf8).write(to: redirectURL, options: .atomic)
        }
        #endif

        let bundleURL = Bundle.main.bundleURL
        let maybeAppURL: URL = bundleURL.pathExtension == "app"
            ? bundleURL
            : execURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()

        if maybeAppURL.pathExtension == "app" {
            let useSeparateInstance = (ipcDir.standardizedFileURL != InternalChannelPaths.defaultDirectory().standardizedFileURL)
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.addsToRecentItems = false
            config.createsNewApplicationInstance = useSeparateInstance
            do {
                _ = try await NSWorkspace.shared.openApplication(at: maybeAppURL, configuration: config)
                return
            } catch {
                FileHandle.standardError.write(Data("NSWorkspace openApplication error: \(error)\n".utf8))
            }
        }

        // Fallback / isolated test launch
        let proc = Process()
        proc.executableURL = execURL
        var childArgs: [String] = []
        #if DEBUG
        childArgs.append("--resident-headless")
        if let idx = rawArgs.firstIndex(of: "--ipc-name"), idx + 1 < rawArgs.count {
            childArgs.append(contentsOf: ["--ipc-name", rawArgs[idx + 1]])
        }
        if useFakeMusic {
            childArgs.append("--fake-music")
        }
        #endif
        proc.arguments = childArgs
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }
}

struct AgentDJMenuBarApp: App {
    var body: some Scene {
        MenuBarExtra("AgentDJ", systemImage: "music.note") {
            MenuBarContentView()
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarContentView: View {
    @State private var statusLine: String = "菜单栏常驻实例已就绪"
    @State private var isBusy: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("AgentDJ")
                .font(.headline)
            Text(statusLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            #if DEBUG
            Divider()
            Button(isBusy ? "正在连接 Apple Music…" : "试播第一首歌（Blue in Green）") {
                isBusy = true
                statusLine = "正在加载曲目并开始播放…"
                Task {
                    do {
                        if let mk = ResidentController.shared.activeService as? MusicKitMusicService {
                            let snap = try await mk.playCatalogDemo()
                            let title = snap.current_track?.title ?? "Blue in Green"
                            let artist = snap.current_track?.artist ?? "Miles Davis"
                            statusLine = "正在播放：\(title) — \(artist)"
                        } else if let svc = ResidentController.shared.activeService {
                            let snap = try await svc.playerControl(action: .play)
                            statusLine = "正在播放（测试模式）：\(snap.current_track?.title ?? "")"
                        }
                    } catch let err as AgentDJToolError {
                        statusLine = "错误 [\(err.code.rawValue)]：\(err.message)"
                    } catch {
                        statusLine = "播放失败：\(error.localizedDescription)"
                    }
                    isBusy = false
                }
            }
            .disabled(isBusy)

            Button("暂停播放") {
                Task {
                    if let snap = try? await ResidentController.shared.activeService?.playerControl(action: .pause) {
                        statusLine = "已暂停：\(snap.current_track?.title ?? "无当前曲目")"
                    }
                }
            }
            #endif
            Divider()
            Button("退出 AgentDJ") {
                ResidentController.shared.stop()
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .padding(12)
        .frame(width: 260)
        .task {
            if let snap = try? await ResidentController.shared.activeService?.playerStatus(),
               let track = snap.current_track
            {
                let prefix = snap.state == "playing" ? "正在播放" : "已暂停"
                statusLine = "\(prefix)：\(track.title) — \(track.artist)"
            }
        }
    }
}
