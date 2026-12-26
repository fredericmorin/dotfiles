import AppKit
import IOKit

let brightnessAction = "in.fmor.deck.brightness"
let brightnessLevels = [25, 50, 100]

// Screen brightness in nits and the Stream Deck level that looks the same, matched by eye.
let brightnessCurve: [(nits: Double, level: Double)] = [(0, 0), (61, 25), (242, 50), (480, 100)]
let lowestAutoLevel = 10 // below this, the keys are hard to read

var brightness: Int? // nil until the Stream Deck app has told us
var followsScreen = false // "AUTO", saved in the key's settings
var isFollowing = false
var lastFollow = Date.distantPast
var isReadingBrightness = false
let serverQueue = DispatchQueue(label: "stream-deck-server")
let server = StreamDeckServer()

// Plugins cannot change the device's brightness, but the MCP server in the Stream Deck app can.
// It has to be on: Preferences > AI > HTTP server. Use only on serverQueue, because calls block.
final class StreamDeckServer {
    private var session: String?
    private var generation: String?

    func call(_ tool: String, _ arguments: [String: Any]) -> [String: Any]? {
        if let result = attempt(tool, arguments) { return result }
        // The session ends after a while, and when the app restarts. Try once with a new one.
        session = nil
        generation = nil
        return attempt(tool, arguments)
    }

    private func attempt(_ tool: String, _ arguments: [String: Any]) -> [String: Any]? {
        if session == nil {
            let client = ["name": "freds-deck", "version": "1"]
            let hello: [String: Any] = ["protocolVersion": "2025-06-18", "capabilities": [:] as [String: Any], "clientInfo": client]
            guard request("initialize", hello, id: 1) != nil else { return nil }
            _ = request("notifications/initialized", [:], id: nil)
        }
        if generation == nil {
            // Elgato keeps this text for its statistics.
            let task = ["task_description": "Change the device brightness when a key is pressed."]
            generation = callTool("generation_start", task)?["generation_id"] as? String
        }
        guard let generation else { return nil }
        return callTool(tool, arguments.merging(["generation_id": generation]) { a, _ in a })
    }

    private func callTool(_ name: String, _ arguments: [String: Any]) -> [String: Any]? {
        guard let result = request("tools/call", ["name": name, "arguments": arguments], id: 2),
              result["isError"] as? Bool != true
        else { return nil }
        return result["structuredContent"] as? [String: Any] ?? [:]
    }

    private func request(_ method: String, _ parameters: [String: Any], id: Int?) -> [String: Any]? {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": parameters]
        message["id"] = id
        var request = URLRequest(url: URL(string: "http://127.0.0.1:29001/mcp")!, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id")
        request.httpBody = try! JSONSerialization.data(withJSONObject: message)

        var body = Data()
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) {
                body = data ?? Data()
                if let new = response.value(forHTTPHeaderField: "Mcp-Session-Id") { self.session = new }
            }
            done.signal()
        }.resume()
        done.wait()

        // The answer is an event stream; the JSON is on the line that starts with "data: ".
        for line in String(decoding: body, as: UTF8.self).split(separator: "\n") where line.hasPrefix("data: ") {
            let answer = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any]
            return answer?["result"] as? [String: Any]
        }
        return nil
    }
}

func readDevice() -> (id: String, brightness: Int)? {
    let devices = server.call("device_list", [:])?["devices"] as? [[String: Any]] ?? []
    guard let device = devices.first(where: { $0["type"] as? String == "Stream Deck +" }),
          let id = device["id"] as? String, let brightness = device["brightness"] as? Int
    else { return nil }
    return (id, brightness)
}

func showBrightness(_ newBrightness: Int?) {
    if newBrightness == brightness { return }
    brightness = newBrightness
    redraw(brightnessAction)
}

func refreshBrightness() {
    if isReadingBrightness { return }
    isReadingBrightness = true
    serverQueue.async {
        let current = readDevice()?.brightness
        DispatchQueue.main.async {
            isReadingBrightness = false
            if current == nil { log("Brightness: no answer. Is the HTTP server on, in Preferences > AI?") }
            showBrightness(current)
        }
    }
}

func setBrightness(_ level: Int, completion: @escaping (Bool) -> Void) {
    serverQueue.async {
        let device = readDevice()
        let isSet = device.map { server.call("device_set_settings", ["device_id": $0.id, "brightness": level]) != nil } ?? false
        DispatchQueue.main.async {
            if isSet { showBrightness(level) }
            completion(isSet)
        }
    }
}

// AUTO, 25, 50, 100, and back to AUTO.
func changeBrightness(from key: String) {
    let next = followsScreen ? brightnessLevels[0] : brightnessLevels.first { $0 > (brightness ?? 0) }
    setFollowsScreen(next == nil, key: key)
    guard let next else { return followScreen() }
    setBrightness(next) { isSet in
        if !isSet { send(["event": "showAlert", "context": key]) }
    }
}

// MARK: - Following the laptop's screen

func setFollowsScreen(_ follows: Bool, key: String) {
    followsScreen = follows
    lastFollow = .distantPast
    send(["event": "setSettings", "context": key, "payload": ["auto": follows]])
    redraw(brightnessAction)
}

// Undocumented, but it is the real light output, unlike the brightness slider.
// Nil when the lid is closed or the screen is off.
func screenNits() -> Double? {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebuffer"), &iterator) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(iterator) }
    while case let screen = IOIteratorNext(iterator), screen != 0 {
        defer { IOObjectRelease(screen) }
        func property(_ name: String) -> Any? {
            IORegistryEntryCreateCFProperty(screen, name as CFString, nil, 0)?.takeRetainedValue()
        }
        if property("external") as? Bool == true { continue }
        if let level = property("IOMFBBrightnessLevel") as? Double, level > 0 { return level / 65536 }
    }
    return nil
}

func autoLevel(nits: Double) -> Int {
    for (low, high) in zip(brightnessCurve, brightnessCurve.dropFirst()) where nits <= high.nits {
        let level = low.level + (high.level - low.level) * (nits - low.nits) / (high.nits - low.nits)
        return max(lowestAutoLevel, Int(level.rounded()))
    }
    return 100
}

// Called twice a second. Skips tiny changes, and changes at most once a second.
func followScreen() {
    if !followsScreen || isFollowing || Date().timeIntervalSince(lastFollow) < 1 { return }
    guard let level = screenNits().map(autoLevel) else { return }
    if let brightness, abs(level - brightness) < 3 { return }
    isFollowing = true
    lastFollow = Date()
    setBrightness(level) { _ in isFollowing = false }
}

func drawBrightness(_ brightness: Int?) -> String {
    drawImage(width: 144, height: 144) {
        NSColor(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 144, height: 144).fill()

        let level = CGFloat(brightness ?? 0) / 100
        let color = NSColor(white: 0.35 + 0.65 * level, alpha: 1)
        let sunY: CGFloat = followsScreen ? 105 : 87
        let sun = NSImage(systemSymbolName: level <= 0.25 ? "sun.min.fill" : "sun.max.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: (36 + 18 * level) * (followsScreen ? 0.75 : 1), weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color])))
        if let sun {
            let origin = NSPoint(x: 72 - sun.size.width / 2, y: sunY - sun.size.height / 2)
            sun.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
        }
        let percent = brightness.map { "\($0)%" } ?? "-"
        if followsScreen {
            drawCentered("AUTO", x: 72, y: 56, size: 28, weight: .bold, color: .white)
            drawCentered(percent, x: 72, y: 23, size: 22, weight: .semibold, color: NSColor(white: 0.62, alpha: 1))
        } else {
            drawCentered(percent, x: 72, y: 22, size: 28, weight: .bold, color: color)
        }
    }
}
