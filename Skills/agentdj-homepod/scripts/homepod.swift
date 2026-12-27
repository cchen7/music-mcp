// Run with Swift from a user-authorized Codex session. No IPC with the AgentDJ resident.
import AppKit
import ApplicationServices
import Foundation

struct Failure: Error {
    let code: String
    init(_ code: String) { self.code = code }
}

struct Request: Decodable {
    let speaker: String
    let songs: [Song]

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= 262144, let input = try? JSONDecoder().decode(Self.self, from: data),
              !input.speaker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !input.speaker.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              (1...50).contains(input.songs.count),
              input.songs.allSatisfy({ $0.albumURL != nil })
        else { throw Failure("invalid_request") }
        return input
    }
}

struct Song: Decodable {
    let id, kind, title, album, artist, url: String
    let playable: Bool
    let duration_s: Int

    // Navigate to an album without autoplay. Never open the caller's URL directly.
    var albumURL: URL? {
        guard playable, kind == "song", !title.isEmpty, !album.isEmpty, !artist.isEmpty,
              duration_s > 0, id.range(of: #"^[0-9]{1,20}$"#, options: .regularExpression) != nil,
              let link = URLComponents(string: url), link.scheme == "https",
              link.host == "music.apple.com", link.port == nil, link.user == nil, link.password == nil,
              link.queryItems?.filter({ $0.name == "i" }).map(\.value) == [id]
        else { return nil }
        let path = link.path.split(separator: "/").map(String.init)
        guard (3...4).contains(path.count), path[1] == "album",
              path[0].range(of: #"^[a-z]{2}$"#, options: .regularExpression) != nil,
              let albumID = path.last, albumID.range(of: #"^[0-9]{1,20}$"#, options: .regularExpression) != nil
        else { return nil }
        return URL(string: "music://music.apple.com/\(path[0])/album/\(albumID)")
    }

    func matchesTrack(_ fields: [String]) -> Bool {
        // Music shortens movement names inside grouped classical works.
        let short = title.components(separatedBy: ": ").last ?? title
        let nameMatches = fields.contains(title) || (short.hasPrefix("No. ") && fields.contains(short))
        return nameMatches && fields.contains { field in
            let parts = field.split(separator: ":")
            guard parts.count == 2, let m = Int(parts[0]), let s = Int(parts[1]),
                  (0...9999).contains(m), (0..<60).contains(s) else { return false }
            return abs(duration_s - (60 * m + s)) <= 1
        }
    }

    func matchesQueued(_ fields: [String]) -> Bool {
        // Music combines the artist and album with localized punctuation and spacing.
        guard fields.contains(title) else { return false }
        return fields.contains { field in
            guard field != title else { return false }
            if field == artist { return true }
            // A classical recording may include a third field for its composer.
            return [" — ", " – ", " - ", " · "].contains { separator in
                let parts = field.components(separatedBy: separator)
                return parts.contains(artist) && parts.contains(album)
            }
        }
    }

    static func queueMatches(_ rows: [[String]], _ songs: [Song]) -> Bool {
        rows.count == songs.count && zip(songs, rows).allSatisfy { $0.matchesQueued($1) }
    }

    static func isIdle(_ item: [String]?, queueEmpty: Bool, sliderEnabled: Bool?) -> Bool {
        // "Not Playing" is also a real track title. A missing slider state is inconclusive.
        queueEmpty && sliderEnabled == false && (item == ["未在播放"] || item == ["Not Playing"])
    }
}

struct Route {
    let name: String
    let divider: Bool
    let checked: Bool?
    let isController: Bool

    static func controller(named name: String, in rows: [Self], local: Bool = false) throws -> Int {
        let separators = rows.indices.filter { rows[$0].divider }
        guard separators.count == 1, let start = separators.first, start > 0 else {
            throw Failure("missing_switch_to")
        }
        let matches = rows.indices.filter {
            $0 > start && (local ? rows[$0].name.caseInsensitiveCompare(name) == .orderedSame : rows[$0].name == name)
        }
        guard matches.count == 1, let index = matches.first,
              rows[index].isController, rows[index].checked == nil else {
            throw Failure("missing_or_ambiguous_controller")
        }
        return index
    }

    static func only(_ target: String, in rows: [Self], local: Bool = false) -> Bool {
        // Music can uppercase the local computer heading but preserve case in the output row.
        let outputs = rows.filter { $0.checked == true }
        guard let first = rows.first, first.isController, outputs.count == 1,
              rows.allSatisfy({ !$0.name.isEmpty }), rows.filter(\.divider).count == 1,
              let divider = rows.firstIndex(where: { $0.divider }), divider > 1,
              rows[1..<divider].contains(where: { $0.checked == true }),
              rows[1..<divider].allSatisfy({ !$0.isController && (local || $0.checked != nil) }),
              rows.filter({ $0.name == target && $0.checked != nil }).count <= 1
        else { return false }
        return [first.name, outputs[0].name].allSatisfy {
            local ? $0.caseInsensitiveCompare(target) == .orderedSame : $0 == target
        }
    }
}

func wait(_ seconds: Double = 3, until ready: () -> Bool) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    repeat {
        if ready() { return true }
        Thread.sleep(forTimeInterval: 0.12)
    } while ProcessInfo.processInfo.systemUptime < deadline
    return false
}

typealias Element = AXUIElement

func read(_ el: Element, _ key: String) -> CFTypeRef? {
    var out: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, key as CFString, &out) == .success else { return nil }
    return out
}

func string(_ el: Element, _ key: String) -> String { read(el, key) as? String ?? "" }
func role(_ el: Element) -> String { string(el, "AXRole") }
func identifier(_ el: Element) -> String { string(el, "AXIdentifier") }
func children(_ el: Element) -> [Element] { read(el, "AXChildren") as? [Element] ?? [] }
func cells(_ row: Element) -> [Element] { children(row).flatMap(children) }
func labels(_ el: Element) -> [String] {
    ["AXTitle", "AXDescription", "AXValue", "AXHelp"].map { string(el, $0) }.filter { !$0.isEmpty }
}
func enabled(_ el: Element) -> Bool { read(el, "AXEnabled") as? Bool == true }
func same(_ el: Element, _ list: [String]) -> Bool { labels(el).contains { list.contains($0) } }

func press(_ el: Element) throws {
    guard enabled(el), AXUIElementPerformAction(el, "AXPress" as CFString) == .success else {
        throw Failure("control_unavailable")
    }
}

func bounds(_ el: Element) -> CGRect? {
    var p = CGPoint.zero
    var s = CGSize.zero
    guard let pos = read(el, "AXPosition"), let size = read(el, "AXSize"),
          CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
          AXValueGetValue(pos as! AXValue, .cgPoint, &p),
          AXValueGetValue(size as! AXValue, .cgSize, &s), s.width > 0, s.height > 0
    else { return nil }
    return CGRect(origin: p, size: s)
}

struct Picker {
    let popover: Element
    let table: Element
    var rows: [Element] { read(table, "AXRows") as? [Element] ?? [] }

    func routes() throws -> [Route] {
        try rows.map { row in
            let controls = cells(row)
            guard role(row) == "AXRow", children(row).count == 1, !controls.isEmpty,
                  controls.allSatisfy({ !role($0).isEmpty }) else { throw Failure("unknown_output") }
            let name = controls.first.map { string($0, "AXValue") } ?? ""
            let boxes = controls.filter { role($0) == "AXCheckBox" }
            var checked: Bool?
            if !boxes.isEmpty {
                guard boxes.count == 1, let n = read(boxes[0], "AXValue") as? NSNumber,
                      [0, 1].contains(n.intValue) else { throw Failure("unknown_output") }
                checked = n.boolValue
            }
            // Hovering a controller may expose its own transport button. Only the static
            // name is a candidate for switching the view. Never press that button.
            let controller = controls.first.map(role) == "AXStaticText" &&
                controls.filter { role($0) == "AXStaticText" }.count >= 2 &&
                controls.allSatisfy { ["AXStaticText", "AXButton"].contains(role($0)) }
            return Route(name: name, divider: ["Switch to:", "Switch to", "切换到：", "切换到:"].contains(name),
                         checked: checked, isController: controller)
        }
    }

    func close() { _ = AXUIElementPerformAction(popover, "AXCancel" as CFString) }
}

final class MusicWindow {
    let request: Request
    let music: NSRunningApplication
    let app: Element
    let window: Element
    var original: String?
    var changed = false
    var restored = true
    var pausedItem: [String]?
    var target: String { request.speaker }

    init(_ input: Request) throws {
        request = input
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else { throw Failure("access_needed") }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
        guard running.count == 1, let music = running.first else { throw Failure("open_music") }
        self.music = music
        app = AXUIElementCreateApplication(music.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 2)
        let windows = (read(app, "AXWindows") as? [Element] ?? []).filter { string($0, "AXSubrole") == "AXStandardWindow" }
        guard windows.count == 1, let win = windows.first, read(win, "AXMinimized") as? Bool == false
        else { throw Failure("one_music_window_required") }
        window = win
    }

    func foreground() throws {
        if read(app, "AXFrontmost") as? Bool != true {
            _ = AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
        }
        guard wait(until: { read(app, "AXFrontmost") as? Bool == true }) else { throw Failure("focus_music") }
    }

    // Skip library tables, web views and unrelated controls.
    func find(_ match: (Element) -> Bool) -> Element? {
        func search(_ el: Element, _ depth: Int) -> Element? {
            if match(el) { return el }
            guard depth < 12, ["AXWindow", "AXSplitGroup", "AXGroup", "AXButton"].contains(role(el)) else { return nil }
            for child in children(el) {
                if let found = search(child, depth + 1) { return found }
            }
            return nil
        }
        return search(window, 0)
    }

    func mini(_ suffix: String) -> Element? { find { identifier($0) == "Music.miniPlayer." + suffix } }
    func showingTarget() -> Bool { mini("title").map { labels($0).contains(target) } == true }
    func paused() -> Bool {
        showingTarget() && mini("playbackTransportControl").map { same($0, ["播放", "Play"]) } == true
    }

    func picker(retry: Bool = true) throws -> Picker {
        guard let button = mini("airplayButton"), role(button) == "AXButton",
              same(button, ["AirPlay", "隔空播放"]), find({ role($0) == "AXPopover" }) == nil
        else { throw Failure("picker_unavailable") }
        try press(button)
        // Wait for the Music popover transition before reading its remote rows.
        guard wait(1.4, until: { find { role($0) == "AXPopover" } != nil }) else {
            if retry { return try picker(retry: false) }
            throw Failure("picker_unavailable")
        }
        Thread.sleep(forTimeInterval: 1.1)
        var result: Picker?
        guard wait(5, until: {
            guard let pop = find({ role($0) == "AXPopover" }),
                  let scroller = children(pop).first(where: { role($0) == "AXScrollArea" }),
                  let table = children(scroller).first(where: { role($0) == "AXTable" }) else { return false }
            let picker = Picker(popover: pop, table: table)
            result = picker
            return (try? picker.routes().contains(where: { $0.divider })) == true
        }), let result else {
            result?.close()
            throw Failure("missing_switch_to")
        }
        return result
    }

    func withPicker<T>(_ body: (Picker, [Route]) throws -> T) throws -> T {
        let p = try picker()
        defer {
            p.close()
            _ = wait(1, until: { find { role($0) == "AXPopover" } == nil })
            Thread.sleep(forTimeInterval: 0.45)
        }
        return try body(p, p.routes())
    }

    // The Switch To rows expose no AXPress. Hit-test the name inside that section immediately
    // before clicking. Never click a route checkbox, a slider or a hard-coded screen position.
    func select(_ name: String, from previous: String, menu: Picker, routes: [Route]) throws {
        guard Route.only(previous, in: routes, local: previous == original) else { throw Failure("controller_changed_or_grouped") }
        let index = try Route.controller(named: name, in: routes, local: name == original)
        let expected = routes[index].name
        let rows = menu.rows
        guard rows.count == routes.count, let split = routes.firstIndex(where: { $0.divider }),
              let separator = bounds(rows[split]), let field = cells(rows[index]).first,
              string(field, "AXValue") == expected, role(field) == "AXStaticText", enabled(rows[index]),
              let frame = bounds(field), let rowFrame = bounds(rows[index]), rowFrame.minY >= separator.maxY - 1
        else { throw Failure("target_changed") }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard rowFrame.contains(point), bounds(menu.popover)?.contains(point) == true else {
            throw Failure("target_not_visible")
        }
        for root in [app, AXUIElementCreateSystemWide()] {
            var hit: Element?
            guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success,
                  let hit, CFEqual(hit, field) || CFEqual(hit, rows[index]) || children(rows[index]).contains(where: { CFEqual($0, hit) })
            else { throw Failure("target_not_visible") }
        }
        guard read(app, "AXFrontmost") as? Bool == true, NSEvent.pressedMouseButtons == 0,
              bounds(field) == frame, string(field, "AXValue") == expected,
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        else { throw Failure("focus_music") }
        for event in [down, up] {
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.06)
        }
        Thread.sleep(forTimeInterval: 0.55)
    }

    func verifyTarget() throws {
        guard showingTarget() else { throw Failure("remote_not_selected") }
        try withPicker { picker, routes in
            guard Route.only(target, in: routes), let top = picker.rows.first else {
                throw Failure("controller_changed_or_grouped")
            }
            func snapshot() -> [String] {
                cells(top).dropFirst().filter { role($0) == "AXStaticText" }
                    .map { string($0, "AXValue") }.filter { !$0.isEmpty }
            }
            // The picker can show a placeholder while fetching an existing remote session.
            if let pausedItem, pausedItem != snapshot() {
                _ = wait(2, until: { snapshot() == pausedItem })
            }
            let item = snapshot()
            guard !item.isEmpty else { throw Failure("current_item_unknown") }
            if let pausedItem, pausedItem != item { throw Failure("current_item_changed") }
            pausedItem = item
        }
        guard showingTarget() else { throw Failure("remote_not_selected") }
    }

    func takeControl() throws {
        try foreground()
        try withPicker { menu, routes in
            guard let first = routes.first, !first.name.isEmpty,
                  Route.only(first.name, in: routes, local: first.name != target) else { throw Failure("controller_changed_or_grouped") }
            if first.name == target && showingTarget() { return }
            guard first.name.localizedCaseInsensitiveContains("Mac") || ["Computer", "电脑", "本机"].contains(first.name),
                  routes.filter({ $0.name == target && $0.checked == false }).count == 1
            else { throw Failure("start_from_mac") }
            _ = try Route.controller(named: target, in: routes)
            original = first.name
            restored = false
            try select(target, from: first.name, menu: menu, routes: routes)
        }
        if original != nil {
            guard wait(5, until: showingTarget) else { throw Failure("remote_not_selected") }
            Thread.sleep(forTimeInterval: 1.6)
            try verifyTarget()
        }
    }

    func restore() {
        guard let original else { return }
        do {
            if showingTarget() {
                try foreground()
                try withPicker { try select(original, from: target, menu: $0, routes: $1) }
            }
            guard wait(until: { !showingTarget() }) else { return }
            restored = try withPicker { _, routes in
                Route.only(original, in: routes, local: true) && routes.contains { $0.name == target && $0.checked == false }
            }
        } catch { restored = false }
    }

    func panel() -> Element? {
        find { identifier($0) == "headerContainer" && same($0, ["播放队列", "Play Queue", "Playing Next", "Up Next"]) }
    }

    func withQueue<T>(_ body: (Element) throws -> T) throws -> T {
        guard showingTarget(), let button = mini("queueButton") else { throw Failure("queue_unavailable") }
        let opened = panel() == nil
        if opened { try press(button) }
        defer {
            if opened && panel() != nil {
                try? press(button)
                _ = wait(until: { panel() == nil })
            }
        }
        guard wait(until: { panel() != nil }), let pane = panel() else { throw Failure("queue_unavailable") }
        Thread.sleep(forTimeInterval: 0.45)
        return try body(pane)
    }

    struct Queue {
        let clear: Element
        let rows: [[String]]

        init(_ pane: Element) throws {
            guard let auto = children(pane).first(where: { identifier($0) == "autoplay" }),
                  (read(auto, "AXValue") as? NSNumber)?.intValue == 0 else { throw Failure("autoplay_or_unknown") }
            guard let scroll = children(pane).first(where: { role($0) == "AXScrollArea" }),
                  let table = children(scroll).first(where: { role($0) == "AXTable" }),
                  let items = read(table, "AXRows") as? [Element], let header = items.first,
                  let action = cells(header).first(where: {
                      role($0) == "AXButton" && identifier($0) == "action" && same($0, ["清除", "Clear"])
                  })
            else { throw Failure("queue_unavailable") }
            clear = action
            let entries = items.dropFirst().map(cells)
            if entries.count == 1, entries[0].contains(where: { identifier($0) == "emptyLabel" }), !enabled(clear) {
                rows = []
            } else {
                guard !entries.isEmpty, entries.allSatisfy({ row in
                    row.contains { identifier($0) == "actionButton" }
                }) else { throw Failure("unknown_queue") }
                rows = entries.map { $0.filter { role($0) == "AXStaticText" }.flatMap(labels) }
            }
        }

    }

    func expectQueue(_ songs: [Song], failure: String = "queue_mismatch") throws {
        try withQueue { pane in
            guard wait(4, until: { (try? Song.queueMatches(Queue(pane).rows, songs)) == true }) else {
                throw Failure(failure)
            }
        }
    }

    func trackButton(_ song: Song) throws -> Element {
        guard let link = song.albumURL, let appURL = NSWorkspace.shared.urlForApplication(toOpen: link),
              appURL.resolvingSymlinksInPath() == music.bundleURL?.resolvingSymlinksInPath()
        else { throw Failure("album_link_unavailable") }

        func findTrack() -> Element? {
            guard let split = children(window).first(where: { role($0) == "AXSplitGroup" }),
                  let area = children(split).first(where: { identifier($0) == "detailsScroller" }),
                  children(area).contains(where: { identifier($0) == "title" && labels($0).contains(song.album) }),
                  let table = children(area).first(where: { role($0) == "AXTable" }),
                  let rows = read(table, "AXRows") as? [Element] else { return nil }
            let albumArtist = children(area).contains { identifier($0) == "artist" && labels($0).contains(song.artist) }
            let matches = rows.filter { row in
                let fields = cells(row).filter { role($0) == "AXStaticText" }.flatMap(labels)
                return (albumArtist || fields.contains(song.artist)) && song.matchesTrack(fields)
            }
            guard matches.count == 1 else { return nil }
            return cells(matches[0]).first { role($0) == "AXButton" && identifier($0) == "actionButton" && enabled($0) }
        }

        guard NSWorkspace.shared.open(link) else { throw Failure("album_link_unavailable") }
        Thread.sleep(forTimeInterval: 0.6)
        guard wait(10, until: { findTrack() != nil }), let button = findTrack() else {
            throw Failure("track_not_uniquely_matched")
        }
        return button
    }

    func playNextMenu(_ song: Song, insert: Bool) throws {
        let more = try trackButton(song)
        try verifyTarget()
        guard paused(), read(app, "AXFrontmost") as? Bool == true, enabled(more) else { throw Failure("not_paused") }
        // Music can keep AXPress pending until the menu is dismissed. Check the actual menu.
        AXUIElementSetMessagingTimeout(more, 0.4)
        _ = AXUIElementPerformAction(more, "AXPress" as CFString)
        func menu() -> Element? { children(more).first { role($0) == "AXMenu" } }
        guard wait(until: { menu() != nil }), let menu = menu() else { throw Failure("track_menu_unavailable") }
        defer { _ = AXUIElementPerformAction(menu, "AXCancel" as CFString) }
        let actions = children(menu).filter {
            role($0) == "AXMenuItem" && ["插播", "Play Next"].contains(string($0, "AXTitle")) && enabled($0)
        }
        guard actions.count == 1, paused() else { throw Failure("play_next_unavailable") }
        guard insert else { return }
        changed = true
        try press(actions[0])
        Thread.sleep(forTimeInterval: 0.65)
    }

    func currentMatches(_ song: Song) throws -> Bool {
        try withPicker { picker, routes in
            guard Route.only(target, in: routes), let top = picker.rows.first else { throw Failure("remote_not_selected") }
            let text = cells(top).dropFirst().filter { role($0) == "AXStaticText" }.flatMap(labels)
            return song.matchesQueued(text)
        }
    }

    func start() throws {
        let first = request.songs[0]
        try verifyTarget()
        try expectQueue(request.songs)
        guard paused(), let next = mini("trailingTransportControl"), same(next, ["下一首", "Next", "Next Song"]) else {
            throw Failure("next_unavailable")
        }
        changed = true
        try press(next)
        Thread.sleep(forTimeInterval: 1.5)
        try expectQueue(Array(request.songs.dropFirst()), failure: "remaining_queue_mismatch")
        guard try currentMatches(first) else { throw Failure("start_unconfirmed") }
        if paused(), let resume = mini("playbackTransportControl") { try press(resume) }
        func playing() -> Bool {
            showingTarget() && mini("playbackTransportControl").map { same($0, ["暂停", "Pause"]) } == true
        }
        func position() -> Double? {
            mini("playbackSlider").flatMap { read($0, "AXValue") as? NSNumber }?.doubleValue
        }
        guard wait(5, until: playing), let initial = position() else { throw Failure("start_unconfirmed") }
        guard wait(5, until: { playing() && (position() ?? initial) > initial }), try currentMatches(first) else {
            throw Failure("progress_unconfirmed")
        }
    }

    func run(play: Bool, replace: Bool) throws -> String {
        let front = NSWorkspace.shared.frontmostApplication
        defer {
            restore()
            if let front, front.processIdentifier != music.processIdentifier, !front.isTerminated,
               read(app, "AXFrontmost") as? Bool == true {
                _ = AXUIElementSetAttributeValue(AXUIElementCreateApplication(front.processIdentifier),
                                                 "AXFrontmost" as CFString, kCFBooleanTrue)
            }
        }
        try takeControl()
        if pausedItem == nil { try verifyTarget() }
        guard paused() else { throw Failure("not_paused") }
        let prior = try withQueue { try Queue($0) }
        let slider = mini("playbackSlider").flatMap { read($0, "AXEnabled") as? Bool }
        let idle = Song.isIdle(pausedItem, queueEmpty: prior.rows.isEmpty, sliderEnabled: slider)
        if play && !replace && !idle {
            throw Failure("confirm_replacement")
        }
        // Verify all tracks before changing even one pending item on the speaker.
        for song in request.songs { try playNextMenu(song, insert: false) }
        try verifyTarget()
        guard paused() else { throw Failure("not_paused") }
        if !play {
            return idle ? "matched" : "matched_existing_queue"
        }

        try withQueue { pane in
            let now = try Queue(pane)
            guard now.rows == prior.rows, paused() else { throw Failure("queue_changed") }
            if !now.rows.isEmpty {
                guard replace else { throw Failure("confirm_replacement") }
                changed = true
                try press(now.clear)
                guard wait(4, until: { (try? Queue(pane).rows.isEmpty) == true }) else {
                    throw Failure("clear_unconfirmed")
                }
            }
        }
        var staged = [Song]()
        for song in request.songs.reversed() {
            try playNextMenu(song, insert: true)
            staged.insert(song, at: 0)
            try expectQueue(staged, failure: "insert_unconfirmed")
        }
        try start()
        return "playing"
    }
}

#if !HOME_POD_TEST
func report(_ status: String, app: MusicWindow? = nil, success: Bool = false) -> Never {
    let restored = app?.restored ?? true
    let output: [String: Any] = [
        "status": status, "controller_restored": restored, "queue_may_have_changed": app?.changed ?? false
    ]
    if let data = try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys]) {
        FileHandle.standardOutput.write(data + Data([10]))
    }
    exit(success && restored ? 0 : 1)
}

let args = Array(CommandLine.arguments.dropFirst())
guard [["check"], ["play"], ["play", "--replace-paused"]].contains(args) else { report("invalid_command") }
var musicWindow: MusicWindow?
do {
    let request = try Request.parse(FileHandle.standardInput.readDataToEndOfFile())
    let app = try MusicWindow(request)
    musicWindow = app
    let status = try app.run(play: args.first == "play", replace: args.count == 2)
    report(status, app: app, success: true)
} catch let error as Failure {
    report(error.code, app: musicWindow)
} catch {
    report("unconfirmed", app: musicWindow)
}
#endif
