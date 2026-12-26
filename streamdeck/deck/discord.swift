import AppKit
import Network

let discordAction = "in.fmor.deck.discord"
let discordApp = URL(fileURLWithPath: "/Applications/Discord.app")

// Keychain items. The first is created by hand, with the client ID as its account:
//   security add-generic-password -U -s streamdeck-discord -a CLIENT_ID -w
let discordKeychain = "streamdeck-discord"
let discordTokenKeychain = "streamdeck-discord-token"
let discordRedirect = "http://127.0.0.1" // must match the redirect in Discord's developer portal

struct DiscordRoom: Equatable {
    var name: String
    var people: Int
}

enum DiscordStatus: Equatable {
    case idle // closed, not set up, or not in a room
    case needsSignIn
    case inRoom(DiscordRoom)
}

func percentEncoded(_ values: [String: String]) -> Data {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    let pairs = values.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
    return Data(pairs.joined(separator: "&").utf8)
}

// Talks to the Discord app on this Mac: https://docs.discord.com/developers/topics/rpc
// Everything runs on the main queue, except the Keychain tool.
final class DiscordClient {
    private(set) var status = DiscordStatus.idle
    private var connection: NWConnection?
    private var received = Data()
    private var clientID: String?
    private var secret = ""
    private var refreshToken: String?
    private var accessToken: String?
    private var isLoading = false
    private var isAuthenticated = false

    // Called every 2 seconds while the key is visible.
    func update() {
        if clientID == nil {
            loadCredentials()
        } else if connection == nil {
            connect()
        } else if isAuthenticated {
            send(command: "GET_SELECTED_VOICE_CHANNEL", arguments: [:])
        }
    }

    func signIn() {
        guard let clientID, connection != nil else { return }
        // Opens an approval window in Discord. The narrower "rpc.voice.read" is refused with
        // invalid_scope; "rpc" works for the app's owner and its testers.
        send(command: "AUTHORIZE", arguments: ["client_id": clientID, "scopes": ["rpc"]])
    }

    private func show(_ newStatus: DiscordStatus) {
        if newStatus == status { return }
        status = newStatus
        redraw(discordAction)
    }

    // MARK: Credentials

    private func loadCredentials() {
        if isLoading { return }
        isLoading = true
        DispatchQueue.global().async {
            let security = "/usr/bin/security"
            let item = runTool(security, ["find-generic-password", "-s", discordKeychain]) ?? ""
            let id = item.components(separatedBy: "\"acct\"<blob>=\"").dropFirst().first?.prefix { $0 != "\"" }
            let secret = runTool(security, ["find-generic-password", "-s", discordKeychain, "-w"])
            let token = runTool(security, ["find-generic-password", "-s", discordTokenKeychain, "-w"])
            DispatchQueue.main.async {
                self.isLoading = false
                guard let id, !id.isEmpty, let secret else { return }
                self.clientID = String(id)
                self.secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
                self.refreshToken = token?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private func requestToken(_ values: [String: String]) {
        guard let clientID else { return }
        var request = URLRequest(url: URL(string: "https://discord.com/api/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = percentEncoded(values.merging(["client_id": clientID, "client_secret": secret]) { a, _ in a })
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let reply = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            DispatchQueue.main.async { self.receiveToken(reply, httpStatus: code) }
        }.resume()
    }

    private func receiveToken(_ reply: [String: Any]?, httpStatus: Int) {
        guard let access = reply?["access_token"] as? String, let refresh = reply?["refresh_token"] as? String else {
            log("Discord token request failed: HTTP \(httpStatus) \(reply?["error"] as? String ?? "")")
            if (400..<500).contains(httpStatus) && httpStatus != 429 {
                refreshToken = nil
                show(.needsSignIn)
            } else {
                disconnect() // Offline or a Discord problem: try again on the next update.
            }
            return
        }
        accessToken = access
        refreshToken = refresh
        let command = "add-generic-password -U -s \(discordTokenKeychain) -a \(clientID ?? "") -w \(refresh)\n"
        DispatchQueue.global().async {
            // Sent as input, because other programs can see the arguments of a running command.
            _ = runTool("/usr/bin/security", ["-i"], input: command)
        }
        authenticate()
    }

    private func authenticate() {
        if let accessToken {
            send(command: "AUTHENTICATE", arguments: ["access_token": accessToken])
        } else if let refreshToken {
            requestToken(["grant_type": "refresh_token", "refresh_token": refreshToken])
        } else {
            show(.needsSignIn)
        }
    }

    // MARK: Connection

    private func connect() {
        let folder = NSTemporaryDirectory()
        let path = (0..<10).map { "\(folder)discord-ipc-\($0)" }.first { FileManager.default.fileExists(atPath: $0) }
        guard let path else { return }
        let connection = NWConnection(to: .unix(path: path), using: .tcp)
        self.connection = connection
        received = Data()
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, self.connection === connection else { return }
            switch state {
            case .ready:
                self.send(opcode: 0, ["v": 1, "client_id": self.clientID ?? ""])
                self.receive(on: connection)
            case .waiting, .failed:
                self.disconnect()
            default:
                break
            }
        }
        connection.start(queue: .main)
    }

    private func disconnect() {
        connection?.cancel()
        connection = nil
        isAuthenticated = false
        if status != .needsSignIn { show(.idle) }
    }

    private func send(command: String, arguments: [String: Any]) {
        send(opcode: 1, ["cmd": command, "args": arguments, "nonce": UUID().uuidString])
    }

    // A frame is the opcode and the length as little-endian 32-bit numbers, then JSON.
    private func send(opcode: UInt32, _ message: [String: Any]) {
        let body = try! JSONSerialization.data(withJSONObject: message)
        var frame = Data()
        for number in [opcode, UInt32(body.count)] {
            withUnsafeBytes(of: number.littleEndian) { frame.append(contentsOf: $0) }
        }
        connection?.send(content: frame + body, completion: .contentProcessed { _ in })
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
            guard let self, self.connection === connection else { return }
            if let data { self.received.append(data) }
            self.readFrames()
            if isComplete || error != nil {
                self.disconnect()
            } else if self.connection === connection {
                self.receive(on: connection)
            }
        }
    }

    private func readFrames() {
        func number(at offset: Int) -> UInt32 {
            received.dropFirst(offset).prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) }
        }
        while received.count >= 8 {
            let opcode = number(at: 0), length = Int(number(at: 4))
            if received.count < 8 + length { return }
            let body = Data(received.dropFirst(8).prefix(length))
            received = Data(received.dropFirst(8 + length))
            let message = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            if opcode == 1 {
                handle(message)
            } else if opcode == 2 {
                log("Discord closed the connection: \(message["code"] ?? "") \(message["message"] ?? "")")
                clientID = nil // It may be wrong, so read it again in case it was corrected.
                return disconnect()
            } else if opcode == 3 {
                send(opcode: 4, message)
            }
        }
    }

    private func handle(_ message: [String: Any]) {
        let command = message["cmd"] as? String ?? ""
        let data = message["data"] as? [String: Any]
        if message["evt"] as? String == "ERROR" {
            log("Discord \(command) failed: \(data?["code"] ?? "") \(data?["message"] ?? "")")
            if command == "AUTHENTICATE" {
                accessToken = nil // Expired: get a new one with the refresh token.
                disconnect()
            }
            return
        }
        switch command {
        case "DISPATCH" where message["evt"] as? String == "READY":
            authenticate()
        case "AUTHORIZE":
            guard let code = data?["code"] as? String else { return }
            requestToken(["grant_type": "authorization_code", "code": code, "redirect_uri": discordRedirect])
        case "AUTHENTICATE":
            isAuthenticated = true
            show(.idle)
            update()
        case "GET_SELECTED_VOICE_CHANNEL":
            guard let data else { return show(.idle) } // not in a room
            let people = (data["voice_states"] as? [Any])?.count ?? 0
            show(.inRoom(DiscordRoom(name: data["name"] as? String ?? "", people: people)))
        default:
            break
        }
    }
}

func pressDiscord() {
    NSWorkspace.shared.open(discordApp)
    if discord.status == .needsSignIn { discord.signIn() }
}

func drawDiscord(_ status: DiscordStatus) -> String {
    drawImage(width: 144, height: 144) {
        drawAppIcon(discordApp.path, in: NSRect(x: 0, y: 0, width: 144, height: 144))
        if status == .idle { return }
        NSColor(white: 0.05, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 144, height: 60).fill()

        switch status {
        case .idle:
            break
        case .needsSignIn:
            drawCentered("Press to", x: 72, y: 42, size: 18, weight: .semibold, color: .white)
            drawCentered("sign in", x: 72, y: 19, size: 18, weight: .semibold, color: .white)
        case .inRoom(let room):
            drawCentered(room.name, x: 72, y: 43, size: 19, weight: .bold, color: .white)
            let green = NSColor(red: 0x23 / 255.0, green: 0xD1 / 255.0, blue: 0x60 / 255.0, alpha: 1)
            let person = NSImage(systemSymbolName: "person.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .bold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [green])))
            if let person {
                let origin = NSPoint(x: 56 - person.size.width / 2, y: 17 - person.size.height / 2)
                person.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
            }
            drawCentered("\(room.people)", x: 82, y: 17, size: 23, weight: .heavy, color: .white)
        }
    }
}
