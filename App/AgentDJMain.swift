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
    private(set) var permissionCoordinator: PermissionCoordinator?
    private(set) var connectionCoordinator: ConnectionCoordinator?
    private(set) var generalPreferencesCoordinator: GeneralPreferencesCoordinator?
    private(set) var isFakeMode = false
    private(set) var wasBridgeAutoLaunch = false
    private var sigtermSource: DispatchSourceSignal?
    private var sigintSource: DispatchSourceSignal?
    private var terminationObserver: NSObjectProtocol?
    private let shutdownLock = NSLock()
    private var didStop = false

    func startIfNeeded(
        directoryURL: URL,
        useFakeMusic: Bool,
        isHeadless: Bool = false
    ) throws {
        guard server == nil else { return }

        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
        )

        let autoLaunchFlagURL = directoryURL.appendingPathComponent("bridge-autolaunch.flag")
        if FileManager.default.fileExists(atPath: autoLaunchFlagURL.path) {
            self.wasBridgeAutoLaunch = true
            try? FileManager.default.removeItem(at: autoLaunchFlagURL)
        } else {
            self.wasBridgeAutoLaunch = false
        }

        let notifyPanel: @Sendable () -> Void = {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .agentDJDidExecuteTool, object: nil)
            }
        }

        let musicService: any MusicService
        let interactiveHeadlessConsent: Bool
        #if DEBUG
        let flagURL = directoryURL.appendingPathComponent("fake-music.flag")
        let hadFlag = FileManager.default.fileExists(atPath: flagURL.path)
        if hadFlag {
            try? FileManager.default.removeItem(at: flagURL)
        }
        let effectiveFake = useFakeMusic || hadFlag
        self.isFakeMode = effectiveFake
        if effectiveFake {
            musicService = FakeMusicService()
        } else {
            musicService = MusicKitMusicService(onAsyncStateChange: notifyPanel)
        }
        interactiveHeadlessConsent = ProcessInfo.processInfo.environment["AGENTDJ_TEST_INTERACTIVE_CONSENT"] == "1"
        let customTimeout = ProcessInfo.processInfo.environment["AGENTDJ_TEST_CONSENT_TIMEOUT_S"]
            .flatMap(Double.init) ?? 60.0
        let customCooldown = ProcessInfo.processInfo.environment["AGENTDJ_TEST_DECLINE_COOLDOWN_S"]
            .flatMap(Double.init) ?? 30.0
        #else
        self.isFakeMode = false
        musicService = MusicKitMusicService(onAsyncStateChange: notifyPanel)
        interactiveHeadlessConsent = false
        let customTimeout = 60.0
        let customCooldown = 30.0
        #endif

        let coordinator = PermissionCoordinator(
            storageFileURL: InternalChannelPaths.privacyStateFileURL(in: directoryURL),
            consentTimeoutSeconds: customTimeout,
            declineCooldownSeconds: customCooldown,
            presenterAttached: !isHeadless || interactiveHeadlessConsent
        )

        let resolvedExecPath: String = {
            #if DEBUG
            if let overridePath = ProcessInfo.processInfo.environment["AGENTDJ_TEST_EXEC_PATH"],
               !overridePath.isEmpty
            {
                return overridePath
            }
            #endif
            return (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
                .resolvingSymlinksInPath()
                .path
        }()

        let connCoordinator = ConnectionCoordinator(
            storageFileURL: InternalChannelPaths.connectionStateFileURL(in: directoryURL),
            currentExecutablePath: resolvedExecPath
        )

        let prefsCoordinator = GeneralPreferencesCoordinator(
            storageFileURL: InternalChannelPaths.generalPreferencesFileURL(in: directoryURL)
        )

        let fakeSnapshot = self.isFakeMode
        let channelServer = try InternalChannelServer(
            directoryURL: directoryURL,
            service: musicService,
            permissionCoordinator: coordinator,
            connectionCoordinator: connCoordinator,
            onShutdownRequested: { [weak self] in
                self?.stopAndExitProcess()
            },
            onToolExecuted: notifyPanel,
            onReopenRequested: {
                guard !isHeadless && !fakeSnapshot else { return }
                DispatchQueue.main.async {
                    MenuBarPanelModel.shared.showAlreadyRunningPrompt()
                }
            }
        )
        try channelServer.start()
        self.server = channelServer
        self.activeService = musicService
        self.permissionCoordinator = coordinator
        self.connectionCoordinator = connCoordinator
        self.generalPreferencesCoordinator = prefsCoordinator
        installLifecycleHandlers(service: musicService)
    }

    func recentHandshakesForDiagnostics() async -> [(timestampISO: String, rawClientName: String, toolName: String)] {
        guard let server else { return [] }
        let items = await server.recentHandshakesSnapshot()
        return items.map { ($0.timestamp, $0.clientName, $0.toolName) }
    }

    private func installLifecycleHandlers(service: any MusicService) {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { [weak self] in
            self?.stopAndExitProcess()
        }
        term.resume()
        self.sigtermSource = term

        let intr = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intr.setEventHandler { [weak self] in
            self?.stopAndExitProcess()
        }
        intr.resume()
        self.sigintSource = intr

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stop()
        }

        if !isFakeMode {
            DispatchQueue.main.async {
                SystemNowPlayingCoordinator.shared.bind(service: service) {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .agentDJDidExecuteTool, object: nil)
                    }
                }
            }
        }
    }

    private func stopAndExitProcess() {
        let svc = activeService
        stop()
        Task {
            await svc?.shutdownPlayback()
            Foundation.exit(0)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(250)) {
            Foundation.exit(0)
        }
    }

    func stop() {
        shutdownLock.lock()
        if didStop {
            shutdownLock.unlock()
            return
        }
        didStop = true
        let currentServer = server
        let fake = isFakeMode
        server = nil
        shutdownLock.unlock()

        currentServer?.stop()
        if !fake {
            MusicKitMusicService.stopSystemPlayerImmediately()
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    SystemNowPlayingCoordinator.shared.clearAndUnbind()
                }
            } else {
                DispatchQueue.main.async {
                    SystemNowPlayingCoordinator.shared.clearAndUnbind()
                }
            }
        }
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

        if rawArgs.contains("--render-readme-screenshots") {
            let outDir = InternalChannelPaths.defaultDirectory()
                .appendingPathComponent("screenshots", isDirectory: true)
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            MainActor.assumeIsolated {
                do {
                    try ScreenshotShowcaseExporter.exportAll(to: outDir)
                    print(outDir.path)
                    Foundation.exit(0)
                } catch {
                    FileHandle.standardError.write(Data("Screenshot export failed: \(error)\n".utf8))
                    Foundation.exit(1)
                }
            }
        }

        if rawArgs.contains("--resident-headless") {
            if InternalChannelClient(directoryURL: ipcDir).notifyReopenIfRunning() {
                return
            }
            do {
                try ResidentController.shared.startIfNeeded(
                    directoryURL: ipcDir,
                    useFakeMusic: useFakeMusic,
                    isHeadless: true
                )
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

        if InternalChannelClient(directoryURL: ipcDir).notifyReopenIfRunning() {
            return
        }

        do {
            try ResidentController.shared.startIfNeeded(directoryURL: ipcDir, useFakeMusic: useFakeMusic)
            if let service = ResidentController.shared.activeService,
               let coordinator = ResidentController.shared.permissionCoordinator,
               let connCoordinator = ResidentController.shared.connectionCoordinator,
               let prefsCoordinator = ResidentController.shared.generalPreferencesCoordinator
            {
                let suppressPopup = ResidentController.shared.isFakeMode
                let allowOnboarding = !ResidentController.shared.wasBridgeAutoLaunch && !suppressPopup
                MainActor.assumeIsolated {
                    MenuBarPanelModel.shared.bind(
                        service: service,
                        permissionCoordinator: coordinator,
                        connectionCoordinator: connCoordinator,
                        generalPreferencesCoordinator: prefsCoordinator,
                        recentHandshakesProvider: {
                            await ResidentController.shared.recentHandshakesForDiagnostics()
                        },
                        suppressConsentWindow: suppressPopup,
                        allowOnboardingOnFirstLaunch: allowOnboarding
                    ) {
                        ResidentController.shared.stop()
                        NSApplication.shared.terminate(nil)
                    }
                }
            }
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
            try await MCPServerFactory.runStdioWithHandler(
                callHandler: { params, clientInfo in
                    await launcher.ensureRunningAndCall(params: params, clientInfo: clientInfo)
                },
                readResourceHandler: { params, clientInfo in
                    try await launcher.ensureRunningAndReadResource(uri: params.uri, clientInfo: clientInfo)
                },
                pollNowPlayingIfRunning: {
                    launcher.pollNowPlayingJSONIfRunning()
                }
            )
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

        try? FileManager.default.createDirectory(
            at: ipcDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
        )
        let bridgeFlagURL = ipcDir.appendingPathComponent("bridge-autolaunch.flag")
        try? Data("1".utf8).write(to: bridgeFlagURL, options: .atomic)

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

final class AgentDJAppDelegate: NSObject, NSApplicationDelegate {
    private let launchUptime = ProcessInfo.processInfo.systemUptime

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            MenuBarPanelModel.shared.onApplicationDidFinishLaunching()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if ProcessInfo.processInfo.systemUptime - launchUptime > 1.5 {
            MainActor.assumeIsolated {
                MenuBarPanelModel.shared.showAlreadyRunningPrompt()
            }
        }
        return false
    }
}

struct AgentDJMenuBarApp: App {
    @NSApplicationDelegateAdaptor(AgentDJAppDelegate.self) private var appDelegate
    @ObservedObject private var panelModel = MenuBarPanelModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanelView(model: panelModel)
        } label: {
            MenuBarStatusIcon(
                state: panelModel.menuBarIconState,
                assetName: panelModel.effectiveMenuBarAssetName,
                accessibilityLabelText: panelModel.strings.menuBarAccessibilityLabel(
                    for: panelModel.menuBarIconState
                )
            )
        }
        .menuBarExtraStyle(.window)
    }
}
