// UsageRecord.swift
// Heimdall — File access tracking & daily usage patterns

import Foundation

struct UsageEvent: Codable, Sendable, Identifiable {
    let id: UUID
    let path: String
    let fileName: String
    let fileExtension: String
    let timestamp: Date
    let eventType: EventType
    let fileSizeBytes: Int64

    enum EventType: String, Codable, Sendable {
        case accessed, modified, created, renamed
    }

    init(url: URL, eventType: EventType, timestamp: Date = Date()) {
        self.id = UUID()
        self.path = url.path
        self.fileName = url.lastPathComponent
        self.fileExtension = url.pathExtension.lowercased()
        self.timestamp = timestamp
        self.eventType = eventType
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        self.fileSizeBytes = Int64(size)
    }
}

struct DailyUsageRecord: Codable, Sendable, Identifiable {
    let id: UUID
    let path: String
    let fileName: String
    let date: Date
    var accessCount: Int
    var lastAccessTime: Date
    var firstAccessTime: Date
    var totalEvents: Int

    init(path: String, fileName: String, date: Date) {
        self.id = UUID()
        self.path = path
        self.fileName = fileName
        self.date = Calendar.current.startOfDay(for: date)
        self.accessCount = 1
        self.lastAccessTime = date
        self.firstAccessTime = date
        self.totalEvents = 1
    }

    mutating func recordAccess(at time: Date) {
        accessCount += 1
        totalEvents += 1
        lastAccessTime = max(lastAccessTime, time)
        firstAccessTime = min(firstAccessTime, time)
    }
}

struct FilePattern: Codable, Sendable, Identifiable {
    let id: UUID
    let path: String
    let fileName: String
    var avgDailyAccesses: Double
    var peakHour: Int
    var daysSinceLastAccess: Int
    var totalLifetimeAccesses: Int
    var importanceScore: Double
    var suggestedAction: SuggestedAction
    var lastEvaluated: Date

    enum SuggestedAction: String, Codable, Sendable {
        case keep, archiveSoon, archiveNow, groupAndArchive, suggestOffline
    }
}

struct FileSnapshot: Sendable {
    let url: URL
    let path: String
    let fileName: String
    let fileExtension: String
    let fileSizeBytes: Int64
    let lastAccessDate: Date
    let lastModifiedDate: Date
    let creationDate: Date
    let daysSinceLastAccess: Int

    init(url: URL) throws {
        let values = try url.resourceValues(forKeys: [
            .fileSizeKey, .contentAccessDateKey,
            .contentModificationDateKey, .creationDateKey
        ])
        self.url = url
        self.path = url.path
        self.fileName = url.lastPathComponent
        self.fileExtension = url.pathExtension.lowercased()
        self.fileSizeBytes = Int64(values.fileSize ?? 0)
        self.lastAccessDate = values.contentAccessDate ?? Date.distantPast
        self.lastModifiedDate = values.contentModificationDate ?? Date.distantPast
        self.creationDate = values.creationDate ?? Date.distantPast
        self.daysSinceLastAccess = Calendar.current.dateComponents(
            [.day], from: self.lastAccessDate, to: Date()
        ).day ?? 0
    }

    var fileSizeMB: Double { Double(fileSizeBytes) / 1_048_576.0 }
}
