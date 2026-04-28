// UsageTracker.swift
// Heimdall — FSEvents-based file usage tracking
// Watches configured folders via FSEvents, debounces rapid events,
// and records UsageEvents to the LearningStore for pattern analysis.
// Uses a C callback bridged through a CallbackBox pattern.

import Foundation
import CoreServices

// MARK: - UsageTracker

actor UsageTracker {
    // MARK: Configuration

    /// Minimum interval between recorded events for the same file path.
    private let debounceInterval: TimeInterval = 10.0  // 10 seconds

    // MARK: State

    private var watchedPaths: [String] = []
    private var eventStream: FSEventStreamRef?
    private var lastEventTimes: [String: Date] = [:]
    private var isTracking = false

    /// Accumulated events to be flushed to the LearningStore.
    private var pendingEvents: [UsageEvent] = []

    /// External handler called when new events are recorded.
    var onEventsRecorded: (@Sendable ([UsageEvent]) async -> Void)?

    // MARK: - Lifecycle

    /// Start watching the given directory paths for file system events.
    func startTracking(paths: [String]) {
        guard !isTracking else {
            print("[Heimdall:UsageTracker] Already tracking. Call stopTracking() first.")
            return
        }

        watchedPaths = paths

        let validPaths = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !validPaths.isEmpty else {
            print("[Heimdall:UsageTracker] No valid paths to watch.")
            return
        }

        let callbackBox = CallbackBox(tracker: self)
        let boxPointer = Unmanaged.passRetained(callbackBox).toOpaque()

        var context = FSEventStreamContext(
            version: 0,
            info: boxPointer,
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let pathsToWatch = validPaths as CFArray
        let flags: FSEventStreamCreateFlags =
            UInt32(kFSEventStreamCreateFlagFileEvents) |
            UInt32(kFSEventStreamCreateFlagUseCFTypes) |
            UInt32(kFSEventStreamCreateFlagNoDefer)

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            fsEventsCallback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0,   // latency: 1 second batch window
            flags
        ) else {
            print("[Heimdall:UsageTracker] Failed to create FSEventStream.")
            Unmanaged<CallbackBox>.fromOpaque(boxPointer).release()
            return
        }

        eventStream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "com.heimdall.fsevents", qos: .utility))
        FSEventStreamStart(stream)
        isTracking = true

        print("[Heimdall:UsageTracker] Tracking started for \(validPaths.count) path(s)")
    }

    /// Stop watching and tear down the FSEventStream.
    func stopTracking() {
        guard isTracking, let stream = eventStream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        eventStream = nil
        isTracking = false
        print("[Heimdall:UsageTracker] Tracking stopped")
    }

    // MARK: - Event Handling

    /// Called from the C callback via CallbackBox. Debounces and records events.
    func handleFSEvent(paths: [String], flags: [FSEventStreamEventFlags]) async {
        let now = Date()
        var newEvents: [UsageEvent] = []

        for (index, path) in paths.enumerated() {
            // Skip directories and system files
            let url = URL(fileURLWithPath: path)
            guard !path.hasSuffix("/"),
                  !url.lastPathComponent.hasPrefix(".")
            else { continue }

            // Debounce: skip if we recorded this path within the debounce window
            if let lastTime = lastEventTimes[path],
               now.timeIntervalSince(lastTime) < debounceInterval {
                continue
            }

            let eventFlags = flags[index]
            let eventType = Self.classifyEvent(flags: eventFlags)

            let event = UsageEvent(url: url, eventType: eventType, timestamp: now)
            newEvents.append(event)
            lastEventTimes[path] = now
        }

        guard !newEvents.isEmpty else { return }

        pendingEvents.append(contentsOf: newEvents)
        print("[Heimdall:UsageTracker] Recorded \(newEvents.count) event(s) (\(pendingEvents.count) pending)")

        await onEventsRecorded?(newEvents)
    }

    /// Flush and return all pending events, clearing the buffer.
    func flushPendingEvents() -> [UsageEvent] {
        let events = pendingEvents
        pendingEvents = []
        return events
    }

    // MARK: - File Snapshots

    /// Scan all watched directories and return FileSnapshot for each regular file.
    func collectFileSnapshots() -> [FileSnapshot] {
        let fm = FileManager.default
        var snapshots: [FileSnapshot] = []

        for watchedPath in watchedPaths {
            let url = URL(fileURLWithPath: watchedPath)
            guard let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [
                    .fileSizeKey, .contentAccessDateKey,
                    .contentModificationDateKey, .creationDateKey,
                    .isRegularFileKey
                ],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                      values.isRegularFile == true
                else { continue }

                if let snapshot = try? FileSnapshot(url: fileURL) {
                    snapshots.append(snapshot)
                }
            }
        }

        print("[Heimdall:UsageTracker] Collected \(snapshots.count) file snapshot(s) from \(watchedPaths.count) path(s)")
        return snapshots
    }

    // MARK: - Event Classification

    private static func classifyEvent(flags: FSEventStreamEventFlags) -> UsageEvent.EventType {
        if flags & UInt32(kFSEventStreamEventFlagItemCreated) != 0 {
            return .created
        } else if flags & UInt32(kFSEventStreamEventFlagItemRenamed) != 0 {
            return .renamed
        } else if flags & UInt32(kFSEventStreamEventFlagItemModified) != 0 {
            return .modified
        } else {
            return .accessed
        }
    }
}

// MARK: - CallbackBox (C bridge)

/// Wraps the actor reference so we can pass it through the C callback's `void *` context.
/// Retained when the stream is created; released when the stream is torn down.
private final class CallbackBox: @unchecked Sendable {
    let tracker: UsageTracker
    init(tracker: UsageTracker) { self.tracker = tracker }
}

/// C-compatible FSEvents callback. Extracts paths/flags and forwards to the actor.
private func fsEventsCallback(
    _ streamRef: ConstFSEventStreamRef,
    _ clientCallBackInfo: UnsafeMutableRawPointer?,
    _ numEvents: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _ eventFlags: UnsafePointer<FSEventStreamEventFlags>,
    _ eventIds: UnsafePointer<FSEventStreamEventId>
) {
    guard let info = clientCallBackInfo else { return }
    let box = Unmanaged<CallbackBox>.fromOpaque(info).takeUnretainedValue()

    // eventPaths comes as CFArray of CFString when kFSEventStreamCreateFlagUseCFTypes is set
    guard let cfPaths = unsafeBitCast(eventPaths, to: CFArray?.self) else { return }
    let pathCount = CFArrayGetCount(cfPaths)

    var paths: [String] = []
    var flags: [FSEventStreamEventFlags] = []

    for i in 0..<min(pathCount, numEvents) {
        if let cfStr = CFArrayGetValueAtIndex(cfPaths, i) {
            let str = unsafeBitCast(cfStr, to: CFString.self) as String
            paths.append(str)
            flags.append(eventFlags[i])
        }
    }

    Task {
        await box.tracker.handleFSEvent(paths: paths, flags: flags)
    }
}
