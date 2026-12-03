import Foundation
import MCPCore
import Music
import SwiftUI
import Transport

@main
enum AgentDJEntrypoint {
    static func main() async {
        let args = Set(CommandLine.arguments.dropFirst())
        if args.contains("--stdio") {
            await runStdioMode(args: args)
        } else {
            await MainActor.run {
                AgentDJMenuBarApp.main()
            }
        }
    }

    private static func runStdioMode(args: Set<String>) async {
        #if DEBUG
        if args.contains("--fake-music") {
            let fakeService = FakeMusicService()
            do {
                try await MCPServerFactory.runStdio { _ in
                    fakeService
                }
                return
            } catch {
                FileHandle.standardError.write(Data("AgentDJ stdio error: \(error)\n".utf8))
                Foundation.exit(1)
            }
        }
        #endif

        let fallback = UnconfiguredMusicService()
        do {
            try await MCPServerFactory.runStdio { _ in
                fallback
            }
        } catch {
            FileHandle.standardError.write(Data("AgentDJ stdio error: \(error)\n".utf8))
            Foundation.exit(1)
        }
    }
}

struct AgentDJMenuBarApp: App {
    var body: some Scene {
        MenuBarExtra("AgentDJ", systemImage: "music.note") {
            VStack(alignment: .leading, spacing: 8) {
                Text("AgentDJ")
                    .font(.headline)
                Text("菜单栏常驻实例已运行")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Divider()
                Button("退出 AgentDJ") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
            .padding(12)
            .frame(width: 240)
        }
        .menuBarExtraStyle(.window)
    }
}
