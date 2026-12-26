import AppKit

let brightnessAction = "in.fmor.deck.brightness"
let brightnessLevels = [25, 50, 100]

var brightness: Int? // nil until the Stream Deck app has told us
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

func changeBrightness(from key: String) {
    serverQueue.async {
        var next: Int?
        if let device = readDevice() {
            let level = brightnessLevels.first { $0 > device.brightness } ?? brightnessLevels[0]
            if server.call("device_set_settings", ["device_id": device.id, "brightness": level]) != nil { next = level }
        }
        DispatchQueue.main.async {
            if let next {
                showBrightness(next)
            } else {
                send(["event": "showAlert", "context": key])
            }
        }
    }
}

func drawBrightness(_ brightness: Int?) -> String {
    drawImage(width: 144, height: 144) {
        NSColor(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 144, height: 144).fill()

        let level = CGFloat(brightness ?? 0) / 100
        let color = NSColor(white: 0.35 + 0.65 * level, alpha: 1)
        let sun = NSImage(systemSymbolName: level <= 0.25 ? "sun.min.fill" : "sun.max.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 36 + 18 * level, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color])))
        if let sun {
            let origin = NSPoint(x: 72 - sun.size.width / 2, y: 87 - sun.size.height / 2)
            sun.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
        }
        drawCentered(brightness.map { "\($0)%" } ?? "-", x: 72, y: 22, size: 28, weight: .bold, color: color)
    }
}
