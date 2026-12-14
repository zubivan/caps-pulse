import CoreGraphics
import Foundation
import IOKit
import IOKit.hid

// MARK: - Caps Lock LED access via IOKit HID

struct LEDTarget {
    let device: IOHIDDevice
    let element: IOHIDElement
}

func hex(_ code: IOReturn) -> String {
    "0x" + String(UInt32(bitPattern: code), radix: 16)
}

func explain(_ code: IOReturn) -> String {
    switch code {
    case kIOReturnNotPermitted:
        return "not permitted (Input Monitoring)"
    case kIOReturnExclusiveAccess:
        return "held exclusively by another process"
    case kIOReturnNotPrivileged:
        return "not privileged"
    default:
        return "error"
    }
}

struct KeyboardReport {
    let name: String
    let openResult: IOReturn
    let ledCount: Int
}

enum CapsLEDError: Error, CustomStringConvertible {
    case noKeyboards
    case noUsableLEDs([KeyboardReport])

    var description: String {
        switch self {
        case .noKeyboards:
            return "No keyboards found."
        case .noUsableLEDs(let reports):
            var lines = ["No keyboard with a Caps Lock LED could be opened:"]
            for r in reports {
                let status = r.openResult == kIOReturnSuccess
                    ? "opened, \(r.ledCount) Caps Lock LED element(s)"
                    : "open failed \(hex(r.openResult)) – \(explain(r.openResult))"
                lines.append("  • \(r.name): \(status)")
            }
            if reports.contains(where: { $0.openResult == kIOReturnNotPermitted }) {
                lines.append("")
                lines.append(accessHint())
            }
            return lines.joined(separator: "\n")
        }
    }
}

func accessStatus() -> String {
    switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
    case kIOHIDAccessTypeGranted: return "granted"
    case kIOHIDAccessTypeDenied: return "denied"
    default: return "unknown (never asked)"
    }
}

func accessHint() -> String {
    """
    Input Monitoring status for this process: \(accessStatus())
    macOS checks the app that launched the binary, not the binary itself.
    Add your terminal app (Terminal, iTerm, Ghostty, …) under
    System Settings → Privacy & Security → Input Monitoring, then fully quit
    and reopen the terminal. Run `capspulse --request-access` to trigger the prompt.
    """
}

final class CapsLED {
    private let manager: IOHIDManager
    private var opened: [IOHIDDevice] = []
    let targets: [LEDTarget]
    let reports: [KeyboardReport]

    init() throws {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        let keyboardMatch: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(manager, keyboardMatch as CFDictionary)

        // Don't open the manager as a whole: that fails if *any* keyboard refuses
        // (e.g. one held exclusively). Open each device on its own instead.
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !devices.isEmpty else {
            throw CapsLEDError.noKeyboards
        }

        let ledMatch: [String: Any] = [
            kIOHIDElementUsagePageKey: kHIDPage_LEDs,
            kIOHIDElementUsageKey: kHIDUsage_LED_CapsLock,
        ]

        var found: [LEDTarget] = []
        var reports: [KeyboardReport] = []
        for device in devices {
            let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown keyboard"
            let elements = IOHIDDeviceCopyMatchingElements(
                device, ledMatch as CFDictionary, IOOptionBits(kIOHIDOptionsTypeNone)
            ) as? [IOHIDElement] ?? []

            let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            reports.append(KeyboardReport(name: name, openResult: result, ledCount: elements.count))
            guard result == kIOReturnSuccess else { continue }
            opened.append(device)
            for element in elements {
                found.append(LEDTarget(device: device, element: element))
            }
        }
        self.reports = reports
        self.targets = found
        guard !found.isEmpty else { throw CapsLEDError.noUsableLEDs(reports) }
    }

    func set(_ on: Bool) {
        for t in targets {
            let value = IOHIDValueCreateWithIntegerValue(
                kCFAllocatorDefault, t.element, mach_absolute_time(), on ? 1 : 0
            )
            IOHIDDeviceSetValue(t.device, t.element, value)
        }
    }

    /// Put the LED back to match the real Caps Lock state.
    func restore() {
        set(Self.capsLockIsOn())
    }

    static func capsLockIsOn() -> Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
    }

    deinit {
        for d in opened { IOHIDDeviceClose(d, IOOptionBits(kIOHIDOptionsTypeNone)) }
    }
}

// MARK: - CLI

func usage() -> Never {
    print("""
    Usage: capspulse [--times N] [--interval MS] [--list]

    Blinks the Caps Lock LED N times, then restores it to the real Caps Lock state.
    Does not toggle Caps Lock itself.

      --times N       number of blinks (default 5)
      --interval MS   on/off duration in milliseconds (default 250)
      --list          list keyboards, whether they could be opened, and exit
      --request-access  ask macOS for Input Monitoring access
    """)
    exit(0)
}

var times = 5
var intervalMs = 250
var listOnly = false

var args = CommandLine.arguments.dropFirst().makeIterator()
while let arg = args.next() {
    switch arg {
    case "--times", "-n":
        guard let v = args.next().flatMap(Int.init), v > 0 else { usage() }
        times = v
    case "--interval", "-i":
        guard let v = args.next().flatMap(Int.init), v > 0 else { usage() }
        intervalMs = v
    case "--list":
        listOnly = true
    case "--request-access":
        let granted = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        print("Input Monitoring: \(granted ? "granted" : "not granted – check System Settings, then restart your terminal")")
        exit(granted ? 0 : 1)
    case "--help", "-h":
        usage()
    default:
        FileHandle.standardError.write("Unknown argument: \(arg)\n".data(using: .utf8)!)
        usage()
    }
}

let led: CapsLED
do {
    led = try CapsLED()
} catch {
    FileHandle.standardError.write("capspulse: \(error)\n".data(using: .utf8)!)
    exit(1)
}

if listOnly {
    print("Input Monitoring: \(accessStatus())")
    for r in led.reports {
        let status = r.openResult == kIOReturnSuccess
            ? "\(r.ledCount) Caps Lock LED element(s)"
            : "open failed \(hex(r.openResult)) – \(explain(r.openResult))"
        print("• \(r.name): \(status)")
    }
    exit(0)
}

// Restore the LED if interrupted with Ctrl-C.
signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler {
    led.restore()
    exit(130)
}
sigint.resume()

DispatchQueue.global().async {
    let delay = UInt32(intervalMs * 1000)
    for _ in 0..<times {
        led.set(true)
        usleep(delay)
        led.set(false)
        usleep(delay)
    }
    led.restore()
    exit(0)
}

dispatchMain()
