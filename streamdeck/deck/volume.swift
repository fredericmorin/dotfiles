import AppKit
import AudioToolbox

let systemVolumeAction = "in.fmor.deck.system-volume"

struct OutputVolume: Equatable {
    var percent: Int
    var isMuted: Bool
}

// Nil when the current output has no volume in macOS, as with many monitors.
var outputVolume: OutputVolume?
var keepOutputVolumeUntil = Date.distantPast

func defaultOutput() -> AudioObjectID {
    readUInt32s(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice).first ?? 0
}

func outputAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
    )
}

func readOutputVolume() -> OutputVolume? {
    let device = defaultOutput()
    var address = outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    var volume: Float32 = 0
    var size = UInt32(MemoryLayout<Float32>.size)
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr else { return nil }
    let muted = readUInt32s(device, kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput).first == 1
    return OutputVolume(percent: Int((volume * 100).rounded()), isMuted: muted)
}

func setOutputMuted(_ muted: Bool) {
    var address = outputAddress(kAudioDevicePropertyMute)
    var value: UInt32 = muted ? 1 : 0
    AudioObjectSetPropertyData(defaultOutput(), &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
}

func setOutputVolume(_ percent: Int) {
    guard var volume = outputVolume else { return }
    volume.percent = min(max(percent, 0), 100)
    if volume.isMuted {
        volume.isMuted = false
        setOutputMuted(false)
    }
    var address = outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    var value = Float32(volume.percent) / 100
    AudioObjectSetPropertyData(defaultOutput(), &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    // Devices round to their own steps. Keep our number while turning, or small turns could get stuck.
    keepOutputVolumeUntil = Date().addingTimeInterval(1)
    showOutputVolume(volume)
}

func toggleOutputMute() {
    guard var volume = outputVolume else { return }
    volume.isMuted.toggle()
    setOutputMuted(volume.isMuted)
    showOutputVolume(volume)
}

func refreshOutputVolume() {
    if Date() < keepOutputVolumeUntil { return }
    showOutputVolume(readOutputVolume())
}

func showOutputVolume(_ volume: OutputVolume?) {
    if volume == outputVolume { return }
    outputVolume = volume
    for (key, action) in visibleKeys where action == systemVolumeAction {
        showState(on: key, action: action)
    }
}

// MARK: - Drawing

// The content of a volume dial, for both the system and Spotify.
func drawVolume(label: String, percent: Int, isMuted: Bool, color: NSColor) {
    drawLine(label, y: 78, size: 15, weight: .bold, color: dialGrey)
    if isMuted {
        drawLine("muted", y: 78, size: 15, weight: .semibold, color: .systemYellow, alignment: .right)
    }
    drawLine("\(percent)%", y: 48, size: 40, weight: .heavy, color: isMuted ? dialGrey : .white)
    drawProgress(x: 14, y: 11, width: 172, height: 9, fraction: CGFloat(percent) / 100, color: isMuted ? dialGrey : color)
}

func drawOutputVolume(_ volume: OutputVolume?) -> String {
    drawImage(width: 200, height: 100) {
        NSColor(white: 0.05, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 200, height: 100).fill()
        if let volume {
            drawVolume(label: "SYSTEM", percent: volume.percent, isMuted: volume.isMuted, color: .systemBlue)
        } else {
            drawMessage("System", "volume set on device")
        }
    }
}
