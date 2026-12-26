import AppKit
import ScriptingBridge

let spotifyTrackAction = "in.fmor.deck.spotify-track"
let spotifyVolumeAction = "in.fmor.deck.spotify-volume"

struct SpotifyState: Equatable {
    var title: String
    var artist: String
    var isPlaying: Bool
    var position: Int // seconds
    var duration: Int // seconds
    var volume: Int
}

enum SpotifyStatus: Equatable {
    case closed
    case noAccess // macOS does not let us control Spotify (yet)
    case open(SpotifyState)
}

var spotifyStatus = SpotifyStatus.closed
var spotifyVolume = -10 // what we last showed or set
var volumeBeforeMute: Int?
var keepVolumeUntil = Date.distantPast
var lastSkip = Date.distantPast
var isReadingSpotify = false
var readSongUntil = Date.distantPast

// One queue, so commands arrive in order and a slow answer never blocks the keys.
let spotifyQueue = DispatchQueue(label: "spotify")

// MARK: - Talking to Spotify (only on spotifyQueue)

// Kept while Spotify runs, because creating it is slower than all the commands together.
var spotifyApp: (pid: pid_t, app: SBApplication)?

func openSpotify() -> SBApplication? {
    // Sending a command to a closed app would launch it.
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first
    guard let pid = running?.processIdentifier else { return nil }
    if let spotifyApp, spotifyApp.pid == pid { return spotifyApp.app }
    guard let app = SBApplication(processIdentifier: pid) else { return nil }
    app.timeout = 120 // in ticks, so 2 seconds
    spotifyApp = (pid, app)
    return app
}

// Reads only the volume and position when the song is known.
func readSpotify(knownSong: SpotifyState?) -> SpotifyStatus {
    guard let app = openSpotify() else { return .closed }
    let volume = app.value(forKey: "soundVolume") as? Int
    if app.lastError() != nil { return .noAccess }
    if var state = knownSong {
        state.volume = volume ?? 0
        state.position = Int(app.value(forKey: "playerPosition") as? Double ?? 0)
        return .open(state)
    }

    let playing: UInt32 = 0x6B50_5350 // 'kPSP' in Spotify's scripting dictionary
    let track = app.value(forKey: "currentTrack") as? SBObject
    return .open(SpotifyState(
        title: track?.value(forKey: "name") as? String ?? "",
        artist: track?.value(forKey: "artist") as? String ?? "",
        isPlaying: (app.value(forKey: "playerState") as? NSNumber)?.uint32Value == playing,
        position: Int(app.value(forKey: "playerPosition") as? Double ?? 0),
        duration: (track?.value(forKey: "duration") as? Int ?? 0) / 1000,
        volume: volume ?? 0
    ))
}

// MARK: - Showing the state

func refreshSpotify() {
    let isVisible = visibleKeys.values.contains { $0 == spotifyTrackAction || $0 == spotifyVolumeAction }
    if isReadingSpotify || !isVisible { return }
    isReadingSpotify = true
    var knownSong: SpotifyState?
    if case .open(let state) = spotifyStatus, Date() > readSongUntil { knownSong = state }
    spotifyQueue.async {
        let status = readSpotify(knownSong: knownSong)
        DispatchQueue.main.async {
            isReadingSpotify = false
            showSpotify(status)
        }
    }
}

func showSpotify(_ newStatus: SpotifyStatus) {
    var status = newStatus
    if case .open(var state) = status {
        // Spotify needs a moment to apply a new volume, and often reports it one lower than it was set.
        if Date() < keepVolumeUntil || abs(state.volume - spotifyVolume) <= 1 {
            state.volume = spotifyVolume
            status = .open(state)
        }
        spotifyVolume = state.volume
    }
    if status == spotifyStatus { return }
    var isSameVolume = false
    if case .open(let old) = spotifyStatus, case .open(let new) = status { isSameVolume = old.volume == new.volume }
    spotifyStatus = status
    redraw(spotifyTrackAction)
    if !isSameVolume { redraw(spotifyVolumeAction) }
}

// Reads the song again for a few seconds, in case Spotify announces it before it answers with it.
func spotifyChanged() {
    readSongUntil = Date().addingTimeInterval(3)
    refreshSpotify()
}

// Spotify announces every song change, play and pause.
func watchSpotify() {
    DistributedNotificationCenter.default().addObserver(
        forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
    ) { _ in spotifyChanged() }
}

// MARK: - Dials

func skipTrack(ticks: Int) {
    // A quick turn sends several ticks, but should skip only one song.
    if Date().timeIntervalSince(lastSkip) < 0.4 { return }
    lastSkip = Date()
    spotifyQueue.async {
        guard let app = openSpotify() else { return }
        if ticks > 0 {
            app.perform(Selector(("nextTrack")))
        } else {
            // Later in a song, "previous" would only restart it.
            app.setValue(0, forKey: "playerPosition")
            app.perform(Selector(("previousTrack")))
        }
    }
}

func togglePlayback() {
    spotifyQueue.async { openSpotify()?.perform(Selector(("playpause"))) }
}

func setSpotifyVolume(_ volume: Int) {
    guard case .open(var state) = spotifyStatus else { return }
    state.volume = min(max(volume, 0), 100)
    spotifyVolume = state.volume
    keepVolumeUntil = Date().addingTimeInterval(1)
    showSpotify(.open(state))
    let target = state.volume
    spotifyQueue.async { openSpotify()?.setValue(target, forKey: "soundVolume") }
}

func toggleSpotifyMute() {
    if spotifyVolume > 0 {
        volumeBeforeMute = spotifyVolume
        setSpotifyVolume(0)
    } else {
        setSpotifyVolume(volumeBeforeMute ?? 50)
    }
}

// MARK: - Drawing (200x100, the part of the touch strip above one dial)

let spotifyGreen = NSColor(red: 0x1D / 255.0, green: 0xB9 / 255.0, blue: 0x54 / 255.0, alpha: 1)
let dialGrey = NSColor(white: 0.62, alpha: 1)

// y is the vertical middle of the line, measured from the bottom. Long text ends in "…".
func drawLine(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor, alignment: NSTextAlignment = .left) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = .byTruncatingTail
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style,
    ]
    let height = text.size(withAttributes: attributes).height
    text.draw(in: NSRect(x: 14, y: y - height / 2, width: 172, height: height), withAttributes: attributes)
}

func drawProgress(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, fraction: CGFloat, color: NSColor) {
    let radius = height / 2
    NSColor(white: 0.2, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius).fill()
    if fraction <= 0 { return }
    color.setFill()
    let filled = max(height, width * min(fraction, 1))
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: filled, height: height), xRadius: radius, yRadius: radius).fill()
}

func drawMessage(_ title: String, _ detail: String) {
    drawLine(title, y: 62, size: 20, weight: .bold, color: dialGrey)
    drawLine(detail, y: 36, size: 14, weight: .medium, color: dialGrey)
}

func drawSpotify(_ status: SpotifyStatus, action: String) -> String {
    drawImage(width: 200, height: 100) {
        NSColor(white: 0.05, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 200, height: 100).fill()

        switch status {
        case .closed:
            drawMessage("Spotify", "not open")
        case .noAccess:
            drawMessage("No access", "Settings: Automation")
        case .open(let state) where action == spotifyVolumeAction:
            drawVolume(label: "SPOTIFY", percent: state.volume, isMuted: state.volume == 0, color: spotifyGreen)
        case .open(let state) where state.title.isEmpty:
            drawMessage("Spotify", "nothing playing")
        case .open(let state):
            let color = state.isPlaying ? spotifyGreen : dialGrey
            drawLine(state.title, y: 77, size: 20, weight: .bold, color: .white)
            drawLine(state.artist, y: 51, size: 16, weight: .medium, color: dialGrey)
            let symbol = NSImage(systemSymbolName: state.isPlaying ? "play.fill" : "pause.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .bold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [color])))
            if let symbol {
                symbol.draw(at: NSPoint(x: 14, y: 21 - symbol.size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
            }
            let fraction = state.duration > 0 ? CGFloat(state.position) / CGFloat(state.duration) : 0
            drawProgress(x: 36, y: 17.5, width: 98, height: 7, fraction: fraction, color: color)
            let time = String(format: "%d:%02d", state.position / 60, state.position % 60)
            drawLine(time, y: 21, size: 15, weight: .semibold, color: dialGrey, alignment: .right)
        }
    }
}
