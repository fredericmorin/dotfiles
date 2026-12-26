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

// What "lsappinfo info" reads, without starting a process. Undocumented, so check with that tool if it breaks.
typealias CreateASN = @convention(c) (CFAllocator?, pid_t) -> Unmanaged<CFTypeRef>?
typealias CopyAppInfo = @convention(c) (Int32, CFTypeRef, CFArray?) -> Unmanaged<CFDictionary>?
let createASN = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_LSASNCreateWithPid").map { unsafeBitCast($0, to: CreateASN.self) }
let copyAppInfo = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_LSCopyApplicationInformation").map { unsafeBitCast($0, to: CopyAppInfo.self) }

func readSlackBadge() -> SlackBadge? {
    let currentSession: Int32 = -2
    guard let slack = NSRunningApplication.runningApplications(withBundleIdentifier: "com.tinyspeck.slackmacgap").first,
          let asn = createASN?(nil, slack.processIdentifier)?.takeRetainedValue(),
          let info = copyAppInfo?(currentSession, asn, ["StatusLabel"] as CFArray)?.takeRetainedValue() as? [String: Any]
    else { return nil }
    // Missing or empty when there is no badge.
    let label = (info["StatusLabel"] as? [String: Any])?["label"] as? String ?? ""
    // "99+" counts as 99.
    return SlackBadge(mentions: Int(label.prefix { $0.isNumber }) ?? 0, hasUnread: !label.isEmpty)
}

func refreshSlack() {
    if !visibleKeys.values.contains(slackAction) { return }
    let badge = readSlackBadge()
    if badge == slackBadge { return }
    slackBadge = badge
    redraw(slackAction)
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
