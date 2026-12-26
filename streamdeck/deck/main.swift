import AppKit
import CoreAudio

// MARK: - Microphone state

func readUInt32s(
    _ object: AudioObjectID,
    _ selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> [UInt32] {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr else { return [] }
    var values = [UInt32](repeating: 0, count: Int(size) / MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &values) == noErr else { return [] }
    // The list can shrink between the two calls.
    return Array(values.prefix(Int(size) / MemoryLayout<UInt32>.size))
}

// One call to coreaudiod instead of the two that a list needs. This runs for every audio process, twice a second.
func readUInt32(
    _ object: AudioObjectID,
    _ selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> UInt32? {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
    return value
}

func bundleID(of process: AudioObjectID) -> String? {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioProcessPropertyBundleID,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
}

// "Hey Siri" detection, which has input running while other apps play sound.
let siriListener = "com.apple.CoreSpeech"

func isAnyMicRunning() -> Bool {
    readUInt32s(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).contains {
        readUInt32($0, kAudioDevicePropertyDeviceIsRunningSomewhere) == 1
            && !readUInt32s($0, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).isEmpty
    }
}

// Asks per process, not per device: a headset playing sound also counts as a "running" device.
// Polled, because listeners on audio processes miss changes.
func recordingProcesses() -> [AudioObjectID] {
    if !isAnyMicRunning() { return [] } // asking every process is expensive
    let processes = readUInt32s(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
    return processes.filter {
        readUInt32($0, kAudioProcessPropertyIsRunningInput) == 1 && bundleID(of: $0) != siriListener
    }
}

// Returns nil for processes that are not part of an app, such as system services.
func appPath(of process: AudioObjectID) -> String? {
    guard let pid = readUInt32(process, kAudioProcessPropertyPID) else { return nil }
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(Int32(pid), &buffer, UInt32(buffer.count)) > 0 else { return nil }
    let path = String(cString: buffer)
    // Helpers are apps inside the main app, so the first ".app" is the one people know.
    guard let end = path.range(of: ".app/") else { return nil }
    return path[..<end.lowerBound] + ".app"
}

// Keeps the order of the previous list, so icons stay in place while other apps come and go.
func updatedApps(_ previous: [String], for processes: [AudioObjectID]) -> [String] {
    let current = processes.compactMap(appPath)
    var apps = previous.filter(current.contains)
    for app in current where !apps.contains(app) { apps.append(app) }
    return apps
}

func isMicMuted() -> Bool {
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard let mic = readUInt32(system, kAudioHardwarePropertyDefaultInputDevice) else { return false }
    return readUInt32(mic, kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeInput) == 1
}

// Sets every input, not just the default one: an app can be set to use a different mic.
// Devices without a mute control (such as an iPhone mic) ignore this.
func setMicMuted(_ muted: Bool) {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioObjectPropertyScopeInput,
        mElement: kAudioObjectPropertyElementMain
    )
    var value: UInt32 = muted ? 1 : 0
    for device in readUInt32s(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices) {
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }
}

// MARK: - Drawing

// Returns a PNG as a data URI. The origin is the bottom left corner.
func drawImage(width: Int, height: Int, _ draw: () -> Void) -> String {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    draw()
    let png = bitmap.representation(using: .png, properties: [:])!
    return "data:image/png;base64," + png.base64EncodedString()
}

func drawAppIcon(_ appPath: String, in rect: NSRect, operation: NSCompositingOperation = .sourceOver) {
    // Mac app icons have an empty margin of 100/1024 on each side; draw it outside the rect.
    let margin = rect.width * 100 / 824
    NSWorkspace.shared.icon(forFile: appPath)
        .draw(in: rect.insetBy(dx: -margin, dy: -margin), from: .zero, operation: operation, fraction: 1)
}

// Long text ends in "…". x and y are the middle of the text.
func drawCentered(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineBreakMode = .byTruncatingTail
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style,
    ]
    let height = text.size(withAttributes: attributes).height
    let halfWidth = min(x, 144 - x) - 5
    text.draw(in: NSRect(x: x - halfWidth, y: y - height / 2, width: 2 * halfWidth, height: height), withAttributes: attributes)
}

// The "in use" key with the apps around the mic: up to four icons, or three and a count.
func drawMicInUse(by apps: [String]) -> String {
    drawImage(width: 144, height: 144) {
        let background = Bundle.main.bundleURL.appendingPathComponent("images/active.svg")
        NSImage(contentsOf: background)?.draw(in: NSRect(x: 0, y: 0, width: 144, height: 144))

        let size: CGFloat = 42
        let topRight = NSPoint(x: 98, y: 96), topLeft = NSPoint(x: 4, y: 96)
        let middleLeft = NSPoint(x: 4, y: 49), middleRight = NSPoint(x: 98, y: 49)
        let spots = [topRight, topLeft, middleLeft, middleRight]
        let shown = apps.count > spots.count ? Array(apps.prefix(3)) : apps

        for (app, spot) in zip(shown, spots) {
            // A red edge separates light icons from the white mic.
            NSColor(red: 0xd7 / 255.0, green: 0, blue: 0x15 / 255.0, alpha: 1).setFill()
            let edge = NSRect(x: spot.x - 3, y: spot.y - 3, width: size + 6, height: size + 6)
            NSBezierPath(roundedRect: edge, xRadius: 13, yRadius: 13).fill()
            drawAppIcon(app, in: NSRect(x: spot.x, y: spot.y, width: size, height: size))
        }
        if apps.count > shown.count {
            let text = "+\(apps.count - shown.count)"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 26, weight: .heavy), .foregroundColor: NSColor.white,
            ]
            let bounds = text.size(withAttributes: attributes)
            let center = NSPoint(x: middleRight.x + size / 2, y: middleRight.y + size / 2)
            text.draw(at: NSPoint(x: center.x - bounds.width / 2, y: center.y - bounds.height / 2), withAttributes: attributes)
        }
    }
}

// MARK: - Claude usage

struct UsageLimit: Equatable {
    let label: String
    let percent: Int
    let timeLeft: String
    let elapsedPercent: Int? // how much of the window has passed, nil when it is over
}

func usageLimit(_ label: String, windowMinutes: Int, resetsAt: Int, percent: Int) -> UsageLimit {
    let seconds = resetsAt - Int(Date().timeIntervalSince1970)
    // The window is over, and the next one only starts with the next message.
    if seconds <= 0 { return UsageLimit(label: label, percent: 0, timeLeft: "-", elapsedPercent: nil) }

    let minutes = (seconds + 59) / 60
    let timeLeft: String
    if minutes >= 24 * 60 {
        timeLeft = "\(minutes / (24 * 60))d \(minutes / 60 % 24)h"
    } else if minutes >= 60 {
        timeLeft = "\(minutes / 60)h \(minutes % 60)m"
    } else {
        timeLeft = "\(minutes)m"
    }
    let elapsed = max(0, 100 - minutes * 100 / windowMinutes)
    return UsageLimit(label: label, percent: percent, timeLeft: timeLeft, elapsedPercent: elapsed)
}

// Written by claude/.claude/statusline-command.sh into Claude's config folder. The work laptop
// also has a personal one (see the Makefile), so use the file that changed last.
func usageLimitsFile() -> URL? {
    let home = URL(fileURLWithPath: NSHomeDirectory())
    let files = [".claude", ".claude-personal"].map { home.appendingPathComponent("\($0)/usage-limits") }
    func changed(_ file: URL) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? .distantPast
    }
    return files.max { changed($0) < changed($1) }
}

func readUsageLimits() -> [UsageLimit]? {
    guard let file = usageLimitsFile(), let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
    let numbers = text.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
    guard numbers.count == 4 else { return nil }
    return [
        usageLimit("5H", windowMinutes: 5 * 60, resetsAt: numbers[0], percent: numbers[1]),
        usageLimit("7D", windowMinutes: 7 * 24 * 60, resetsAt: numbers[2], percent: numbers[3]),
    ]
}

// Draws the 200x100 part of the touch strip above one dial, as a PNG data URI.
func drawUsage(_ limit: UsageLimit) -> String {
    drawImage(width: 200, height: 100) {
        let width = 200, height = 100
        let left: CGFloat = 14, right: CGFloat = 186

        // y is the vertical middle of the text, measured from the bottom.
        func draw(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor, alignRight: Bool = false) {
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let bounds = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: alignRight ? right - bounds.width : left, y: y - bounds.height / 2), withAttributes: attributes)
        }
        func fillBar(width: CGFloat, color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: left, y: 11, width: width, height: 9), xRadius: 4.5, yRadius: 4.5).fill()
        }

        NSColor(white: 0.05, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()

        let grey = NSColor(white: 0.62, alpha: 1)
        draw(limit.label, y: 78, size: 17, weight: .bold, color: grey)
        draw(limit.timeLeft, y: 78, size: 17, weight: .semibold, color: grey, alignRight: true)
        // "100%" needs a smaller font to leave room for the pace.
        draw("\(limit.percent)%", y: 48, size: limit.percent >= 100 ? 36 : 40, weight: .heavy, color: .white)

        // Same thresholds as the status line.
        let color: NSColor = limit.percent >= 80 ? .systemRed : limit.percent >= 50 ? .systemYellow : .systemGreen
        let barWidth = right - left
        fillBar(width: barWidth, color: NSColor(white: 0.2, alpha: 1))
        if limit.percent > 0 {
            fillBar(width: max(9, barWidth * CGFloat(min(limit.percent, 100)) / 100), color: color)
        }

        if let elapsed = limit.elapsedPercent {
            NSColor.white.setFill()
            NSRect(x: left + barWidth * CGFloat(elapsed) / 100 - 1.5, y: 7, width: 3, height: 17).fill()

            // The margin keeps the first messages of a window from counting as too fast.
            let paceMargin = 5
            if limit.percent >= 100 {
                draw("used up", y: 45, size: 15, weight: .semibold, color: .systemRed, alignRight: true)
            } else if limit.percent > elapsed + paceMargin {
                draw("too fast", y: 45, size: 15, weight: .semibold, color: .systemYellow, alignRight: true)
            } else {
                draw("on pace", y: 45, size: 15, weight: .semibold, color: .systemGreen, alignRight: true)
            }
        }
    }
}

// MARK: - Herdr agents

let herdrApp = URL(fileURLWithPath: "/Applications/Herdr.app")

struct HerdrList: Decodable {
    struct Space: Decodable { let tabs: [Tab] }
    struct Tab: Decodable { let terminals: [Terminal] }
    struct Terminal: Decodable {
        let status: String?
        let sub_agents: [Terminal]?
    }
    let spaces: [Space]
}

func countStatuses(_ terminals: [HerdrList.Terminal], into counts: inout [String: Int]) {
    for terminal in terminals {
        if let status = terminal.status { counts[status, default: 0] += 1 }
        countStatuses(terminal.sub_agents ?? [], into: &counts)
    }
}

func isHerdrOpen() -> Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: "dev.herdr.app").isEmpty
}

// "hc events" prints a line when any agent changes, or is looked at, and costs nothing in between.
// It only says when to ask "herdr-app ls" again, because its own statuses are not the ones shown.
func watchAgents() {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: NSHomeDirectory() + "/.local/bin/hc")
    process.arguments = ["events", "--json"]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    output.fileHandleForReading.readabilityHandler = { handle in
        let data = handle.availableData
        if data.isEmpty { handle.readabilityHandler = nil } // it ended
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        let hasNews = lines.contains { !$0.contains("\"method\":\"heartbeat\"") }
        DispatchQueue.main.async {
            // For a few seconds, because the window can be behind the event.
            if hasNews { readAgentsUntil = Date().addingTimeInterval(6) }
            if data.isEmpty { isWatchingAgents = false }
        }
    }
    isWatchingAgents = (try? process.run()) != nil
}

// Returns nil when Herdr is closed or does not answer. Blocks, so never call it on the main thread.
func readAgentCounts() -> [String: Int]? {
    if !isHerdrOpen() { return nil }
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: NSHomeDirectory() + "/.local/bin/herdr-app")
    process.arguments = ["ls"]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard let list = try? JSONDecoder().decode(HerdrList.self, from: data) else { return nil }

    var counts: [String: Int] = [:]
    countStatuses(list.spaces.flatMap(\.tabs).flatMap(\.terminals), into: &counts)
    return counts
}

// Draws the Herdr icon with the four counts below it, as a PNG data URI.
// The icon is red when an agent is blocked, or else blue when one is done.
func drawAgentCounts(_ counts: [String: Int]?) -> String {
    drawImage(width: 144, height: 144) {
        let size: CGFloat = 144

        let key = NSRect(x: 0, y: 0, width: size, height: size)
        drawAppIcon(herdrApp.path, in: key)

        if let counts {
            var tint: NSColor?
            if counts["blocked", default: 0] > 0 {
                tint = NSColor(red: 0xd7 / 255.0, green: 0, blue: 0x15 / 255.0, alpha: 1)
            } else if counts["done", default: 0] > 0 {
                tint = NSColor(red: 0, green: 0x6a / 255.0, blue: 1, alpha: 1)
            }
            if let tint {
                tint.setFill()
                key.fill(using: .multiply)
                // The fill also covers the transparent corners; cut them out again.
                drawAppIcon(herdrApp.path, in: key, operation: .destinationIn)
            }

            NSColor(white: 0.05, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: size, height: 46).fill()
            let columns: [(status: String, color: NSColor)] = [
                ("blocked", .systemRed), ("done", .systemBlue), ("working", .systemOrange), ("idle", .systemGray),
            ]
            for (index, column) in columns.enumerated() {
                let count = counts[column.status] ?? 0
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: count > 9 ? 25 : 32, weight: .heavy),
                    .foregroundColor: column.color.withAlphaComponent(count == 0 ? 0.4 : 1),
                ]
                let text = String(count)
                let bounds = text.size(withAttributes: attributes)
                let center = size / 4 * (CGFloat(index) + 0.5)
                text.draw(at: NSPoint(x: center - bounds.width / 2, y: 23 - bounds.height / 2), withAttributes: attributes)
            }
        }
    }
}

// MARK: - Running tools

// Returns the output, or nil when the tool fails. Blocks, so never call it on the main thread.
func runTool(_ path: String, _ arguments: [String], input: String = "") -> String? {
    let process = Process()
    let output = Pipe(), standardInput = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardInput = standardInput
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    standardInput.fileHandleForWriting.write(Data(input.utf8))
    try? standardInput.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}

// MARK: - Stream Deck connection

func argument(_ name: String) -> String {
    guard let index = CommandLine.arguments.firstIndex(of: name), index + 1 < CommandLine.arguments.count else {
        fatalError("Missing argument \(name)")
    }
    return CommandLine.arguments[index + 1]
}

let url = URL(string: "ws://127.0.0.1:\(argument("-port"))")!
let session = URLSession(configuration: .default, delegate: nil, delegateQueue: .main)
let socket = session.webSocketTask(with: url)

let statusAction = "in.fmor.deck.mic-status"
let muteAction = "in.fmor.deck.mic-mute"
let usageAction = "in.fmor.deck.claude-usage"
let herdrAction = "in.fmor.deck.herdr"

var visibleKeys: [String: String] = [:] // key context -> action UUID
var micInUse = false
var micApps: [String] = []
var micInUseImage = drawMicInUse(by: [])
var micMuted = isMicMuted()
var usageIndex = 0 // which limit is shown
var shownUsage: UsageLimit?
var usageImage: String?
var agentCounts: [String: Int]?
var agentImage = drawAgentCounts(nil)
var isReadingAgents = false
var isWatchingAgents = false
var readAgentsUntil = Date.distantPast
var lastAgentWatch = Date.distantPast
var lastAgentRead = Date.distantPast
let discord = DiscordClient()

func send(_ message: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: message)
    socket.send(.string(String(decoding: data, as: UTF8.self))) { error in
        if error != nil { exit(1) }
    }
}

// Goes to Stream Deck's own log. Skips repeats, because failed connections are retried every few seconds.
var lastLogMessage = ""
func log(_ message: String) {
    if message == lastLogMessage { return }
    lastLogMessage = message
    send(["event": "logMessage", "payload": ["message": message]])
}

func redraw(_ redrawnAction: String) {
    for (key, action) in visibleKeys where action == redrawnAction {
        showState(on: key, action: action)
    }
}

func showState(on key: String, action: String) {
    if action == brightnessAction {
        send(["event": "setImage", "context": key, "payload": ["image": drawBrightness(brightness)]])
        return
    }
    if action == slackAction {
        send(["event": "setImage", "context": key, "payload": ["image": drawSlack(slackBadge)]])
        return
    }
    if action == discordAction {
        send(["event": "setImage", "context": key, "payload": ["image": drawDiscord(discord.status)]])
        return
    }
    if action == usageAction {
        if let usageImage {
            send(["event": "setFeedback", "context": key, "payload": ["canvas": usageImage]])
        }
        return
    }
    if action == systemVolumeAction {
        send(["event": "setFeedback", "context": key, "payload": ["canvas": drawOutputVolume(outputVolume)]])
        return
    }
    if action == spotifyTrackAction || action == spotifyVolumeAction {
        send(["event": "setFeedback", "context": key, "payload": ["canvas": drawSpotify(spotifyStatus, action: action)]])
        return
    }
    if action == herdrAction {
        send(["event": "setImage", "context": key, "payload": ["image": agentImage]])
        return
    }
    let isOn = action == muteAction ? micMuted : micInUse
    if action == statusAction {
        send(["event": "setImage", "context": key, "payload": ["image": micInUseImage, "state": 1]])
    }
    send(["event": "setState", "context": key, "payload": ["state": isOn ? 1 : 0]])
}

func refresh() {
    let recording = recordingProcesses()
    let currentInUse = !recording.isEmpty
    let currentApps = updatedApps(micApps, for: recording)
    let currentMuted = isMicMuted()
    if currentInUse == micInUse && currentApps == micApps && currentMuted == micMuted { return }
    if currentApps != micApps { micInUseImage = drawMicInUse(by: currentApps) }
    micInUse = currentInUse
    micApps = currentApps
    micMuted = currentMuted
    for (key, action) in visibleKeys where action == statusAction || action == muteAction {
        showState(on: key, action: action)
    }
}

func refreshUsage() {
    guard let limit = readUsageLimits()?[usageIndex], limit != shownUsage else { return }
    shownUsage = limit
    usageImage = drawUsage(limit)
    for (key, action) in visibleKeys where action == usageAction {
        showState(on: key, action: action)
    }
}

func refreshAgents() {
    if isReadingAgents || !visibleKeys.values.contains(herdrAction) { return }
    if !isWatchingAgents && Date().timeIntervalSince(lastAgentWatch) > 30 {
        lastAgentWatch = Date()
        watchAgents()
    }
    // Every 30 seconds in any case, should an event ever be missing.
    let isCurrent = isWatchingAgents && Date() > readAgentsUntil && agentCounts != nil && Date().timeIntervalSince(lastAgentRead) < 30
    if isCurrent && isHerdrOpen() { return }
    lastAgentRead = Date()
    isReadingAgents = true
    DispatchQueue.global().async {
        let counts = readAgentCounts()
        DispatchQueue.main.async {
            isReadingAgents = false
            if counts == agentCounts { return }
            agentCounts = counts
            agentImage = drawAgentCounts(counts)
            for (key, action) in visibleKeys where action == herdrAction {
                showState(on: key, action: action)
            }
        }
    }
}

func toggleMute(from key: String) {
    let target = !isMicMuted()
    setMicMuted(target)
    if isMicMuted() != target {
        // The current mic has no mute control, so show the warning sign instead of pretending.
        send(["event": "showAlert", "context": key])
    }
    refresh()
}

func handle(_ text: String) {
    guard let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
          let event = message["event"] as? String,
          let key = message["context"] as? String,
          let action = message["action"] as? String
    else { return }

    if event == "willAppear" {
        visibleKeys[key] = action
        if action == brightnessAction {
            let settings = (message["payload"] as? [String: Any])?["settings"] as? [String: Any]
            followsScreen = settings?["auto"] as? Bool ?? true
        }
        showState(on: key, action: action)
        spotifyChanged()
        if action == brightnessAction { refreshBrightness() }
    } else if event == "willDisappear" {
        visibleKeys[key] = nil
    } else if event == "keyDown" && action == muteAction {
        toggleMute(from: key)
    } else if (event == "dialDown" || event == "touchTap") && action == usageAction {
        usageIndex = 1 - usageIndex
        refreshUsage()
    } else if event == "keyDown" && action == herdrAction {
        NSWorkspace.shared.open(herdrApp)
    } else if event == "keyDown" && action == brightnessAction {
        changeBrightness(from: key)
    } else if event == "keyDown" && action == slackAction {
        NSWorkspace.shared.open(slackApp)
    } else if event == "keyDown" && action == discordAction {
        pressDiscord()
    } else if event == "dialRotate", let payload = message["payload"] as? [String: Any], let ticks = payload["ticks"] as? Int {
        if action == systemVolumeAction, let volume = outputVolume { setOutputVolume(volume.percent + ticks * 2) }
        if action == spotifyTrackAction { skipTrack(ticks: ticks) }
        if action == spotifyVolumeAction { setSpotifyVolume(spotifyVolume + ticks * 4) }
    } else if event == "dialDown" || event == "touchTap" {
        if action == systemVolumeAction { toggleOutputMute() }
        if action == spotifyTrackAction { togglePlayback() }
        if action == spotifyVolumeAction { toggleSpotifyMute() }
    }
}

func receiveNext() {
    socket.receive { result in
        switch result {
        case .success(.string(let text)):
            handle(text)
            receiveNext()
        case .success:
            receiveNext()
        case .failure:
            // Stream Deck closed the connection, so the plugin has nothing left to do.
            exit(0)
        }
    }
}

socket.resume()
send(["event": argument("-registerEvent"), "uuid": argument("-pluginUUID")])
receiveNext()
refresh()
refreshOutputVolume()
refreshUsage()
watchSpotify()

let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
    refresh()
    refreshOutputVolume()
    followScreen()
}
let appTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    refreshUsage()
    refreshAgents()
    refreshSlack()
    if visibleKeys.values.contains(discordAction) { discord.update() }
    if brightness == nil && visibleKeys.values.contains(brightnessAction) { refreshBrightness() }
}
let spotifyTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
    refreshSpotify()
}

RunLoop.main.run()
