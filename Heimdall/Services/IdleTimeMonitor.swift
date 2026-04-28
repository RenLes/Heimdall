// IdleTimeMonitor.swift
// Heimdall — IOKit HID idle detection for macOS
// Monitors system idle state to inform archival timing decisions.
// Uses IOKit HIDIdleTime + IODisplayWrangler to detect when the user
// steps away. 2-minute idle threshold, 30-second polling interval.

import Foundation
import IOKit

// MARK: - IdleTimeMonitor

actor IdleTimeMonitor {
    // MARK: Configuration

    /// Seconds of inactivity before the system is considered idle.
    private let idleThreshold: TimeInterval = 120  // 2 minutes

    /// How often we poll IOKit for the current idle time.
    private let pollInterval: TimeInterval = 30    // 30 seconds

    // MARK: State

    private var isMonitoring = false
    private var isCurrentlyIdle = false
    private var pollTask: Task<Void, Never>?

    // MARK: Callbacks

    /// Called on the first poll where idle time exceeds `idleThreshold`.
    var onIdleStart: (@Sendable () async -> Void)?

    /// Called on the first poll where idle time drops below `idleThreshold`
    /// after being idle.
    var onIdleEnd: (@Sendable () async -> Void)?

    // MARK: - Lifecycle

    /// Begin polling IOKit for idle time.
    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true
        isCurrentlyIdle = false

        pollTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.pollIdleState()
                try? await Task.sleep(for: .seconds(await self.pollInterval))
            }
        }

        print("[Heimdall:IdleTimeMonitor] Monitoring started (threshold: \(idleThreshold)s, poll: \(pollInterval)s)")
    }

    /// Stop polling.
    func stopMonitoring() {
        pollTask?.cancel()
        pollTask = nil
        isMonitoring = false
        isCurrentlyIdle = false
        print("[Heimdall:IdleTimeMonitor] Monitoring stopped")
    }

    // MARK: - Queries

    /// Current system idle time in seconds, or `nil` if IOKit fails.
    var currentIdleTime: TimeInterval? {
        Self.systemIdleTime()
    }

    /// Whether the display is currently asleep (IODisplayWrangler).
    var isDisplayAsleep: Bool {
        Self.displayIsAsleep()
    }

    /// Whether the monitor currently considers the machine idle.
    var isIdle: Bool { isCurrentlyIdle }

    // MARK: - Private: Polling

    private func pollIdleState() async {
        let idle = Self.systemIdleTime() ?? 0
        let displayOff = Self.displayIsAsleep()

        let shouldBeIdle = idle >= idleThreshold || displayOff

        if shouldBeIdle && !isCurrentlyIdle {
            isCurrentlyIdle = true
            print("[Heimdall:IdleTimeMonitor] System became idle (idle: \(Int(idle))s, display asleep: \(displayOff))")
            await onIdleStart?()
        } else if !shouldBeIdle && isCurrentlyIdle {
            isCurrentlyIdle = false
            print("[Heimdall:IdleTimeMonitor] System became active (idle: \(Int(idle))s)")
            await onIdleEnd?()
        }
    }

    // MARK: - IOKit: HIDIdleTime

    /// Reads the HID idle time from IOKit's IOHIDSystem.
    /// Returns seconds of inactivity, or `nil` on failure.
    private static func systemIdleTime() -> TimeInterval? {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOHIDSystem"),
            &iterator
        )
        guard result == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }

        var unmanagedProperties: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(
            entry, &unmanagedProperties, kCFAllocatorDefault, 0
        )
        guard kr == KERN_SUCCESS,
              let dict = unmanagedProperties?.takeRetainedValue() as? [String: Any],
              let idleNano = dict["HIDIdleTime"] as? Int64
        else { return nil }

        return TimeInterval(idleNano) / 1_000_000_000.0
    }

    // MARK: - IOKit: Display Sleep Detection

    /// Checks IODisplayWrangler's "IOPowerManagement" dictionary.
    /// DevicePowerState == 0 means the display is asleep.
    private static func displayIsAsleep() -> Bool {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IODisplayWrangler"),
            &iterator
        )
        guard result == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }

        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { return false }
        defer { IOObjectRelease(entry) }

        guard let props = IORegistryEntryCreateCFProperty(
            entry,
            "IOPowerManagement" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? [String: Any] else {
            return false
        }

        if let state = props["DevicePowerState"] as? Int {
            return state == 0
        }
        return false
    }
}
