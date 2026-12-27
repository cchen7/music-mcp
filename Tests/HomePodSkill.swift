// Run with the skill source and -D HOME_POD_TEST. These checks never start Music or issue UI events.
import Foundation

let original = Route(name: "MY MAC", divider: false, checked: nil, isController: true)
let computer = Route(name: "My Mac", divider: false, checked: true, isController: false)
let speaker = Route(name: "Studio", divider: false, checked: false, isController: false)
let divider = Route(name: "Switch to:", divider: true, checked: nil, isController: false)
let remote = Route(name: "Studio", divider: false, checked: nil, isController: true)
let rows = [original, computer, speaker, divider, remote]
precondition(Route.only("MY MAC", in: rows, local: true))
precondition(!Route.only("Studio", in: rows))
precondition((try? Route.controller(named: "Studio", in: rows)) == 4)
precondition((try? Route.controller(named: "studio", in: rows)) == nil)
for unsafe in [
    [speaker], [speaker, remote], [speaker, divider], [original, divider, speaker],
    rows + [remote], rows + [divider], [original, divider, remote, speaker]
] {
    precondition((try? Route.controller(named: "Studio", in: unsafe)) == nil)
}
let active = Route(name: "Studio", divider: false, checked: true, isController: false)
precondition(Route.only("Studio", in: [remote, active, divider, original]))
precondition(!Route.only("Studio", in: [remote, active, computer, divider, original]))
precondition(!Route.only("Studio", in: [remote, active, speaker, divider, original]))
let unknown = Route(name: "Other", divider: false, checked: nil, isController: false)
precondition(!Route.only("Studio", in: [remote, active, unknown, divider, original]))
precondition(!Route.only("Studio", in: [remote, divider, active, original]))
precondition(!Route.only("studio", in: [remote, active, divider, original]))

let fields: [String: Any] = [
    "id": "101", "title": "Preludes: No. 7", "album": "Piano", "artist": "Artist",
    "url": "https://music.apple.com/us/album/title/20?i=101", "playable": true,
    "kind": "song", "duration_s": 77
]
func parseInput(_ overrides: [String: Any] = [:], speaker: String = "Studio", count: Int = 1) -> Request? {
    let song = fields.merging(overrides) { _, new in new }
    let json: [String: Any] = ["speaker": speaker, "songs": Array(repeating: song, count: count)]
    guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
    return try? Request.parse(data)
}
guard let first = parseInput()?.songs.first, let second = parseInput(["title": "Study"])?.songs.first else {
    fatalError("Expected playable catalog song objects")
}
precondition(first.albumURL?.absoluteString == "music://music.apple.com/us/album/20")
precondition(first.matchesTrack(["No. 7", "1:17"]))
precondition(!first.matchesTrack(["No. 7", "1:22"]))
precondition(!first.matchesTrack(["No. 77", "1:17"]))
precondition(!first.matchesQueued([first.title, "Other album"]))
precondition(!first.matchesQueued([first.title, "Other Artist — Other Piano"]))
let titleTrack = parseInput(["title": "Piano"])!.songs[0]
precondition(!titleTrack.matchesQueued(["Piano", "Other Artist"]))
precondition(first.matchesQueued([first.title, first.artist]))
precondition(first.matchesQueued([first.title, "Artist · Piano"]))
precondition(first.matchesQueued([first.title, "Artist — Piano"]))
precondition(first.matchesQueued([first.title, "Composer — Artist — Piano"]))
precondition(!first.matchesQueued([first.title, "Artist and Someone Else — Piano"]))
let tracks = [[first.title, "Artist — Piano"], [second.title, "Artist — Piano"]]
precondition(Song.queueMatches(tracks, [first, second]))
precondition(!Song.queueMatches(tracks, [second, first]))
precondition(!Song.queueMatches(tracks, [first]))
precondition(!Song.queueMatches([], [first]))
precondition(Song.queueMatches([], []))
precondition(Song.isIdle(["Not Playing"], queueEmpty: true, sliderEnabled: false))
precondition(Song.isIdle(["未在播放"], queueEmpty: true, sliderEnabled: false))
precondition(!Song.isIdle(["Not Playing", "Artist"], queueEmpty: true, sliderEnabled: false))
precondition(!Song.isIdle(["未在播放"], queueEmpty: false, sliderEnabled: false))
precondition(!Song.isIdle(["Not Playing"], queueEmpty: true, sliderEnabled: true))
precondition(!Song.isIdle(["Not Playing"], queueEmpty: true, sliderEnabled: nil))
precondition(!Song.isIdle(nil, queueEmpty: true, sliderEnabled: false))
precondition(parseInput(["playable": false]) == nil)
precondition(parseInput(["kind": "album"]) == nil)
precondition(parseInput(["id": "102"]) == nil)
precondition(parseInput(speaker: " ") == nil)
precondition(parseInput(count: 0) == nil)
precondition(parseInput(count: 51) == nil)
for link in [
    "file:///us/album/20?i=101", "https://music.apple.com.example.org/us/album/20?i=101",
    "https://other@music.apple.com/us/album/20?i=101", "https://music.apple.com/us/album/20?i=101&i=102",
    "https://music.apple.com/us/playlist/20?i=101", "https://music.apple.com/us/album/text?i=101"
] {
    precondition(parseInput(["url": link]) == nil)
}
print("HomePod input, device selection and queue checks passed")
