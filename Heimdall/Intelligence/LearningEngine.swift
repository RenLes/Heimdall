// LearningEngine.swift
// Heimdall — The brain: heuristic scoring + AI-powered file intelligence

import Foundation
import FoundationModels

// MARK: - Heimdall Learning Engine

/// The core intelligence engine for Heimdall. Analyses file usage patterns,
/// computes heuristic importance scores, and falls back to on-device AI
/// when heuristics alone are insufficient to make a confident recommendation.
@available(macOS 26.0, iOS 26.0, *)
actor LearningEngine {

    // MARK: - Configuration

    struct Configuration: Sendable {
        var decayHalfLifeDays: Double = 14.0
        var recencyWeight: Double = 0.35
        var frequencyWeight: Double = 0.30
        var sizeWeight: Double = 0.15
        var typeWeight: Double = 0.10
        var patternWeight: Double = 0.10
        var highConfidenceThreshold: Double = 0.75
        var lowConfidenceThreshold: Double = 0.35
        var archiveThresholdDays: Int = 30
        var maxAIBatchSize: Int = 20
        var aiTimeoutSeconds: Double = 30.0
    }

    // MARK: - Stored State

    private var configuration: Configuration
    private var usageRecords: [String: DailyUsageRecord] = [:]
    private var filePatterns: [String: FilePattern] = [:]
    private var knownExtensionWeights: [String: Double] = [:]
    private var evaluationCache: [String: CachedEvaluation] = [:]
    private var aiSession: LanguageModelSession?

    private struct CachedEvaluation: Sendable {
        let score: Double
        let action: FilePattern.SuggestedAction
        let timestamp: Date
    }

    private static let cacheValidityInterval: TimeInterval = 3600 // 1 hour

    // MARK: - Extension Importance Tiers

    /// Default importance weights by file extension.
    /// Higher values indicate files users typically want to keep accessible.
    private static let defaultExtensionWeights: [String: Double] = [
        // Documents — high importance
        "pdf": 0.85, "docx": 0.85, "doc": 0.85, "xlsx": 0.80,
        "xls": 0.80, "pptx": 0.75, "ppt": 0.75, "pages": 0.80,
        "numbers": 0.80, "key": 0.75, "txt": 0.60, "rtf": 0.65,
        "md": 0.60, "csv": 0.70,
        // Code — moderate-high importance
        "swift": 0.70, "py": 0.70, "js": 0.65, "ts": 0.65,
        "java": 0.70, "cpp": 0.65, "c": 0.65, "h": 0.60,
        "json": 0.55, "yaml": 0.55, "yml": 0.55, "xml": 0.50,
        // Media — moderate importance
        "jpg": 0.50, "jpeg": 0.50, "png": 0.50, "heic": 0.50,
        "gif": 0.40, "mp4": 0.45, "mov": 0.45, "mp3": 0.40,
        "wav": 0.35, "aac": 0.35,
        // Archives — low importance (often transient)
        "zip": 0.30, "tar": 0.25, "gz": 0.25, "dmg": 0.20,
        "pkg": 0.20, "iso": 0.15,
        // Temporary / build artefacts — very low importance
        "tmp": 0.05, "log": 0.10, "o": 0.05, "dylib": 0.10
    ]

    // MARK: - Initialisation

    init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        self.knownExtensionWeights = Self.defaultExtensionWeights
    }

    // MARK: - Event Ingestion

    /// Record a file usage event and update the daily aggregate.
    func recordEvent(_ event: UsageEvent) {
        let key = event.path
        if var existing = usageRecords[key] {
            existing.recordAccess(at: event.timestamp)
            usageRecords[key] = existing
        } else {
            usageRecords[key] = DailyUsageRecord(
                path: event.path,
                fileName: event.fileName,
                date: event.timestamp
            )
        }
        // Invalidate any cached evaluation for this path
        evaluationCache.removeValue(forKey: key)
    }

    /// Batch-record multiple events (e.g. on app launch after background accumulation).
    func recordEvents(_ events: [UsageEvent]) {
        for event in events {
            recordEvent(event)
        }
    }

    // MARK: - Heuristic Scoring

    /// Compute the heuristic importance score for a single file snapshot.
    /// Returns a value in [0, 1] where higher means more important to keep available.
    func computeImportanceScore(for file: FileSnapshot) -> Double {
        let recency = recencyScore(daysSinceAccess: file.daysSinceLastAccess)
        let frequency = frequencyScore(forPath: file.path)
        let size = sizeScore(bytes: file.fileSizeBytes)
        let type = typeScore(ext: file.fileExtension)
        let pattern = patternBonusScore(forPath: file.path)

        let weighted =
            recency   * configuration.recencyWeight +
            frequency * configuration.frequencyWeight +
            size      * configuration.sizeWeight +
            type      * configuration.typeWeight +
            pattern   * configuration.patternWeight

        return clamp(weighted, min: 0.0, max: 1.0)
    }

    /// Exponential-decay recency: recently accessed files score higher.
    private func recencyScore(daysSinceAccess: Int) -> Double {
        let lambda = log(2.0) / configuration.decayHalfLifeDays
        return exp(-lambda * Double(daysSinceAccess))
    }

    /// Frequency score derived from daily access counts.
    private func frequencyScore(forPath path: String) -> Double {
        guard let record = usageRecords[path] else { return 0.0 }
        // Logarithmic scaling so heavy usage saturates gracefully
        let raw = log(Double(record.accessCount) + 1.0) / log(50.0)
        return clamp(raw, min: 0.0, max: 1.0)
    }

    /// Size score: smaller files are slightly less urgent to offload.
    private func sizeScore(bytes: Int64) -> Double {
        let mb = Double(bytes) / 1_048_576.0
        switch mb {
        case ..<1:      return 0.9   // Tiny — cheap to keep
        case 1..<10:    return 0.75
        case 10..<100:  return 0.50
        case 100..<500: return 0.30
        default:        return 0.15  // Very large — candidate for offloading
        }
    }

    /// Type score based on file extension importance tiers.
    private func typeScore(ext: String) -> Double {
        knownExtensionWeights[ext] ?? 0.40
    }

    /// Bonus for files that match recognised daily-use patterns.
    private func patternBonusScore(forPath path: String) -> Double {
        guard let pattern = filePatterns[path] else { return 0.0 }
        // Files with high average daily accesses get a bonus
        let dailyBonus = clamp(pattern.avgDailyAccesses / 10.0, min: 0.0, max: 1.0)
        // Files accessed during peak hours get a small bonus
        let hourNow = Calendar.current.component(.hour, from: Date())
        let peakBonus: Double = abs(hourNow - pattern.peakHour) <= 2 ? 0.2 : 0.0
        return clamp(dailyBonus + peakBonus, min: 0.0, max: 1.0)
    }

    // MARK: - Action Determination (Heuristic)

    /// Determine the suggested action based purely on heuristic score.
    func heuristicAction(
        score: Double,
        daysSinceAccess: Int
    ) -> FilePattern.SuggestedAction {
        if score >= configuration.highConfidenceThreshold {
            return .keep
        }
        if daysSinceAccess > configuration.archiveThresholdDays * 3 && score < 0.2 {
            return .archiveNow
        }
        if daysSinceAccess > configuration.archiveThresholdDays && score < configuration.lowConfidenceThreshold {
            return .archiveSoon
        }
        if score < configuration.lowConfidenceThreshold {
            return .suggestOffline
        }
        return .keep
    }

    // MARK: - Full Evaluation (Heuristic + AI Fallback)

    /// Evaluate a single file. Uses the heuristic score first; if confidence is
    /// in the ambiguous middle zone, Heimdall falls back to the on-device AI
    /// for a more nuanced recommendation.
    func evaluate(file: FileSnapshot) async -> FilePattern {
        // Check cache first
        if let cached = evaluationCache[file.path],
           Date().timeIntervalSince(cached.timestamp) < Self.cacheValidityInterval {
            return buildPattern(for: file, score: cached.score, action: cached.action)
        }

        let score = computeImportanceScore(for: file)
        let hAction = heuristicAction(score: score, daysSinceAccess: file.daysSinceLastAccess)

        // If the heuristic is confident, use it directly
        if score >= configuration.highConfidenceThreshold ||
           score <= configuration.lowConfidenceThreshold {
            cacheResult(path: file.path, score: score, action: hAction)
            return buildPattern(for: file, score: score, action: hAction)
        }

        // Ambiguous zone — ask Heimdall's AI for guidance
        let aiAction = await aiEvaluate(file: file, heuristicScore: score)
        let finalAction = aiAction ?? hAction
        let adjustedScore = aiAction != nil ? adjustedAIScore(base: score, action: finalAction) : score

        cacheResult(path: file.path, score: adjustedScore, action: finalAction)
        return buildPattern(for: file, score: adjustedScore, action: finalAction)
    }

    /// Evaluate a batch of files. Confident heuristic decisions are made immediately;
    /// ambiguous files are batched and sent to the AI together for efficiency.
    func evaluateBatch(files: [FileSnapshot]) async -> [FilePattern] {
        var results: [FilePattern] = []
        var ambiguousFiles: [(FileSnapshot, Double)] = []

        // Phase 1: heuristic pass
        for file in files {
            let score = computeImportanceScore(for: file)
            if score >= configuration.highConfidenceThreshold ||
               score <= configuration.lowConfidenceThreshold {
                let action = heuristicAction(score: score, daysSinceAccess: file.daysSinceLastAccess)
                results.append(buildPattern(for: file, score: score, action: action))
            } else {
                ambiguousFiles.append((file, score))
            }
        }

        // Phase 2: AI pass for ambiguous files
        if !ambiguousFiles.isEmpty {
            let aiResults = await aiBatchEvaluate(files: ambiguousFiles)
            results.append(contentsOf: aiResults)
        }

        return results
    }

    // MARK: - AI Integration

    /// Obtain or create the Heimdall LanguageModelSession.
    private func getOrCreateSession() -> LanguageModelSession {
        if let session = aiSession {
            return session
        }
        let session = LanguageModelSession(
            instructions: """
            You are Heimdall, a wise and watchful file guardian. You help users \
            manage their files intelligently by analysing usage patterns, file \
            metadata, and context to recommend whether files should be kept \
            readily available, archived, or made offline. You are precise, \
            concise, and always explain your reasoning briefly.
            """
        )
        aiSession = session
        return session
    }

    /// Ask the AI to evaluate a single ambiguous file.
    private func aiEvaluate(
        file: FileSnapshot,
        heuristicScore: Double
    ) async -> FilePattern.SuggestedAction? {
        let session = getOrCreateSession()
        let prompt = buildAIPrompt(for: file, heuristicScore: heuristicScore)

        do {
            let response = try await session.respond(to: prompt)
            return parseAIAction(from: response.content)
        } catch {
            // Heimdall AI unavailable — fall back to heuristic silently
            return nil
        }
    }

    /// Batch-evaluate ambiguous files via AI. Processes in chunks to respect
    /// context window limits.
    private func aiBatchEvaluate(
        files: [(FileSnapshot, Double)]
    ) async -> [FilePattern] {
        var results: [FilePattern] = []

        for chunk in files.chunked(maxSize: configuration.maxAIBatchSize) {
            let session = getOrCreateSession()
            let prompt = buildBatchAIPrompt(for: chunk)

            do {
                let response = try await session.respond(to: prompt)
                let parsed = parseBatchAIResponse(response.content, files: chunk)
                results.append(contentsOf: parsed)
            } catch {
                // Heimdall AI fallback: use heuristic for the whole chunk
                for (file, score) in chunk {
                    let action = heuristicAction(score: score, daysSinceAccess: file.daysSinceLastAccess)
                    results.append(buildPattern(for: file, score: score, action: action))
                }
            }
        }

        return results
    }

    // MARK: - AI Prompt Construction

    private func buildAIPrompt(for file: FileSnapshot, heuristicScore: Double) -> String {
        """
        Analyse this file and recommend an action.

        File: \(file.fileName)
        Path: \(file.path)
        Extension: \(file.fileExtension)
        Size: \(String(format: "%.2f", file.fileSizeMB)) MB
        Days since last access: \(file.daysSinceLastAccess)
        Days since last modified: \(Calendar.current.dateComponents([.day], from: file.lastModifiedDate, to: Date()).day ?? 0)
        Heuristic importance score: \(String(format: "%.3f", heuristicScore))

        Respond with exactly one of: KEEP, ARCHIVE_SOON, ARCHIVE_NOW, SUGGEST_OFFLINE
        Followed by a single sentence of reasoning.
        """
    }

    private func buildBatchAIPrompt(for files: [(FileSnapshot, Double)]) -> String {
        var prompt = """
        Analyse the following files and recommend an action for each.
        For each file, respond on a single line in the format:
        INDEX|ACTION|REASON
        Where ACTION is one of: KEEP, ARCHIVE_SOON, ARCHIVE_NOW, SUGGEST_OFFLINE

        Files:

        """
        for (index, (file, score)) in files.enumerated() {
            prompt += """
            [\(index)] \(file.fileName) | \(file.fileExtension) | \
            \(String(format: "%.2f", file.fileSizeMB)) MB | \
            \(file.daysSinceLastAccess) days idle | \
            score: \(String(format: "%.3f", score))

            """
        }
        return prompt
    }

    // MARK: - AI Response Parsing

    private func parseAIAction(from text: String) -> FilePattern.SuggestedAction? {
        let upper = text.uppercased()
        if upper.contains("ARCHIVE_NOW")     { return .archiveNow }
        if upper.contains("ARCHIVE_SOON")    { return .archiveSoon }
        if upper.contains("SUGGEST_OFFLINE") { return .suggestOffline }
        if upper.contains("KEEP")            { return .keep }
        return nil
    }

    private func parseBatchAIResponse(
        _ text: String,
        files: [(FileSnapshot, Double)]
    ) -> [FilePattern] {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var results: [FilePattern] = []

        for (file, score) in files {
            let idx = results.count
            var action: FilePattern.SuggestedAction?

            if idx < lines.count {
                let parts = lines[idx].components(separatedBy: "|")
                if parts.count >= 2 {
                    action = parseAIAction(from: parts[1])
                }
            }

            let finalAction = action ?? heuristicAction(
                score: score,
                daysSinceAccess: file.daysSinceLastAccess
            )
            let adjustedScore = action != nil
                ? adjustedAIScore(base: score, action: finalAction)
                : score

            results.append(buildPattern(for: file, score: adjustedScore, action: finalAction))
        }

        return results
    }

    // MARK: - Suggestion Messages

    /// Generate a user-facing suggestion message for a file evaluation.
    /// Falls back to a template if the AI is unavailable.
    func generateSuggestionMessage(for pattern: FilePattern) async -> String {
        let session = getOrCreateSession()

        let prompt = """
        You are Heimdall, the all-seeing file guardian. Generate a brief, \
        friendly suggestion (1-2 sentences) for the user about this file:

        File: \(pattern.fileName)
        Path: \(pattern.path)
        Importance score: \(String(format: "%.2f", pattern.importanceScore))
        Suggested action: \(pattern.suggestedAction.rawValue)
        Average daily accesses: \(String(format: "%.1f", pattern.avgDailyAccesses))
        Days since last access: \(pattern.daysSinceLastAccess)

        Be concise and helpful. Reference the specific action naturally.
        """

        do {
            let response = try await session.respond(to: prompt)
            return response.content
        } catch {
            // Heimdall AI unavailable — return a template message
            return templateSuggestion(for: pattern)
        }
    }

    /// Template-based suggestion when AI is unavailable.
    private func templateSuggestion(for pattern: FilePattern) -> String {
        switch pattern.suggestedAction {
        case .keep:
            return "\"\(pattern.fileName)\" is actively used. Heimdall will keep it readily available."
        case .archiveSoon:
            return "\"\(pattern.fileName)\" hasn't been accessed in \(pattern.daysSinceLastAccess) days. " +
                   "Heimdall suggests archiving it soon to free up space."
        case .archiveNow:
            return "\"\(pattern.fileName)\" appears inactive (\(pattern.daysSinceLastAccess) days idle). " +
                   "Heimdall recommends archiving it now."
        case .groupAndArchive:
            return "Heimdall found \"\(pattern.fileName)\" belongs to a group of related inactive files. " +
                   "Consider archiving them together."
        case .suggestOffline:
            return "\"\(pattern.fileName)\" is rarely used. Heimdall suggests moving it to offline storage."
        }
    }

    // MARK: - Cluster Messages

    /// Generate a user-facing message describing a file cluster for notification.
    func generateClusterMessage(for cluster: FileCluster) async -> String {
        let session = getOrCreateSession()

        let prompt = """
        You are Heimdall, the all-seeing file guardian. Generate a brief, \
        friendly message (1-2 sentences) about this group of related files:

        Cluster: \(cluster.name)
        Type: \(cluster.clusterType.rawValue)
        Files: \(cluster.fileCount) files (\(String(format: "%.1f", cluster.totalSizeMB)) MB total)
        Suggested action: \(cluster.suggestedAction.rawValue)
        Reasoning: \(cluster.reasoning)

        Be concise and helpful. Suggest the action naturally.
        """

        do {
            let response = try await session.respond(to: prompt)
            return response.content
        } catch {
            return templateClusterMessage(for: cluster)
        }
    }

    private func templateClusterMessage(for cluster: FileCluster) -> String {
        let sizeMB = String(format: "%.1f", cluster.totalSizeMB)
        switch cluster.suggestedAction {
        case .archiveBundle:
            return "Heimdall found \(cluster.fileCount) related files in \"\(cluster.name)\" " +
                   "(\(sizeMB) MB) that appear inactive. Consider archiving the whole set."
        case .keepTogether:
            return "\"\(cluster.name)\" has \(cluster.fileCount) related files (\(sizeMB) MB). " +
                   "They look like they belong together — Heimdall will keep them available."
        case .makeOffline:
            return "Heimdall suggests moving \"\(cluster.name)\" (\(cluster.fileCount) files, " +
                   "\(sizeMB) MB) to offline storage — they haven't been needed recently."
        case .noAction:
            return "Heimdall noticed \(cluster.fileCount) files in \"\(cluster.name)\" " +
                   "(\(sizeMB) MB) but no action is needed right now."
        }
    }

    // MARK: - Daily Analysis

    /// Evaluate a batch of file snapshots as part of daily learning.
    func analyzeDaily(snapshots: [FileSnapshot]) async {
        let _ = await evaluateBatch(files: snapshots)
    }

    // MARK: - Pattern Management

    /// Update the stored file pattern with the latest evaluation.
    func updatePattern(for file: FileSnapshot, pattern: FilePattern) {
        filePatterns[file.path] = pattern
    }

    /// Retrieve the stored pattern for a path, if any.
    func pattern(forPath path: String) -> FilePattern? {
        filePatterns[path]
    }

    /// Retrieve all stored patterns.
    func allPatterns() -> [FilePattern] {
        Array(filePatterns.values)
    }

    /// Remove stale patterns for files that no longer exist.
    func prunePatterns(existingPaths: Set<String>) {
        filePatterns = filePatterns.filter { existingPaths.contains($0.key) }
        evaluationCache = evaluationCache.filter { existingPaths.contains($0.key) }
    }

    /// Update extension weights based on observed user behaviour.
    func learnExtensionWeight(ext: String, observedImportance: Double) {
        let current = knownExtensionWeights[ext] ?? 0.40
        // Exponential moving average
        let alpha = 0.1
        knownExtensionWeights[ext] = current * (1.0 - alpha) + observedImportance * alpha
    }

    // MARK: - Configuration

    func updateConfiguration(_ newConfig: Configuration) {
        configuration = newConfig
        // Invalidate all cached evaluations when configuration changes
        evaluationCache.removeAll()
    }

    func currentConfiguration() -> Configuration {
        configuration
    }

    /// Reset the AI session (e.g. after a model update or error recovery).
    func resetAISession() {
        aiSession = nil
    }

    // MARK: - Private Helpers

    private func buildPattern(
        for file: FileSnapshot,
        score: Double,
        action: FilePattern.SuggestedAction
    ) -> FilePattern {
        let existing = filePatterns[file.path]
        return FilePattern(
            id: existing?.id ?? UUID(),
            path: file.path,
            fileName: file.fileName,
            avgDailyAccesses: existing?.avgDailyAccesses ?? 0.0,
            peakHour: existing?.peakHour ?? Calendar.current.component(.hour, from: Date()),
            daysSinceLastAccess: file.daysSinceLastAccess,
            totalLifetimeAccesses: existing?.totalLifetimeAccesses ?? usageRecords[file.path]?.accessCount ?? 0,
            importanceScore: score,
            suggestedAction: action,
            lastEvaluated: Date()
        )
    }

    private func cacheResult(
        path: String,
        score: Double,
        action: FilePattern.SuggestedAction
    ) {
        evaluationCache[path] = CachedEvaluation(
            score: score,
            action: action,
            timestamp: Date()
        )
    }

    /// When the AI overrides the heuristic, slightly adjust the score to reflect
    /// the AI's confidence in its recommendation.
    private func adjustedAIScore(
        base: Double,
        action: FilePattern.SuggestedAction
    ) -> Double {
        switch action {
        case .keep:            return clamp(base + 0.15, min: 0.0, max: 1.0)
        case .archiveSoon:     return clamp(base - 0.10, min: 0.0, max: 1.0)
        case .archiveNow:      return clamp(base - 0.20, min: 0.0, max: 1.0)
        case .groupAndArchive: return clamp(base - 0.15, min: 0.0, max: 1.0)
        case .suggestOffline:  return clamp(base - 0.25, min: 0.0, max: 1.0)
        }
    }

    private func clamp(_ value: Double, min: Double, max: Double) -> Double {
        Swift.min(Swift.max(value, min), max)
    }
}

// MARK: - Array Chunking Utility

private extension Array {
    func chunked(maxSize: Int) -> [[Element]] {
        guard maxSize > 0 else { return [self] }
        return stride(from: 0, to: count, by: maxSize).map {
            Array(self[$0..<Swift.min($0 + maxSize, count)])
        }
    }
}
