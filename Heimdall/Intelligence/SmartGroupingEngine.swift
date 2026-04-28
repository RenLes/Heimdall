// SmartGroupingEngine.swift
// Heimdall — 4-stage smart file clustering pipeline

import Foundation
import FoundationModels

// MARK: - Heimdall Smart Grouping Engine

/// A 4-stage clustering pipeline for Heimdall that groups files into logical
/// clusters for batch operations (archive, offload, organise).
///
/// **Stages:**
/// 1. Directory-based grouping — files sharing a common parent directory
/// 2. File-type grouping — files sharing the same extension / media type
/// 3. Temporal grouping — files with similar access/modification timelines
/// 4. AI semantic grouping — on-device AI identifies project/theme clusters
///
/// Each stage produces candidate clusters. Overlapping clusters are merged
/// and scored. The final output is a deduplicated list of `FileCluster` values.
@available(macOS 26.0, iOS 26.0, *)
actor SmartGroupingEngine {

    // MARK: - Configuration

    struct Configuration: Sendable {
        /// Minimum number of files required to form a cluster.
        var minClusterSize: Int = 3
        /// Maximum number of files in a single cluster.
        var maxClusterSize: Int = 50
        /// For temporal grouping: maximum gap in days between files.
        var temporalWindowDays: Int = 7
        /// Minimum confidence score to emit a cluster.
        var minConfidence: Double = 0.40
        /// Maximum files to send to the AI stage at once.
        var maxAIBatchSize: Int = 30
        /// Whether to enable the AI semantic stage.
        var enableAIStage: Bool = true
        /// AI request timeout in seconds.
        var aiTimeoutSeconds: Double = 45.0
    }

    // MARK: - State

    private var configuration: Configuration
    private var aiSession: LanguageModelSession?

    // MARK: - Initialisation

    init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    // MARK: - Public Pipeline Entry Point

    /// Run the full 4-stage clustering pipeline on a set of file snapshots.
    /// Returns deduplicated, scored clusters sorted by confidence descending.
    func clusterFiles(_ files: [FileSnapshot]) async -> [FileCluster] {
        guard files.count >= configuration.minClusterSize else { return [] }

        // Stage 1: Directory-based grouping
        var allClusters = directoryBasedClusters(from: files)

        // Stage 2: File-type grouping
        allClusters.append(contentsOf: fileTypeClusters(from: files))

        // Stage 3: Temporal grouping
        allClusters.append(contentsOf: temporalClusters(from: files))

        // Stage 4: AI semantic grouping (if enabled)
        if configuration.enableAIStage {
            let aiClusters = await aiSemanticClusters(from: files)
            allClusters.append(contentsOf: aiClusters)
        }

        // Post-processing: merge overlapping clusters, filter, and sort
        let merged = mergeOverlappingClusters(allClusters)
        let filtered = merged.filter {
            $0.confidence >= configuration.minConfidence &&
            $0.files.count >= configuration.minClusterSize
        }
        return filtered.sorted { $0.confidence > $1.confidence }
    }

    // MARK: - Stage 1: Directory-Based Clustering

    /// Groups files that share the same parent directory.
    private func directoryBasedClusters(from files: [FileSnapshot]) -> [FileCluster] {
        // Group by parent directory path
        var directoryGroups: [String: [FileSnapshot]] = [:]
        for file in files {
            let parentDir = (file.path as NSString).deletingLastPathComponent
            directoryGroups[parentDir, default: []].append(file)
        }

        return directoryGroups.compactMap { (directory, groupFiles) -> FileCluster? in
            guard groupFiles.count >= configuration.minClusterSize else { return nil }

            let limited = Array(groupFiles.prefix(configuration.maxClusterSize))
            let clusteredFiles = limited.map { snapshot in
                ClusteredFile(
                    path: snapshot.path,
                    fileName: snapshot.fileName,
                    sizeBytes: snapshot.fileSizeBytes,
                    daysSinceAccess: snapshot.daysSinceLastAccess
                )
            }

            let avgDaysIdle = clusteredFiles.map { Double($0.daysSinceAccess) }
                .reduce(0, +) / Double(clusteredFiles.count)
            let confidence = directoryConfidence(
                fileCount: clusteredFiles.count,
                avgDaysIdle: avgDaysIdle
            )
            let dirName = (directory as NSString).lastPathComponent

            return FileCluster(
                id: UUID(),
                name: "Directory: \(dirName)",
                files: clusteredFiles,
                clusterType: .directoryBased,
                confidence: confidence,
                suggestedAction: suggestedAction(avgDaysIdle: avgDaysIdle),
                reasoning: "Heimdall found \(clusteredFiles.count) files in \"\(dirName)\" " +
                           "with an average idle time of \(Int(avgDaysIdle)) days.",
                createdDate: Date(),
                lastUpdated: Date()
            )
        }
    }

    private func directoryConfidence(fileCount: Int, avgDaysIdle: Double) -> Double {
        // More files in the same directory = higher confidence
        let countFactor = min(Double(fileCount) / 10.0, 1.0)
        // Higher idle time = more confident the whole directory can be archived
        let idleFactor = min(avgDaysIdle / 60.0, 1.0)
        return clamp(0.3 + countFactor * 0.35 + idleFactor * 0.35, min: 0.0, max: 1.0)
    }

    // MARK: - Stage 2: File-Type Clustering

    /// Groups files by their file extension / media category.
    private func fileTypeClusters(from files: [FileSnapshot]) -> [FileCluster] {
        // Map extensions to broader categories for more useful clusters
        var categoryGroups: [String: [FileSnapshot]] = [:]
        for file in files {
            let category = extensionCategory(file.fileExtension)
            categoryGroups[category, default: []].append(file)
        }

        return categoryGroups.compactMap { (category, groupFiles) -> FileCluster? in
            guard groupFiles.count >= configuration.minClusterSize else { return nil }

            let limited = Array(groupFiles.prefix(configuration.maxClusterSize))
            let clusteredFiles = limited.map { snapshot in
                ClusteredFile(
                    path: snapshot.path,
                    fileName: snapshot.fileName,
                    sizeBytes: snapshot.fileSizeBytes,
                    daysSinceAccess: snapshot.daysSinceLastAccess
                )
            }

            let avgDaysIdle = clusteredFiles.map { Double($0.daysSinceAccess) }
                .reduce(0, +) / Double(clusteredFiles.count)
            let totalSizeMB = clusteredFiles.reduce(Int64(0)) { $0 + $1.sizeBytes }
                .asMB
            let confidence = fileTypeConfidence(
                fileCount: clusteredFiles.count,
                avgDaysIdle: avgDaysIdle,
                totalSizeMB: totalSizeMB
            )

            return FileCluster(
                id: UUID(),
                name: "File Type: \(category)",
                files: clusteredFiles,
                clusterType: .fileType,
                confidence: confidence,
                suggestedAction: suggestedAction(avgDaysIdle: avgDaysIdle),
                reasoning: "Heimdall identified \(clusteredFiles.count) \(category) files " +
                           "(\(String(format: "%.1f", totalSizeMB)) MB total) idle for an average of \(Int(avgDaysIdle)) days.",
                createdDate: Date(),
                lastUpdated: Date()
            )
        }
    }

    /// Map raw file extensions to human-readable categories.
    private func extensionCategory(_ ext: String) -> String {
        switch ext {
        case "jpg", "jpeg", "png", "heic", "gif", "tiff", "bmp", "webp", "svg":
            return "Images"
        case "mp4", "mov", "avi", "mkv", "wmv", "flv", "webm":
            return "Videos"
        case "mp3", "wav", "aac", "flac", "m4a", "ogg", "wma":
            return "Audio"
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
             "pages", "numbers", "key", "rtf", "odt":
            return "Documents"
        case "swift", "py", "js", "ts", "java", "cpp", "c", "h",
             "go", "rs", "rb", "php", "cs", "m", "kt":
            return "Source Code"
        case "json", "yaml", "yml", "xml", "toml", "ini", "plist", "csv":
            return "Config/Data"
        case "zip", "tar", "gz", "rar", "7z", "bz2", "xz":
            return "Archives"
        case "dmg", "pkg", "iso", "app":
            return "Installers"
        case "txt", "md", "log":
            return "Text Files"
        default:
            return "Other (\(ext))"
        }
    }

    private func fileTypeConfidence(
        fileCount: Int,
        avgDaysIdle: Double,
        totalSizeMB: Double
    ) -> Double {
        let countFactor = min(Double(fileCount) / 15.0, 1.0)
        let idleFactor = min(avgDaysIdle / 45.0, 1.0)
        let sizeFactor = min(totalSizeMB / 500.0, 1.0)
        return clamp(
            0.25 + countFactor * 0.25 + idleFactor * 0.25 + sizeFactor * 0.25,
            min: 0.0, max: 1.0
        )
    }

    // MARK: - Stage 3: Temporal Clustering

    /// Groups files that were last accessed or modified within a similar time window.
    private func temporalClusters(from files: [FileSnapshot]) -> [FileCluster] {
        // Sort files by last access date
        let sorted = files.sorted { $0.lastAccessDate < $1.lastAccessDate }

        var clusters: [FileCluster] = []
        var currentGroup: [FileSnapshot] = []
        var windowStart: Date?

        for file in sorted {
            if let start = windowStart {
                let daysBetween = Calendar.current.dateComponents(
                    [.day], from: start, to: file.lastAccessDate
                ).day ?? 0

                if daysBetween <= configuration.temporalWindowDays {
                    currentGroup.append(file)
                } else {
                    // Window exceeded — emit current group if large enough
                    if let cluster = buildTemporalCluster(from: currentGroup) {
                        clusters.append(cluster)
                    }
                    currentGroup = [file]
                    windowStart = file.lastAccessDate
                }
            } else {
                currentGroup = [file]
                windowStart = file.lastAccessDate
            }
        }

        // Emit final group
        if let cluster = buildTemporalCluster(from: currentGroup) {
            clusters.append(cluster)
        }

        return clusters
    }

    private func buildTemporalCluster(from groupFiles: [FileSnapshot]) -> FileCluster? {
        guard groupFiles.count >= configuration.minClusterSize else { return nil }

        let limited = Array(groupFiles.prefix(configuration.maxClusterSize))
        let clusteredFiles = limited.map { snapshot in
            ClusteredFile(
                path: snapshot.path,
                fileName: snapshot.fileName,
                sizeBytes: snapshot.fileSizeBytes,
                daysSinceAccess: snapshot.daysSinceLastAccess
            )
        }

        let avgDaysIdle = clusteredFiles.map { Double($0.daysSinceAccess) }
            .reduce(0, +) / Double(clusteredFiles.count)

        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none

        let earliest = limited.map(\.lastAccessDate).min() ?? Date()
        let latest = limited.map(\.lastAccessDate).max() ?? Date()
        let dateRange = "\(formatter.string(from: earliest)) – \(formatter.string(from: latest))"

        let confidence = temporalConfidence(
            fileCount: clusteredFiles.count,
            avgDaysIdle: avgDaysIdle
        )

        return FileCluster(
            id: UUID(),
            name: "Activity Window: \(dateRange)",
            files: clusteredFiles,
            clusterType: .temporal,
            confidence: confidence,
            suggestedAction: suggestedAction(avgDaysIdle: avgDaysIdle),
            reasoning: "Heimdall detected \(clusteredFiles.count) files last accessed between " +
                       "\(dateRange), idle for an average of \(Int(avgDaysIdle)) days.",
            createdDate: Date(),
            lastUpdated: Date()
        )
    }

    private func temporalConfidence(fileCount: Int, avgDaysIdle: Double) -> Double {
        let countFactor = min(Double(fileCount) / 8.0, 1.0)
        let idleFactor = min(avgDaysIdle / 30.0, 1.0)
        return clamp(0.20 + countFactor * 0.40 + idleFactor * 0.40, min: 0.0, max: 1.0)
    }

    // MARK: - Stage 4: AI Semantic Clustering

    /// Uses on-device AI to identify thematic or project-based clusters that
    /// heuristic stages cannot detect (e.g. files from the same project spread
    /// across directories).
    private func aiSemanticClusters(from files: [FileSnapshot]) async -> [FileCluster] {
        guard !files.isEmpty else { return [] }

        let session = getOrCreateSession()

        // Process in chunks to respect context limits
        var allClusters: [FileCluster] = []
        for chunk in files.chunked(maxSize: configuration.maxAIBatchSize) {
            let prompt = buildSemanticPrompt(for: chunk)
            do {
                let response = try await session.respond(to: prompt)
                let parsed = parseSemanticResponse(response.content, availableFiles: chunk)
                allClusters.append(contentsOf: parsed)
            } catch {
                // Heimdall AI unavailable — skip semantic stage gracefully
                continue
            }
        }

        return allClusters
    }

    private func getOrCreateSession() -> LanguageModelSession {
        if let session = aiSession {
            return session
        }
        let session = LanguageModelSession(
            instructions: """
            You are Heimdall's file organization module. You analyse lists of files \
            and identify thematic or project-based groups. You look for files that \
            belong to the same project, topic, or workflow even when they are in \
            different directories. You respond in a structured format only.
            """
        )
        aiSession = session
        return session
    }

    private func buildSemanticPrompt(for files: [FileSnapshot]) -> String {
        var prompt = """
        Analyse the following files and identify thematic or project-based groups.
        Look for files that belong to the same project, workflow, or topic — even
        across different directories. Only identify groups of 3+ files.

        Respond in this exact format (one group per block, separated by blank lines):
        GROUP: <group name>
        TYPE: project | theme
        CONFIDENCE: <0.0 to 1.0>
        ACTION: archiveBundle | keepTogether | makeOffline | noAction
        REASON: <one sentence>
        FILES: <comma-separated indices>

        Files:

        """
        for (index, file) in files.enumerated() {
            prompt += "[\(index)] \(file.fileName) | \(file.path) | " +
                      "\(file.fileExtension) | " +
                      "\(String(format: "%.2f", file.fileSizeMB)) MB | " +
                      "\(file.daysSinceLastAccess) days idle\n"
        }
        return prompt
    }

    private func parseSemanticResponse(
        _ text: String,
        availableFiles: [FileSnapshot]
    ) -> [FileCluster] {
        // Split response into blocks separated by blank lines
        let blocks = text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var clusters: [FileCluster] = []

        for block in blocks {
            guard let cluster = parseSemanticBlock(block, availableFiles: availableFiles) else {
                continue
            }
            if cluster.files.count >= configuration.minClusterSize {
                clusters.append(cluster)
            }
        }

        return clusters
    }

    private func parseSemanticBlock(
        _ block: String,
        availableFiles: [FileSnapshot]
    ) -> FileCluster? {
        let lines = block.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var name: String?
        var clusterType: FileCluster.ClusterType = .theme
        var confidence: Double = 0.5
        var action: FileCluster.ClusterAction = .noAction
        var reasoning: String = ""
        var fileIndices: [Int] = []

        for line in lines {
            if line.hasPrefix("GROUP:") {
                name = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("TYPE:") {
                let typeStr = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                clusterType = typeStr.contains("project") ? .project : .theme
            } else if line.hasPrefix("CONFIDENCE:") {
                let confStr = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
                confidence = Double(confStr) ?? 0.5
            } else if line.hasPrefix("ACTION:") {
                let actionStr = String(line.dropFirst(7))
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased()
                action = parseClusterAction(actionStr)
            } else if line.hasPrefix("REASON:") {
                reasoning = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("FILES:") {
                let indicesStr = String(line.dropFirst(6))
                    .trimmingCharacters(in: .whitespaces)
                fileIndices = indicesStr
                    .components(separatedBy: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    .filter { $0 >= 0 && $0 < availableFiles.count }
            }
        }

        guard let groupName = name, !fileIndices.isEmpty else { return nil }

        let clusteredFiles = fileIndices.map { idx -> ClusteredFile in
            let file = availableFiles[idx]
            return ClusteredFile(
                path: file.path,
                fileName: file.fileName,
                sizeBytes: file.fileSizeBytes,
                daysSinceAccess: file.daysSinceLastAccess
            )
        }

        return FileCluster(
            id: UUID(),
            name: groupName,
            files: clusteredFiles,
            clusterType: clusterType,
            confidence: clamp(confidence, min: 0.0, max: 1.0),
            suggestedAction: action,
            reasoning: reasoning.isEmpty
                ? "Heimdall AI identified this as a \(clusterType.rawValue) cluster."
                : reasoning,
            createdDate: Date(),
            lastUpdated: Date()
        )
    }

    private func parseClusterAction(_ text: String) -> FileCluster.ClusterAction {
        if text.contains("archivebundle") || text.contains("archive_bundle") { return .archiveBundle }
        if text.contains("keeptogether") || text.contains("keep_together")   { return .keepTogether }
        if text.contains("makeoffline") || text.contains("make_offline")     { return .makeOffline }
        return .noAction
    }

    // MARK: - Cluster Merging

    /// Merge clusters that share a significant number of files.
    /// Two clusters are merged if their file overlap exceeds 50%.
    private func mergeOverlappingClusters(_ clusters: [FileCluster]) -> [FileCluster] {
        guard clusters.count > 1 else { return clusters }

        var merged: [FileCluster] = []
        var consumed = Set<Int>()

        for i in 0..<clusters.count {
            guard !consumed.contains(i) else { continue }

            var current = clusters[i]
            var currentPaths = Set(current.files.map(\.path))

            for j in (i + 1)..<clusters.count {
                guard !consumed.contains(j) else { continue }

                let other = clusters[j]
                let otherPaths = Set(other.files.map(\.path))
                let overlap = currentPaths.intersection(otherPaths)

                let overlapRatio = Double(overlap.count) /
                    Double(min(currentPaths.count, otherPaths.count))

                if overlapRatio > 0.5 {
                    // Merge: take the union of files, keep higher confidence
                    consumed.insert(j)
                    let newFiles = other.files.filter { !currentPaths.contains($0.path) }
                    let allFiles = Array((current.files + newFiles).prefix(configuration.maxClusterSize))

                    current = FileCluster(
                        id: current.id,
                        name: current.confidence >= other.confidence
                            ? current.name : other.name,
                        files: allFiles,
                        clusterType: mergedClusterType(current.clusterType, other.clusterType),
                        confidence: max(current.confidence, other.confidence),
                        suggestedAction: current.confidence >= other.confidence
                            ? current.suggestedAction : other.suggestedAction,
                        reasoning: "Heimdall merged overlapping clusters: " +
                                   "\"\(current.name)\" and \"\(other.name)\".",
                        createdDate: current.createdDate,
                        lastUpdated: Date()
                    )
                    currentPaths = Set(current.files.map(\.path))
                }
            }

            merged.append(current)
        }

        return merged
    }

    /// When merging clusters of different types, prefer the more specific type.
    private func mergedClusterType(
        _ a: FileCluster.ClusterType,
        _ b: FileCluster.ClusterType
    ) -> FileCluster.ClusterType {
        let priority: [FileCluster.ClusterType: Int] = [
            .project: 4, .theme: 3, .temporal: 2, .fileType: 1, .directoryBased: 0
        ]
        return (priority[a] ?? 0) >= (priority[b] ?? 0) ? a : b
    }

    // MARK: - Shared Helpers

    private func suggestedAction(avgDaysIdle: Double) -> FileCluster.ClusterAction {
        switch avgDaysIdle {
        case ..<14:  return .keepTogether
        case 14..<45: return .keepTogether
        case 45..<90: return .archiveBundle
        default:      return .makeOffline
        }
    }

    // MARK: - Configuration & Session Management

    func updateConfiguration(_ newConfig: Configuration) {
        configuration = newConfig
    }

    func currentConfiguration() -> Configuration {
        configuration
    }

    /// Reset the AI session (e.g. after error recovery).
    func resetAISession() {
        aiSession = nil
    }

    // MARK: - Utility

    private func clamp(_ value: Double, min: Double, max: Double) -> Double {
        Swift.min(Swift.max(value, min), max)
    }
}

// MARK: - Int64 Convenience

private extension Int64 {
    var asMB: Double { Double(self) / 1_048_576.0 }
}

// MARK: - Array Chunking

private extension Array {
    func chunked(maxSize: Int) -> [[Element]] {
        guard maxSize > 0 else { return [self] }
        return stride(from: 0, to: count, by: maxSize).map {
            Array(self[$0..<Swift.min($0 + maxSize, count)])
        }
    }
}
