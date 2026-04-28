// LearningStore.swift
// Heimdall — Actor-based persistent JSON store for learning data

import Foundation

actor LearningStore {
    static let shared = LearningStore()

    private let storageURL: URL
    private var pullEvents: [PullEvent] = []
    private var weeklyStats: [WeeklyStats] = []
    private var feedbackEntries: [UserFeedbackEntry] = []

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        storageURL = appSupport.appendingPathComponent("Heimdall", isDirectory: true)
        try? FileManager.default.createDirectory(at: storageURL, withIntermediateDirectories: true)
        loadAll()
    }

    // MARK: - Keys

    private enum StoreKey: String {
        case pullEvents = "hm_pull_events"
        case weeklyStats = "hm_weekly_stats"
        case feedback = "hm_feedback"
    }

    // MARK: - Persistence

    private func fileURL(for key: StoreKey) -> URL {
        storageURL.appendingPathComponent("\(key.rawValue).json")
    }

    private func loadAll() {
        pullEvents = load(key: .pullEvents) ?? []
        weeklyStats = load(key: .weeklyStats) ?? []
        feedbackEntries = load(key: .feedback) ?? []
    }

    private func load<T: Decodable>(key: StoreKey) -> T? {
        let url = fileURL(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, key: StoreKey) {
        let url = fileURL(for: key)
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Pull Events

    func recordPull(_ event: PullEvent) {
        pullEvents.append(event)
        // Keep last 500 events
        if pullEvents.count > 500 {
            pullEvents = Array(pullEvents.suffix(500))
        }
        save(pullEvents, key: .pullEvents)
    }

    func recentPullEvents(limit: Int = 50) -> [PullEvent] {
        Array(pullEvents.suffix(limit))
    }

    func pullEventsThisWeek() -> [PullEvent] {
        let startOfWeek = Calendar.current.startOfWeek(for: Date())
        return pullEvents.filter { $0.timestamp >= startOfWeek }
    }

    // MARK: - Weekly Stats

    func recordWeeklyStats(_ stats: WeeklyStats) {
        weeklyStats.append(stats)
        // Keep last 52 weeks
        if weeklyStats.count > 52 {
            weeklyStats = Array(weeklyStats.suffix(52))
        }
        save(weeklyStats, key: .weeklyStats)
    }

    func allWeeklyStats() -> [WeeklyStats] {
        weeklyStats
    }

    func latestWeeklyStats() -> WeeklyStats? {
        weeklyStats.last
    }

    // MARK: - Feedback

    func recordFeedback(_ entry: UserFeedbackEntry) {
        feedbackEntries.append(entry)
        if feedbackEntries.count > 200 {
            feedbackEntries = Array(feedbackEntries.suffix(200))
        }
        save(feedbackEntries, key: .feedback)
    }

    func allFeedback() -> [UserFeedbackEntry] {
        feedbackEntries
    }

    func feedbackForFile(path: String) -> [UserFeedbackEntry] {
        feedbackEntries.filter { $0.filePath == path }
    }

    // MARK: - Reset

    func resetAll() {
        pullEvents = []
        weeklyStats = []
        feedbackEntries = []
        save(pullEvents, key: .pullEvents)
        save(weeklyStats, key: .weeklyStats)
        save(feedbackEntries, key: .feedback)
    }
}

// MARK: - Supporting Types

struct PullEvent: Codable, Sendable, Identifiable {
    let id: UUID
    let timestamp: Date
    let filesDownloaded: Int
    let totalSizeBytes: Int64
    let durationSeconds: Double
    let triggeredBy: TriggerType

    enum TriggerType: String, Codable, Sendable {
        case scheduled, manual, backgroundRefresh
    }

    init(filesDownloaded: Int, totalSizeBytes: Int64, durationSeconds: Double, triggeredBy: TriggerType) {
        self.id = UUID()
        self.timestamp = Date()
        self.filesDownloaded = filesDownloaded
        self.totalSizeBytes = totalSizeBytes
        self.durationSeconds = durationSeconds
        self.triggeredBy = triggeredBy
    }
}

struct WeeklyStats: Codable, Sendable, Identifiable {
    let id: UUID
    let weekStartDate: Date
    var totalFilesAccessed: Int
    var totalPullEvents: Int
    var totalBytesDownloaded: Int64
    var uniqueFilesAccessed: Int
    var avgDailyAccessCount: Double
    var topExtensions: [String]

    init(weekStartDate: Date) {
        self.id = UUID()
        self.weekStartDate = weekStartDate
        self.totalFilesAccessed = 0
        self.totalPullEvents = 0
        self.totalBytesDownloaded = 0
        self.uniqueFilesAccessed = 0
        self.avgDailyAccessCount = 0
        self.topExtensions = []
    }
}

struct UserFeedbackEntry: Codable, Sendable, Identifiable {
    let id: UUID
    let timestamp: Date
    let filePath: String
    let feedbackType: FeedbackType
    let suggestedActionWas: String
    let userOverride: String?

    enum FeedbackType: String, Codable, Sendable {
        case accepted, rejected, deferred
    }

    init(filePath: String, feedbackType: FeedbackType, suggestedActionWas: String, userOverride: String? = nil) {
        self.id = UUID()
        self.timestamp = Date()
        self.filePath = filePath
        self.feedbackType = feedbackType
        self.suggestedActionWas = suggestedActionWas
        self.userOverride = userOverride
    }
}

// MARK: - Calendar Extension

extension Calendar {
    func startOfWeek(for date: Date) -> Date {
        let components = dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return self.date(from: components) ?? date
    }
}
