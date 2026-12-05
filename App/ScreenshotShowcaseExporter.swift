#if DEBUG
import AppKit
import Foundation
import MCPCore
import Music
import SwiftUI

@MainActor
enum ScreenshotShowcaseExporter {
    static func exportAll(to directory: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: directory.path) {
            try fm.removeItem(at: directory)
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        try renderHeroNowPlaying(to: directory.appendingPathComponent("hero-now-playing.png"))
        try renderConnectWindowShowcase(to: directory.appendingPathComponent("connect-your-ai.png"))
        try renderPrivacyAndSettingsShowcase(to: directory.appendingPathComponent("privacy-and-settings.png"))
    }

    // MARK: - 1. Hero: Translucent Now Playing Popover (Light zh-Hans + Dark English)

    private static func renderHeroNowPlaying(to url: URL) throws {
        let now = Date()
        let canonicalExecPath = "/Applications/AgentDJ.app/Contents/MacOS/AgentDJ"

        let currentSong = TrackSummary(
            id: "1001",
            title: "Midnight Rhodes",
            artist: "Nora Lin",
            album: "Late Night Coding Sessions",
            duration_s: 252
        )
        let upcomingZH: [SetEntry] = [
            SetEntry(
                id: "u1",
                track: TrackSummary(id: "1002", title: "Tokyo Rainfall", artist: "Kenji Sato", album: "Focus", duration_s: 214),
                artworkURL: URL(string: "agentdj-showcase://1"),
                sourceClient: "Codex",
                isInserted: false
            ),
            SetEntry(
                id: "u2",
                track: TrackSummary(id: "1003", title: "Paper Lanterns", artist: "Sora Ensemble", album: "Stillness", duration_s: 198),
                artworkURL: URL(string: "agentdj-showcase://2"),
                sourceClient: "Antigravity",
                isInserted: true
            ),
            SetEntry(
                id: "u3",
                track: TrackSummary(id: "1004", title: "Blue Hour Sketch", artist: "Mikael Lind", album: "Nordic", duration_s: 245),
                artworkURL: URL(string: "agentdj-showcase://3"),
                sourceClient: "Codex",
                isInserted: false
            ),
            SetEntry(
                id: "u4",
                track: TrackSummary(id: "1005", title: "Quiet Compiler", artist: "Analog Drift", album: "Modular", duration_s: 229),
                artworkURL: URL(string: "agentdj-showcase://4"),
                sourceClient: "Codex",
                isInserted: false
            ),
            SetEntry(
                id: "u5",
                track: TrackSummary(id: "1006", title: "First Light", artist: "Nora Lin", album: "Dawn", duration_s: 260),
                artworkURL: URL(string: "agentdj-showcase://5"),
                sourceClient: "Codex",
                isInserted: false
            )
        ]

        let connSnap = ConnectionSnapshot(
            currentExecutablePath: canonicalExecPath,
            needsReconnect: false,
            hasCompletedOnboarding: true,
            connectedClients: [
                ConnectedClientRecord(
                    displayName: "Codex",
                    rawClientName: "codex-mcp-client",
                    lastSeenAt: now.addingTimeInterval(-30),
                    lastToolName: "focus_session"
                ),
                ConnectedClientRecord(
                    displayName: "Antigravity",
                    rawClientName: "antigravity-client",
                    lastSeenAt: now.addingTimeInterval(-180),
                    lastToolName: "queue_play"
                )
            ]
        )
        let permSnap = PermissionSnapshot(
            sharingEnabled: true,
            changesEnabled: false,
            activePrompt: nil,
            recentRequests: []
        )

        let zhModel = MenuBarPanelModel.makeShowcaseModel(
            uiState: ResidentUIState(
                authorizationStatus: "authorized",
                canPlayCatalog: true,
                playbackState: "playing",
                setTitle: "深夜专注 · 器乐",
                lastClientName: "Codex",
                lastModifiedAt: now.addingTimeInterval(-20),
                currentTrack: currentSong,
                currentArtworkURL: URL(string: "agentdj-showcase://0"),
                elapsedSeconds: 108,
                queuePosition: 2,
                queueCount: 7,
                upNextEntries: upcomingZH,
                upNextDurationSeconds: 1380,
                shuffle: false,
                repeatMode: "all",
                sleepTimerRemainingSeconds: 2772
            ),
            permissionSnapshot: permSnap,
            connectionSnapshot: connSnap,
            generalPreferences: GeneralPreferencesSnapshot(
                launchAtLogin: true,
                animateMenuBarIcon: true,
                language: .zhHans,
                defaultSleepTimer: .thirtyMinutes
            )
        )

        let enModel = MenuBarPanelModel.makeShowcaseModel(
            uiState: ResidentUIState(
                authorizationStatus: "authorized",
                canPlayCatalog: true,
                playbackState: "playing",
                setTitle: "Deep Focus · Instrumental",
                lastClientName: "Codex",
                lastModifiedAt: now.addingTimeInterval(-20),
                currentTrack: currentSong,
                currentArtworkURL: URL(string: "agentdj-showcase://0"),
                elapsedSeconds: 108,
                queuePosition: 2,
                queueCount: 7,
                upNextEntries: upcomingZH,
                upNextDurationSeconds: 1380,
                shuffle: false,
                repeatMode: "all",
                sleepTimerRemainingSeconds: 2772
            ),
            permissionSnapshot: permSnap,
            connectionSnapshot: connSnap,
            generalPreferences: GeneralPreferencesSnapshot(
                launchAtLogin: true,
                animateMenuBarIcon: true,
                language: .english,
                defaultSleepTimer: .thirtyMinutes
            )
        )

        let lightColumn = renderViewToNSImage(
            PopoverColumnShowcase(model: zhModel, isDark: false, clockText: "周六 22:30"),
            width: 440,
            appearanceName: .aqua
        )
        let darkColumn = renderViewToNSImage(
            PopoverColumnShowcase(model: enModel, isDark: true, clockText: "Sat 22:30"),
            width: 440,
            appearanceName: .darkAqua
        )

        let combined = HStack(spacing: 0) {
            Image(nsImage: lightColumn)
            Image(nsImage: darkColumn)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

        let finalImg = renderViewToNSImage(combined, width: 880, appearanceName: .aqua)
        try writePNG(finalImg, to: url)
    }

    // MARK: - 2. Connect Your AI Window (Zero-Token Prompt + Standard /Applications Path)

    private static func renderConnectWindowShowcase(to url: URL) throws {
        let now = Date()
        let model = MenuBarPanelModel.makeShowcaseModel(
            uiState: ResidentUIState(
                authorizationStatus: "authorized",
                canPlayCatalog: true,
                playbackState: "playing",
                setTitle: "深夜专注 · 器乐",
                currentTrack: nil,
                currentArtworkURL: nil,
                elapsedSeconds: 0,
                queuePosition: nil,
                queueCount: nil,
                shuffle: false,
                repeatMode: "off",
                sleepTimerRemainingSeconds: nil
            ),
            permissionSnapshot: PermissionSnapshot(
                sharingEnabled: true,
                changesEnabled: false,
                activePrompt: nil,
                recentRequests: []
            ),
            connectionSnapshot: ConnectionSnapshot(
                currentExecutablePath: "/Applications/AgentDJ.app/Contents/MacOS/AgentDJ",
                needsReconnect: false,
                hasCompletedOnboarding: true,
                connectedClients: [
                    ConnectedClientRecord(
                        displayName: "Codex",
                        rawClientName: "codex-mcp-client",
                        lastSeenAt: now.addingTimeInterval(-60),
                        lastToolName: "focus_session"
                    ),
                    ConnectedClientRecord(
                        displayName: "Antigravity",
                        rawClientName: "antigravity-client",
                        lastSeenAt: now.addingTimeInterval(-300),
                        lastToolName: "player_status"
                    )
                ]
            ),
            generalPreferences: GeneralPreferencesSnapshot(language: .zhHans)
        )
        let controller = ConnectWindowController.makeShowcaseController(tab: .quick)

        let scene = FramedWindowShowcase(
            width: 720,
            isDark: false,
            windowTitle: "连接你的 AI",
            cardWidth: 640
        ) {
            ConnectAIWindowView(model: model, controller: controller)
        }

        let image = renderViewToNSImage(scene, width: 720, appearanceName: .aqua)
        try writePNG(image, to: url)
    }

    // MARK: - 3. Tiered Privacy Consent (S6) & General Settings

    private static func renderPrivacyAndSettingsShowcase(to url: URL) throws {
        let now = Date()
        let prompt = ConsentPromptRequest(
            tier: .t2,
            clientName: "Codex",
            toolName: "playlist_create",
            intentSummary: "新建歌单（8 首）",
            createdAt: now,
            expiresAt: now.addingTimeInterval(54),
            durationSeconds: 60
        )
        let model = MenuBarPanelModel.makeShowcaseModel(
            uiState: ResidentUIState(
                authorizationStatus: "authorized",
                canPlayCatalog: true,
                playbackState: "playing",
                setTitle: nil,
                currentTrack: nil,
                currentArtworkURL: nil,
                elapsedSeconds: 0,
                queuePosition: nil,
                queueCount: nil,
                shuffle: false,
                repeatMode: "off",
                sleepTimerRemainingSeconds: nil
            ),
            permissionSnapshot: PermissionSnapshot(
                sharingEnabled: true,
                changesEnabled: false,
                activePrompt: prompt,
                recentRequests: [
                    ConsentAuditEntry(
                        timestamp: now.addingTimeInterval(-120),
                        tier: .t1,
                        clientName: "Codex",
                        toolName: "history_top",
                        actionSummary: "查看常听音乐与艺人",
                        outcome: .allowed
                    ),
                    ConsentAuditEntry(
                        timestamp: now.addingTimeInterval(-480),
                        tier: .t2,
                        clientName: "Antigravity",
                        toolName: "playlist_create",
                        actionSummary: "新建歌单（6 首）",
                        outcome: .declined
                    )
                ]
            ),
            connectionSnapshot: ConnectionSnapshot(
                currentExecutablePath: "/Applications/AgentDJ.app/Contents/MacOS/AgentDJ",
                needsReconnect: false,
                hasCompletedOnboarding: true,
                connectedClients: []
            ),
            generalPreferences: GeneralPreferencesSnapshot(language: .zhHans)
        )
        let settingsController = SettingsWindowController.makeShowcaseController(tab: .privacy)

        let leftConsent = renderViewToNSImage(
            FloatingDialogShowcase(width: 520, isDark: true) {
                ConsentPromptView(prompt: prompt, model: model, onAllow: {}, onLater: {})
            },
            width: 520,
            appearanceName: .darkAqua
        )

        let rightSettings = renderViewToNSImage(
            FramedWindowShowcase(
                width: 660,
                isDark: false,
                windowTitle: "隐私",
                cardWidth: 600
            ) {
                AgentDJSettingsWindowView(model: model, controller: settingsController)
            },
            width: 660,
            appearanceName: .aqua
        )

        let maxH = max(leftConsent.size.height, rightSettings.size.height)
        let combined = HStack(spacing: 0) {
            ZStack {
                AuroraBackdropView(isDark: true)
                Image(nsImage: leftConsent)
            }
            .frame(width: 520, height: maxH)
            .clipped()

            ZStack {
                AuroraBackdropView(isDark: false)
                Image(nsImage: rightSettings)
            }
            .frame(width: 660, height: maxH)
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

        let out = renderViewToNSImage(combined, width: 1180, appearanceName: .aqua)
        try writePNG(out, to: url)
    }

    // MARK: - Offscreen AppKit Retina Renderer

    private static func renderViewToNSImage<V: View>(
        _ view: V,
        width: CGFloat,
        appearanceName: NSAppearance.Name
    ) -> NSImage {
        let shaped = view
            .environment(\.colorScheme, appearanceName == .darkAqua ? .dark : .light)
            .environment(\.controlActiveState, .key)
        let hosting = NSHostingView(rootView: shaped)
        hosting.appearance = NSAppearance(named: appearanceName)

        let fitting = hosting.fittingSize
        let size = NSSize(width: width, height: max(100, ceil(fitting.height)))
        hosting.frame = NSRect(origin: .zero, size: size)

        let offscreen = KeyActiveOffscreenWindow(
            contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        offscreen.appearance = NSAppearance(named: appearanceName)
        offscreen.isOpaque = false
        offscreen.backgroundColor = .clear
        offscreen.contentView = hosting
        hosting.layoutSubtreeIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            return NSImage(size: size)
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    private static func writePNG(_ image: NSImage, to url: URL) throws {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else {
            throw NSError(domain: "ScreenshotShowcaseExporter", code: 1)
        }
        try png.write(to: url, options: .atomic)
    }
}

// MARK: - Translucent Glass & Aurora Backdrop Showcase Wrappers

private final class KeyActiveOffscreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

struct ShowcaseAlbumArtView: View {
    let seed: String
    let iconSize: CGFloat

    private var palette: [Color] {
        switch seed {
        case "0":
            return [
                Color(red: 0.45, green: 0.30, blue: 0.96),
                Color(red: 0.98, green: 0.40, blue: 0.48),
                Color(red: 1.00, green: 0.68, blue: 0.36)
            ]
        case "1":
            return [
                Color(red: 0.14, green: 0.56, blue: 0.96),
                Color(red: 0.34, green: 0.80, blue: 0.88)
            ]
        case "2":
            return [
                Color(red: 0.54, green: 0.34, blue: 0.94),
                Color(red: 0.92, green: 0.44, blue: 0.72)
            ]
        case "3":
            return [
                Color(red: 0.16, green: 0.32, blue: 0.72),
                Color(red: 0.44, green: 0.58, blue: 0.96)
            ]
        default:
            return [
                Color(red: 0.94, green: 0.44, blue: 0.34),
                Color(red: 0.62, green: 0.34, blue: 0.88)
            ]
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: palette,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                .padding(iconSize * 0.28)
            Image(systemName: seed == "0" ? "waveform" : "music.note")
                .font(.system(size: iconSize * 0.78, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
        }
    }
}

private struct AuroraBackdropView: View {
    let isDark: Bool

    var body: some View {
        GeometryReader { geo in
            let maxDim = max(geo.size.width, geo.size.height)
            ZStack {
                LinearGradient(
                    colors: isDark
                        ? [
                            Color(red: 0.07, green: 0.07, blue: 0.15),
                            Color(red: 0.12, green: 0.09, blue: 0.23),
                            Color(red: 0.08, green: 0.12, blue: 0.20)
                        ]
                        : [
                            Color(red: 0.88, green: 0.91, blue: 0.99),
                            Color(red: 0.95, green: 0.90, blue: 0.97),
                            Color(red: 0.88, green: 0.95, blue: 0.99)
                        ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [
                        Color(red: 0.48, green: 0.34, blue: 0.98).opacity(isDark ? 0.58 : 0.42),
                        Color(red: 0.48, green: 0.34, blue: 0.98).opacity(isDark ? 0.20 : 0.14),
                        .clear
                    ],
                    center: UnitPoint(x: 0.18, y: 0.22),
                    startRadius: 4,
                    endRadius: maxDim * 0.58
                )

                RadialGradient(
                    colors: [
                        Color(red: 1.0, green: 0.42, blue: 0.35).opacity(isDark ? 0.48 : 0.38),
                        Color(red: 1.0, green: 0.42, blue: 0.35).opacity(isDark ? 0.16 : 0.12),
                        .clear
                    ],
                    center: UnitPoint(x: 0.84, y: 0.36),
                    startRadius: 4,
                    endRadius: maxDim * 0.54
                )

                RadialGradient(
                    colors: [
                        Color(red: 0.16, green: 0.72, blue: 0.96).opacity(isDark ? 0.42 : 0.34),
                        Color(red: 0.16, green: 0.72, blue: 0.96).opacity(isDark ? 0.14 : 0.10),
                        .clear
                    ],
                    center: UnitPoint(x: 0.52, y: 0.82),
                    startRadius: 4,
                    endRadius: maxDim * 0.56
                )
            }
        }
    }
}

private struct FrostedGlassSurface: View {
    let isDark: Bool
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            AuroraBackdropView(isDark: isDark)

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    isDark
                        ? Color(red: 0.12, green: 0.12, blue: 0.16).opacity(0.72)
                        : Color.white.opacity(0.68)
                )

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.11 : 0.46),
                            Color.clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.32 : 0.82),
                            Color.white.opacity(isDark ? 0.10 : 0.30)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
    }
}

private struct PopoverColumnShowcase: View {
    @ObservedObject var model: MenuBarPanelModel
    let isDark: Bool
    let clockText: String

    var body: some View {
        ZStack(alignment: .top) {
            AuroraBackdropView(isDark: isDark)

            VStack(spacing: 8) {
                // Simulated macOS translucent menu bar strip at top right
                HStack(spacing: 12) {
                    Spacer()

                    HStack(spacing: 4) {
                        Image("MenuBarPlaying")
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 16, height: 16)
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.20 : 0.12))
                    )

                    Image(systemName: "wifi")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.85))
                    Image(systemName: "switch.2")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.85))
                    Text(clockText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.9))
                }
                .padding(.horizontal, 16)
                .frame(height: 28)
                .background(
                    Rectangle()
                        .fill(isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.45))
                )

                // Translucent MenuBarExtra Popover Card
                MenuBarPanelView(model: model)
                    .background(FrostedGlassSurface(isDark: isDark, cornerRadius: 16))
                    .shadow(color: Color.black.opacity(isDark ? 0.46 : 0.20), radius: 24, x: 0, y: 14)
                    .padding(.top, 4)
                    .padding(.bottom, 34)
            }
        }
        .frame(width: 440)
    }
}

private struct FramedWindowShowcase<Content: View>: View {
    let width: CGFloat
    let isDark: Bool
    let windowTitle: String
    let cardWidth: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            AuroraBackdropView(isDark: isDark)

            VStack(spacing: 0) {
                ZStack {
                    HStack(spacing: 8) {
                        Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 12, height: 12)
                        Spacer()
                    }
                    .padding(.horizontal, 14)

                    Text(windowTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.85))
                }
                .frame(width: cardWidth, height: 36)

                content()
            }
            .background(FrostedGlassSurface(isDark: isDark, cornerRadius: 14))
            .shadow(color: Color.black.opacity(isDark ? 0.46 : 0.22), radius: 26, x: 0, y: 14)
            .padding(.vertical, 36)
        }
        .frame(width: width)
    }
}

private struct FloatingDialogShowcase<Content: View>: View {
    let width: CGFloat
    let isDark: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            Color.clear
            ZStack(alignment: .topLeading) {
                content()
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                    Circle().fill(Color.white.opacity(0.18)).frame(width: 12, height: 12)
                    Circle().fill(Color.white.opacity(0.18)).frame(width: 12, height: 12)
                }
                .padding(.leading, 14)
                .padding(.top, 12)
            }
            .background(FrostedGlassSurface(isDark: isDark, cornerRadius: 14))
            .shadow(color: Color.black.opacity(0.45), radius: 26, x: 0, y: 14)
            .padding(.vertical, 36)
        }
        .frame(width: width)
    }
}
#endif
