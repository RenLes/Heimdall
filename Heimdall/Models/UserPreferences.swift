// UserPreferences.swift
// Heimdall — Local user preferences (UserDefaults-backed, v1 local-only)

import Foundation

final class UserPreferences: ObservableObject {
    static let shared = UserPreferences()

    private let store: UserDefaults

    private init() {
        self.store = UserDefaults(suiteName: "com.heimdall.app") ?? .standard
        self.watchedFolders = store.array(forKey: Key.watchedFolders.rawValue) as? [String] ?? []
    }

    // MARK: - Archive Mode

    enum ArchiveMode: String {
        case automatic, askFirst, manual
    }

    // MARK: - Keys

    private enum Key: String {
        case isEnabled = "hm_is_enabled"
        case autoArchiveEnabled = "hm_auto_archive_enabled"
        case archiveThresholdDays = "hm_archive_threshold_days"
        case archiveMode = "hm_archive_mode"
        case pullScheduleInterval = "hm_pull_schedule_interval"
        case offlinePinPaths = "hm_offline_pin_paths"
        case watchedFolders = "hm_watched_folders"
        case maxCacheSizeMB = "hm_max_cache_size_mb"
        case smartSuggestionsEnabled = "hm_smart_suggestions_enabled"
        case clusteringEnabled = "hm_clustering_enabled"
        case notificationsEnabled = "hm_notifications_enabled"
        case enableIdleLearning = "hm_enable_idle_learning"
        case enablePredictivePull = "hm_enable_predictive_pull"
        case onboardingCompleted = "hm_onboarding_completed"
    }

    // MARK: - Accessors

    var autoArchiveEnabled: Bool {
        get { store.bool(forKey: Key.autoArchiveEnabled.rawValue) }
        set { store.set(newValue, forKey: Key.autoArchiveEnabled.rawValue); objectWillChange.send() }
    }

    var archiveThresholdDays: Int {
        get {
            let val = store.integer(forKey: Key.archiveThresholdDays.rawValue)
            return val == 0 ? 30 : val
        }
        set { store.set(newValue, forKey: Key.archiveThresholdDays.rawValue); objectWillChange.send() }
    }

    var pullScheduleInterval: TimeInterval {
        get {
            let val = store.double(forKey: Key.pullScheduleInterval.rawValue)
            return val == 0 ? 3600 : val
        }
        set { store.set(newValue, forKey: Key.pullScheduleInterval.rawValue); objectWillChange.send() }
    }

    var offlinePinPaths: [String] {
        get { store.array(forKey: Key.offlinePinPaths.rawValue) as? [String] ?? [] }
        set { store.set(newValue, forKey: Key.offlinePinPaths.rawValue); objectWillChange.send() }
    }

    var maxCacheSizeMB: Int {
        get {
            let val = store.integer(forKey: Key.maxCacheSizeMB.rawValue)
            return val == 0 ? 500 : val
        }
        set { store.set(newValue, forKey: Key.maxCacheSizeMB.rawValue); objectWillChange.send() }
    }

    var smartSuggestionsEnabled: Bool {
        get {
            guard store.object(forKey: Key.smartSuggestionsEnabled.rawValue) != nil else { return true }
            return store.bool(forKey: Key.smartSuggestionsEnabled.rawValue)
        }
        set { store.set(newValue, forKey: Key.smartSuggestionsEnabled.rawValue); objectWillChange.send() }
    }

    var clusteringEnabled: Bool {
        get {
            guard store.object(forKey: Key.clusteringEnabled.rawValue) != nil else { return true }
            return store.bool(forKey: Key.clusteringEnabled.rawValue)
        }
        set { store.set(newValue, forKey: Key.clusteringEnabled.rawValue); objectWillChange.send() }
    }

    var notificationsEnabled: Bool {
        get {
            guard store.object(forKey: Key.notificationsEnabled.rawValue) != nil else { return true }
            return store.bool(forKey: Key.notificationsEnabled.rawValue)
        }
        set { store.set(newValue, forKey: Key.notificationsEnabled.rawValue); objectWillChange.send() }
    }

    var onboardingCompleted: Bool {
        get { store.bool(forKey: Key.onboardingCompleted.rawValue) }
        set { store.set(newValue, forKey: Key.onboardingCompleted.rawValue); objectWillChange.send() }
    }

    var isEnabled: Bool {
        get {
            guard store.object(forKey: Key.isEnabled.rawValue) != nil else { return true }
            return store.bool(forKey: Key.isEnabled.rawValue)
        }
        set { store.set(newValue, forKey: Key.isEnabled.rawValue); objectWillChange.send() }
    }

    var archiveMode: ArchiveMode {
        get {
            guard let raw = store.string(forKey: Key.archiveMode.rawValue),
                  let mode = ArchiveMode(rawValue: raw) else { return .askFirst }
            return mode
        }
        set { store.set(newValue.rawValue, forKey: Key.archiveMode.rawValue); objectWillChange.send() }
    }

    @Published var watchedFolders: [String] = [] {
        didSet {
            store.set(watchedFolders, forKey: Key.watchedFolders.rawValue)
        }
    }

    var enableIdleLearning: Bool {
        get {
            guard store.object(forKey: Key.enableIdleLearning.rawValue) != nil else { return true }
            return store.bool(forKey: Key.enableIdleLearning.rawValue)
        }
        set { store.set(newValue, forKey: Key.enableIdleLearning.rawValue); objectWillChange.send() }
    }

    var enableSmartGrouping: Bool {
        get { clusteringEnabled }
        set { clusteringEnabled = newValue }
    }

    var enablePredictivePull: Bool {
        get {
            guard store.object(forKey: Key.enablePredictivePull.rawValue) != nil else { return true }
            return store.bool(forKey: Key.enablePredictivePull.rawValue)
        }
        set { store.set(newValue, forKey: Key.enablePredictivePull.rawValue); objectWillChange.send() }
    }

    var inactivityThresholdDays: Int {
        get { archiveThresholdDays }
        set { archiveThresholdDays = newValue }
    }

    // MARK: - Pin Management

    func pinPath(_ path: String) {
        var paths = offlinePinPaths
        guard !paths.contains(path) else { return }
        paths.append(path)
        offlinePinPaths = paths
    }

    func unpinPath(_ path: String) {
        offlinePinPaths = offlinePinPaths.filter { $0 != path }
    }

    func isPathPinned(_ path: String) -> Bool {
        offlinePinPaths.contains(path)
    }

    // MARK: - Reset

    func resetToDefaults() {
        autoArchiveEnabled = false
        archiveThresholdDays = 30
        pullScheduleInterval = 3600
        offlinePinPaths = []
        maxCacheSizeMB = 500
        smartSuggestionsEnabled = true
        clusteringEnabled = true
        notificationsEnabled = true
        onboardingCompleted = false
    }
}
