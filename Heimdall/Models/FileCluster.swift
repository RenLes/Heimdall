// FileCluster.swift
// Heimdall — Smart file grouping / clustering model

import Foundation

struct FileCluster: Codable, Sendable, Identifiable {
    let id: UUID
    var name: String
    var files: [ClusteredFile]
    var clusterType: ClusterType
    var confidence: Double
    var suggestedAction: ClusterAction
    var reasoning: String
    var createdDate: Date
    var lastUpdated: Date

    enum ClusterType: String, Codable, Sendable {
        case project, theme, fileType, temporal, directoryBased
    }

    enum ClusterAction: String, Codable, Sendable {
        case archiveBundle, keepTogether, makeOffline, noAction
    }

    var totalSizeBytes: Int64 { files.reduce(0) { $0 + $1.sizeBytes } }
    var totalSizeMB: Double { Double(totalSizeBytes) / 1_048_576.0 }
    var fileCount: Int { files.count }
}

struct ClusteredFile: Codable, Sendable, Identifiable {
    let id: UUID
    let path: String
    let fileName: String
    let sizeBytes: Int64
    let daysSinceAccess: Int

    init(path: String, fileName: String, sizeBytes: Int64, daysSinceAccess: Int) {
        self.id = UUID()
        self.path = path
        self.fileName = fileName
        self.sizeBytes = sizeBytes
        self.daysSinceAccess = daysSinceAccess
    }
}
