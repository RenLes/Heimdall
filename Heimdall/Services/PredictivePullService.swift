// PredictivePullService.swift
// Heimdall — Predictive pull pattern analysis
// Analyzes recent file-pull history to detect patterns and suggest
// making frequently-accessed folders available offline. Detects both
// frequency-based patterns (3+ pulls from one folder in 3 days) and
// temporal day-of-week patterns.

import Foundation

// MARK: - PullRecord

/// A single record of a file being pulled (downloaded/materialized).
struct PullRecord: Codable, Sendable, Identifiable {
    let id: UUID
    let filePath: String
    let folderPath: String
    let fileName: String
    let timestamp: Date
    let fileSizeBytes: Int64
    let dayOfWeek: Int  // 1 = Sunday ... 7 = Saturday

    init(url: URL, timestamp: Date = Date()) {
        self.id = UUID()
        self.filePath = url.path
        self.folderPath = url.deletingLastPathComponent().path
        self.fileName = url.lastPathComponent
        self.timestamp = timestamp
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        self.fileSizeBytes = Int64(size)
        self.dayOfWeek = Calendar.current.component(.weekday, from: timestamp)
    }
}

// MARK: - OfflineSuggestion

/// A suggestion to make a folder available offline, with supporting evidence.
struct OfflineSuggestion: Sendable, Identifiable {
    let id: UUID
    let folderPath: String
    let reason: SuggestionReason
    let pullCount: Int
    let uniqueFiles: Int
    let firstPull: Date
    let lastPull: Date
    let confidence: Double  // 0.0 ... 1.0
    let temporalPattern: TemporalPullPattern?

    enum SuggestionReason: String, Sendable {
        case frequentPulls       // 3+ pulls from same folder in 3 days
        case temporalPattern     // recurring day-of-week access
        case combinedSignals     // both frequency and temporal
    }
}

// MARK: - TemporalPullPattern

/// Describes a detected day-of-week access pattern for a folder.
struct TemporalPullPattern: Sendable {
    let folderPath: String
    let primaryDays: [Int]          // Day-of-week values with strongest signal
    let pullCountsByDay: [Int: Int] // dayOfWeek -> count
    let patternStrength: Double     // 0.0 ... 1.0

    /// Human-readable description of the pattern.
    var description: String {
        let dayNames = ["", "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let names = primaryDays.compactMap { ($0 >= 1 && $0 <= 7) ? dayNames[$0] : nil }
        if names.isEmpty { return "No clear pattern" }
        return "Accessed primarily on \(names.joined(separator: ", "))"
    }
}

// MARK: - PredictivePullService

actor PredictivePullService {
    // MARK: Configuration

    /// Minimum pulls from the same folder within the lookback window to trigger a suggestion.
    private let frequencyThreshold: Int = 3

    /// Lookback window for frequency analysis.
    private let frequencyWindowDays: Int = 3

    /// Lookback window for temporal (day-of-week) analysis.
    private let temporalWindowDays: Int = 21  // 3 weeks

    /// Minimum pattern strength to surface a temporal suggestion.
    private let temporalStrengthThreshold: Double = 0.5

    // MARK: State

    private var pullHistory: [PullRecord] = []

    // MARK: - Recording

    /// Record a new file pull event.
    func recordPull(url: URL, timestamp: Date = Date()) {
        let record = PullRecord(url: url, timestamp: timestamp)
        pullHistory.append(record)
        print("[Heimdall:PredictivePull] Recorded pull: \(record.fileName) in \(record.folderPath)")
    }

    /// Record a batch of pulls (e.g., when importing history).
    func recordPulls(_ records: [PullRecord]) {
        pullHistory.append(contentsOf: records)
    }

    /// Clear all pull history.
    func clearHistory() {
        pullHistory.removeAll()
    }

    /// Current pull count.
    var historyCount: Int { pullHistory.count }

    // MARK: - Analysis: Frequency-Based Suggestions

    /// Analyze recent pulls and return suggestions for folders that should be offline.
    /// Triggers when 3+ pulls come from the same folder within a 3-day window.
    func analyzeFrequencyPatterns() -> [OfflineSuggestion] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -frequencyWindowDays, to: Date())!
        let recentPulls = pullHistory.filter { $0.timestamp >= cutoff }

        // Group by folder
        let grouped = Dictionary(grouping: recentPulls, by: \.folderPath)

        var suggestions: [OfflineSuggestion] = []

        for (folder, pulls) in grouped {
            guard pulls.count >= frequencyThreshold else { continue }

            let uniqueFiles = Set(pulls.map(\.fileName)).count
            let sorted = pulls.sorted { $0.timestamp < $1.timestamp }

            let confidence = min(1.0, Double(pulls.count) / Double(frequencyThreshold * 2))

            let suggestion = OfflineSuggestion(
                id: UUID(),
                folderPath: folder,
                reason: .frequentPulls,
                pullCount: pulls.count,
                uniqueFiles: uniqueFiles,
                firstPull: sorted.first!.timestamp,
                lastPull: sorted.last!.timestamp,
                confidence: confidence,
                temporalPattern: nil
            )
            suggestions.append(suggestion)
        }

        print("[Heimdall:PredictivePull] Frequency analysis: \(suggestions.count) suggestion(s) from \(recentPulls.count) recent pulls")
        return suggestions.sorted { $0.confidence > $1.confidence }
    }

    // MARK: - Analysis: Temporal (Day-of-Week) Patterns

    /// Detect day-of-week patterns for each folder over the temporal window.
    func analyzeTemporalPatterns() -> [TemporalPullPattern] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -temporalWindowDays, to: Date())!
        let windowPulls = pullHistory.filter { $0.timestamp >= cutoff }

        let grouped = Dictionary(grouping: windowPulls, by: \.folderPath)
        var patterns: [TemporalPullPattern] = []

        for (folder, pulls) in grouped {
            guard pulls.count >= 3 else { continue }  // Need minimum data

            // Count pulls by day of week
            var dayCounts: [Int: Int] = [:]
            for pull in pulls {
                dayCounts[pull.dayOfWeek, default: 0] += 1
            }

            // Calculate pattern strength: how concentrated are accesses?
            let totalPulls = Double(pulls.count)
            let maxDayCount = Double(dayCounts.values.max() ?? 0)
            let activeDays = dayCounts.count

            // Strength is high when pulls are concentrated on few days
            let concentration = maxDayCount / totalPulls
            let daySpread = 1.0 - (Double(activeDays) / 7.0)
            let patternStrength = (concentration + daySpread) / 2.0

            guard patternStrength >= temporalStrengthThreshold else { continue }

            // Identify primary days: those with above-average pull counts
            let avgPerDay = totalPulls / Double(activeDays)
            let primaryDays = dayCounts
                .filter { Double($0.value) >= avgPerDay }
                .map(\.key)
                .sorted()

            let pattern = TemporalPullPattern(
                folderPath: folder,
                primaryDays: primaryDays,
                pullCountsByDay: dayCounts,
                patternStrength: patternStrength
            )
            patterns.append(pattern)
        }

        print("[Heimdall:PredictivePull] Temporal analysis: \(patterns.count) pattern(s) detected")
        return patterns.sorted { $0.patternStrength > $1.patternStrength }
    }

    // MARK: - Combined Analysis

    /// Run both frequency and temporal analysis, merging results.
    /// Folders that appear in both analyses get a `combinedSignals` reason.
    func generateSuggestions() -> [OfflineSuggestion] {
        let frequencySuggestions = analyzeFrequencyPatterns()
        let temporalPatterns = analyzeTemporalPatterns()

        let temporalByFolder = Dictionary(
            temporalPatterns.map { ($0.folderPath, $0) },
            uniquingKeysWith: { $1 }
        )

        var combined: [OfflineSuggestion] = []
        var coveredFolders: Set<String> = []

        // Merge frequency suggestions with temporal data
        for suggestion in frequencySuggestions {
            coveredFolders.insert(suggestion.folderPath)

            if let temporal = temporalByFolder[suggestion.folderPath] {
                // Combined signal: boost confidence
                let boostedConfidence = min(1.0, suggestion.confidence + temporal.patternStrength * 0.3)
                let merged = OfflineSuggestion(
                    id: UUID(),
                    folderPath: suggestion.folderPath,
                    reason: .combinedSignals,
                    pullCount: suggestion.pullCount,
                    uniqueFiles: suggestion.uniqueFiles,
                    firstPull: suggestion.firstPull,
                    lastPull: suggestion.lastPull,
                    confidence: boostedConfidence,
                    temporalPattern: temporal
                )
                combined.append(merged)
            } else {
                combined.append(suggestion)
            }
        }

        // Add temporal-only suggestions for folders not already covered
        for pattern in temporalPatterns where !coveredFolders.contains(pattern.folderPath) {
            let folderPulls = pullHistory.filter { $0.folderPath == pattern.folderPath }
            guard !folderPulls.isEmpty else { continue }

            let sorted = folderPulls.sorted { $0.timestamp < $1.timestamp }
            let suggestion = OfflineSuggestion(
                id: UUID(),
                folderPath: pattern.folderPath,
                reason: .temporalPattern,
                pullCount: folderPulls.count,
                uniqueFiles: Set(folderPulls.map(\.fileName)).count,
                firstPull: sorted.first!.timestamp,
                lastPull: sorted.last!.timestamp,
                confidence: pattern.patternStrength * 0.8,
                temporalPattern: pattern
            )
            combined.append(suggestion)
        }

        print("[Heimdall:PredictivePull] Combined analysis: \(combined.count) total suggestion(s)")
        return combined.sorted { $0.confidence > $1.confidence }
    }

    // MARK: - Predictive Prefetch

    /// Based on the current day of week and detected patterns, return folders
    /// that are likely to be accessed today and should be prefetched.
    func foldersToPreload() -> [String] {
        let today = Calendar.current.component(.weekday, from: Date())
        let patterns = analyzeTemporalPatterns()

        let candidates = patterns.filter { pattern in
            pattern.primaryDays.contains(today) && pattern.patternStrength >= temporalStrengthThreshold
        }

        let folders = candidates.map(\.folderPath)
        if !folders.isEmpty {
            print("[Heimdall:PredictivePull] Prefetch candidates for today: \(folders.count) folder(s)")
        }
        return folders
    }

    // MARK: - Persistence Helpers

    /// Export pull history for persistence.
    func exportHistory() -> [PullRecord] {
        pullHistory
    }

    /// Import pull history (e.g., from disk on launch).
    func importHistory(_ records: [PullRecord]) {
        pullHistory = records
        print("[Heimdall:PredictivePull] Imported \(records.count) pull record(s)")
    }
}
