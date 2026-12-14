import CoreGraphics
import Foundation
import IOKit
import IOKit.hid

// MARK: - Caps Lock LED access via IOKit HID

struct LEDTarget {
    let device: IOHIDDevice
    let element: IOHIDElement
}

enum CapsLEDError: Error, CustomStringConvertible {
    case openFailed(IOReturn)
    case noKeyboards
    case noLEDs

    var description: String {
        switch self {
        case .openFailed(let code):
            let hint = code == kIOReturnNotPermitted
                ? " Grant Input Monitoring to your terminal in System Settings → Privacy & Security, then retry."
                : ""
            return "Could not open HID manager (IOReturn 0x\(String(UInt32(bitPattern: code), radix: 16)))." + hint
        case .noKeyboards:
            return "No keyboards found."
        case .noLEDs:
            return "Found keyboards, but none expose a Caps Lock LED element."
        }
    }
}

final class CapsLED {
    private let manager: IOHIDManager
    let targets: [LEDTarget]

    init() throws {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        let keyboardMatch: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(manager, keyboardMatch as CFDictionary)

        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else { throw CapsLEDError.openFailed(result) }

        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !devices.isEmpty else {
            throw CapsLEDError.noKeyboards
        }

        let ledMatch: [String: Any] = [
            kIOHIDElementUsagePageKey: kHIDPage_LEDs,
            kIOHIDElementUsageKey: kHIDUsage_LED_CapsLock,
        ]

        var found: [LEDTarget] = []
        for device in devices {
            guard let elements = IOHIDDeviceCopyMatchingElements(
                device, ledMatch as CFDictionary, IOOptionBits(kIOHIDOptionsTypeNone)
            ) as? [IOHIDElement] else { continue }
            for element in elements {
                found.append(LEDTarget(device: device, element: element))
            }
        }
        guard !found.isEmpty else { throw CapsLEDError.noLEDs }
        targets = found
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
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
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
      --list          list keyboards with a Caps Lock LED and exit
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
    for t in led.targets {
        let name = IOHIDDeviceGetProperty(t.device, kIOHIDProductKey as CFString) as? String ?? "Unknown keyboard"
        print("• \(name)")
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
