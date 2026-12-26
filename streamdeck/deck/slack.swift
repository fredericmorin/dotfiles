import AppKit

let slackAction = "in.fmor.deck.slack"
let slackApp = URL(fileURLWithPath: "/Applications/Slack.app")

// Slack only shares its Dock badge: a number for direct messages, mentions and keywords
// together, or a dot when there is only other unread activity.
struct SlackBadge: Equatable {
    var mentions: Int
    var hasUnread: Bool
}

var slackBadge: SlackBadge? // nil when Slack is closed
var isReadingSlack = false

func parseSlackBadge(_ output: String) -> SlackBadge? {
    if output.isEmpty { return nil }
    // The line is missing, or says kCFNULL, when there is no badge.
    guard let start = output.range(of: "\"StatusLabel\"={ \"label\"=\"") else {
        return SlackBadge(mentions: 0, hasUnread: false)
    }
    let label = output[start.upperBound...].prefix { $0 != "\"" }
    // "99+" counts as 99.
    return SlackBadge(mentions: Int(label.prefix { $0.isNumber }) ?? 0, hasUnread: !label.isEmpty)
}

func refreshSlack() {
    if isReadingSlack || !visibleKeys.values.contains(slackAction) { return }
    isReadingSlack = true
    DispatchQueue.global().async {
        // "-only StatusLabel" leaves the badge out on macOS 27.
        let output = runTool("/usr/bin/lsappinfo", ["info", "-long", "com.tinyspeck.slackmacgap"])
        let badge = output.flatMap(parseSlackBadge)
        DispatchQueue.main.async {
            isReadingSlack = false
            if badge == slackBadge { return }
            slackBadge = badge
            redraw(slackAction)
        }
    }
}

func drawSlack(_ badge: SlackBadge?) -> String {
    drawImage(width: 144, height: 144) {
        drawAppIcon(slackApp.path, in: NSRect(x: 0, y: 0, width: 144, height: 144))
        guard let badge, badge.hasUnread else { return }
        NSColor(white: 0.05, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 144, height: 46).fill()

        // The bubble means something is unread, and the red number is what is meant for you.
        let bubble = NSImage(systemSymbolName: "bubble.left.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 25, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white])))
        if let bubble {
            let x: CGFloat = badge.mentions > 0 ? 38 : 72
            let origin = NSPoint(x: x - bubble.size.width / 2, y: 23 - bubble.size.height / 2)
            bubble.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
        }
        if badge.mentions > 0 {
            drawCentered("@\(badge.mentions)", x: 95, y: 23, size: 29, weight: .heavy, color: .systemRed)
        }
    }
}
