// AppDelegate.swift
// Heimdall — Service orchestrator and menu bar host

import AppKit
import SwiftUI
import Combine

@available(macOS 26.0, *)
final class AppDelegate: NSObject, NSApplicationDelegate {

    // MARK: – Shared State
    let preferences = UserPreferences.shared
    let store = LearningStore.shared

    // MARK: – Services
    private var usageTracker: UsageTracker!
    private var idleMonitor: IdleTimeMonitor!
    private var learningEngine: LearningEngine!
    private var groupingEngine: SmartGroupingEngine!
    private var predictivePull: PredictivePullService!
    private var archiver: ArchiveService!
    private var notifier: ConversationalNotifier!
    private var cloudSync: CloudSyncManager!

    // MARK: – UI
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!

    // MARK: – Orchestration
    private var scanTimer: Timer?
    private var weeklySummaryTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    // MARK: – Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupServices()
        setupMenuBar()
        setupNotificationObservers()
        startOrchestration()

        // Show onboarding if first launch
        if !preferences.onboardingCompleted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if let url = URL(string: "heimdall://onboarding") {
                    NSWorkspace.shared.open(url)
                }
            }
        }

        print("[Heimdall] The Bifrost gate opens — watching all realms.")
    }

    func applicationWillTerminate(_ notification: Notification) {
        Task { await usageTracker.stopTracking() }
        Task { await idleMonitor.stopMonitoring() }
        scanTimer?.invalidate()
        weeklySummaryTimer?.invalidate()
    }

    // MARK: – Service Setup

    private func setupServices() {
        notifier = ConversationalNotifier.shared
        notifier.requestAuthorization()

        usageTracker = UsageTracker()
        idleMonitor = IdleTimeMonitor()
        learningEngine = LearningEngine()
        groupingEngine = SmartGroupingEngine()
        predictivePull = PredictivePullService()
        archiver = ArchiveService()

        cloudSync = CloudSyncManager.shared
    }

    // MARK: – Menu Bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "eye.trianglebadge.exclamationmark",
                                   accessibilityDescription: "Heimdall")
            button.action = #selector(togglePopover)
            button.target = self
        }

        popover = NSPopover()
        popover.contentSize = NSSize(width: 320, height: 440)
        popover.behavior = .transient

        let view = MenuBarView()
            .environmentObject(preferences)
        popover.contentViewController = NSHostingController(rootView: view)
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: – Orchestration

    private func startOrchestration() {
        // Start tracking watched folders
        let paths = preferences.watchedFolders
        if !paths.isEmpty {
            Task { await usageTracker.startTracking(paths: paths) }
        }

        Task {
            await idleMonitor.onIdleStart = { [weak self] in
                await self?.performIdleLearning()
            }
            await idleMonitor.startMonitoring()
        }

        // Periodic scan every 4 hours
        scanTimer = Timer.scheduledTimer(withTimeInterval: 4 * 3600, repeats: true) { [weak self] _ in
            Task { await self?.performScanAndSuggest() }
        }

        // Initial scan after 30 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            Task { await self?.performScanAndSuggest() }
        }

        // Weekly summary checks every 12 hours
        weeklySummaryTimer = Timer.scheduledTimer(withTimeInterval: 12 * 3600, repeats: true) { [weak self] _ in
            Task { await self?.checkWeeklySummary() }
        }

        // React to watched folders changes
        preferences.$watchedFolders
            .dropFirst()
            .sink { [weak self] newFolders in
                Task {
                    await self?.usageTracker.stopTracking()
                    if !newFolders.isEmpty {
                        await self?.usageTracker.startTracking(paths: newFolders)
                    }
                }
            }
            .store(in: &cancellables)
    }

    // MARK: – Idle-Time Learning

    private func performIdleLearning() async {
        guard preferences.isEnabled && preferences.enableIdleLearning else { return }

        print("[Heimdall] Realm quiet — Heimdall begins watching the patterns...")

        let snapshots = await usageTracker.collectFileSnapshots()
        guard !snapshots.isEmpty else { return }

        await learningEngine.analyzeDaily(snapshots: snapshots)

        if preferences.enableSmartGrouping {
            let clusters = await groupingEngine.clusterFiles(snapshots)
            for cluster in clusters {
                let message = await learningEngine.generateClusterMessage(for: cluster)
                notifier.suggestClusterArchive(
                    clusterName: cluster.name,
                    fileCount: cluster.fileCount,
                    totalSize: String(format: "%.1f MB", cluster.totalSizeMB)
                )
                _ = message // Message logged for now; v2 will use deliverSmartSuggestion
            }
        }

        if preferences.enablePredictivePull {
            let _ = await predictivePull.generateSuggestions()
        }

        print("[Heimdall] Vigil complete — knowledge deepened.")
    }

    // MARK: – Active Scan & Suggest

    private func performScanAndSuggest() async {
        guard preferences.isEnabled else { return }

        let snapshots = await usageTracker.collectFileSnapshots()
        let threshold = preferences.inactivityThresholdDays

        let staleFiles = snapshots.filter { $0.daysSinceLastAccess >= threshold }

        for snapshot in staleFiles {
            let pattern = await learningEngine.evaluate(file: snapshot)

            switch preferences.archiveMode {
            case .automatic:
                guard pattern.importanceScore < 0.3 else {
                    fallthrough
                }
                do {
                    let result = try await archiver.archiveFile(at: snapshot.url)
                    notifier.confirmArchive(
                        fileName: snapshot.fileName,
                        itemPath: result.archivePath
                    )
                } catch {
                    print("[Heimdall] Archive failed: \(error)")
                }

            case .askFirst:
                let message = await learningEngine.generateSuggestionMessage(for: pattern)
                notifier.deliverSmartSuggestion(
                    message: message,
                    itemPath: snapshot.path
                )

            case .manual:
                break
            }
        }
    }

    // MARK: – Weekly Summary

    private func checkWeeklySummary() async {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: Date())
        let hour = calendar.component(.hour, from: Date())

        guard weekday == 1, (9...11).contains(hour) else { return }

        let stats = await store.latestWeeklyStats()
        let archivedCount = stats?.totalFilesAccessed ?? 0
        let savedSpace = ByteCountFormatter.string(
            fromByteCount: stats?.totalBytesDownloaded ?? 0,
            countStyle: .file
        )
        let topCategory = stats?.topExtensions.first ?? "None"

        notifier.deliverWeeklyDigest(
            archivedCount: archivedCount,
            savedSpace: savedSpace,
            topCategory: topCategory
        )
    }

    // MARK: – Notification Observers

    private func setupNotificationObservers() {
        NotificationCenter.default.addObserver(
            forName: .heimdallArchiveRequested, object: nil, queue: .main
        ) { [weak self] notification in
            guard let path = notification.userInfo?["itemPath"] as? String else { return }
            let url = URL(fileURLWithPath: path)
            Task { try? await self?.archiver.archiveFile(at: url) }
        }

        NotificationCenter.default.addObserver(
            forName: .heimdallUndoRequested, object: nil, queue: .main
        ) { [weak self] notification in
            guard let path = notification.userInfo?["itemPath"] as? String,
                  let archivePath = notification.userInfo?["archivePath"] as? String
            else { return }
            Task { try? await self?.archiver.restoreFile(originalPath: path, archivePath: archivePath) }
        }

        NotificationCenter.default.addObserver(
            forName: .heimdallScanNow, object: nil, queue: .main
        ) { [weak self] _ in
            Task { await self?.performScanAndSuggest() }
        }
    }
}
