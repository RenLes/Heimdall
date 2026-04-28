// ArchiveService.swift
// Heimdall — Actor for safe, reversible file archival
// Moves files to an archive directory and tags the original location
// via extended attributes (xattr) so they can be restored later.
// Archives individual files or entire FileCluster bundles.

import Foundation

// MARK: - ArchiveResult

struct ArchiveResult: Sendable {
    let originalPath: String
    let archivePath: String
    let fileSizeBytes: Int64
    let archivedAt: Date

    var fileSizeMB: Double { Double(fileSizeBytes) / 1_048_576.0 }
}

// MARK: - ArchiveError

enum ArchiveError: Error, LocalizedError {
    case fileNotFound(String)
    case archiveDirectoryCreationFailed(String)
    case moveFailed(source: String, destination: String, underlying: Error)
    case restoreFailed(archivePath: String, originalPath: String, underlying: Error)
    case xattrWriteFailed(String)
    case xattrReadFailed(String)
    case alreadyArchived(String)
    case restoreTargetExists(String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "File not found: \(path)"
        case .archiveDirectoryCreationFailed(let path):
            return "Failed to create archive directory: \(path)"
        case .moveFailed(let src, let dst, let err):
            return "Failed to move \(src) -> \(dst): \(err.localizedDescription)"
        case .restoreFailed(let archive, let original, let err):
            return "Failed to restore \(archive) -> \(original): \(err.localizedDescription)"
        case .xattrWriteFailed(let path):
            return "Failed to write xattr on: \(path)"
        case .xattrReadFailed(let path):
            return "Failed to read xattr from: \(path)"
        case .alreadyArchived(let path):
            return "File is already archived: \(path)"
        case .restoreTargetExists(let path):
            return "Restore target already exists: \(path)"
        }
    }
}

// MARK: - ArchiveService

actor ArchiveService {
    /// Extended attribute key used to record the archive destination on the
    /// placeholder (or to tag the archived copy with its original location).
    static let xattrKey = "com.heimdall.archivePath"

    /// Root directory where archived files are stored.
    private let archiveRoot: URL

    private let fileManager = FileManager.default

    // MARK: Initialization

    init(archiveRoot: URL? = nil) {
        if let root = archiveRoot {
            self.archiveRoot = root
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.archiveRoot = appSupport
                .appendingPathComponent("Heimdall", isDirectory: true)
                .appendingPathComponent("Archive", isDirectory: true)
        }
    }

    // MARK: - Archive a Single File

    /// Move a file to the archive directory and tag it with an xattr.
    /// Returns an `ArchiveResult` describing what was archived.
    @discardableResult
    func archiveFile(at url: URL) async throws -> ArchiveResult {
        let sourcePath = url.path

        guard fileManager.fileExists(atPath: sourcePath) else {
            throw ArchiveError.fileNotFound(sourcePath)
        }

        // Ensure archive directory exists
        let destinationDir = archiveRoot
            .appendingPathComponent(dateDirectoryName(), isDirectory: true)
        try ensureDirectory(at: destinationDir)

        // Build unique archive file name
        let archiveURL = uniqueArchiveURL(for: url, in: destinationDir)

        // Get file size before move
        let attrs = try fileManager.attributesOfItem(atPath: sourcePath)
        let fileSize = (attrs[.size] as? Int64) ?? 0

        // Perform the move
        do {
            try fileManager.moveItem(at: url, to: archiveURL)
        } catch {
            throw ArchiveError.moveFailed(source: sourcePath, destination: archiveURL.path, underlying: error)
        }

        // Tag the archived file with its original path via xattr
        try setXattr(key: Self.xattrKey, value: sourcePath, on: archiveURL)

        let result = ArchiveResult(
            originalPath: sourcePath,
            archivePath: archiveURL.path,
            fileSizeBytes: fileSize,
            archivedAt: Date()
        )

        print("[Heimdall:ArchiveService] Archived: \(url.lastPathComponent) (\(result.fileSizeMB.formatted(.number.precision(.fractionLength(1)))) MB)")
        return result
    }

    // MARK: - Archive a Cluster

    /// Archive all files in a `FileCluster`, returning results for each.
    func archiveCluster(_ cluster: FileCluster) async throws -> [ArchiveResult] {
        var results: [ArchiveResult] = []

        for file in cluster.files {
            let url = URL(fileURLWithPath: file.path)
            do {
                let result = try await archiveFile(at: url)
                results.append(result)
            } catch ArchiveError.fileNotFound {
                // File may have been moved/deleted since clustering; skip.
                print("[Heimdall:ArchiveService] Skipping missing file: \(file.path)")
                continue
            }
        }

        let totalMB = results.reduce(0.0) { $0 + $1.fileSizeMB }
        print("[Heimdall:ArchiveService] Archived cluster '\(cluster.name)': \(results.count)/\(cluster.files.count) files, \(totalMB.formatted(.number.precision(.fractionLength(1)))) MB total")

        return results
    }

    // MARK: - Restore

    /// Restore an archived file back to its original location.
    func restoreFile(originalPath: String, archivePath: String) async throws {
        let archiveURL = URL(fileURLWithPath: archivePath)
        let originalURL = URL(fileURLWithPath: originalPath)

        guard fileManager.fileExists(atPath: archivePath) else {
            throw ArchiveError.fileNotFound(archivePath)
        }

        guard !fileManager.fileExists(atPath: originalPath) else {
            throw ArchiveError.restoreTargetExists(originalPath)
        }

        // Ensure the original parent directory exists
        let parentDir = originalURL.deletingLastPathComponent()
        try ensureDirectory(at: parentDir)

        do {
            try fileManager.moveItem(at: archiveURL, to: originalURL)
        } catch {
            throw ArchiveError.restoreFailed(archivePath: archivePath, originalPath: originalPath, underlying: error)
        }

        // Remove the xattr from the restored file
        removeXattr(key: Self.xattrKey, from: originalURL)

        print("[Heimdall:ArchiveService] Restored: \(originalURL.lastPathComponent) -> \(originalPath)")
    }

    // MARK: - Xattr Helpers

    /// Read the original-path xattr from an archived file.
    func readOriginalPath(from archiveURL: URL) throws -> String {
        guard let value = getXattr(key: Self.xattrKey, from: archiveURL) else {
            throw ArchiveError.xattrReadFailed(archiveURL.path)
        }
        return value
    }

    /// List all archived files in the archive root, returning (archivePath, originalPath) pairs.
    func listArchivedFiles() -> [(archivePath: String, originalPath: String)] {
        var results: [(String, String)] = []

        guard let enumerator = fileManager.enumerator(
            at: archiveRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return results }

        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true
            else { continue }

            if let original = getXattr(key: Self.xattrKey, from: fileURL) {
                results.append((fileURL.path, original))
            }
        }

        return results
    }

    // MARK: - Private Helpers

    private func dateDirectoryName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private func uniqueArchiveURL(for source: URL, in directory: URL) -> URL {
        let baseName = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var candidate = directory.appendingPathComponent(source.lastPathComponent)
        var counter = 1

        while fileManager.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(baseName)_\(counter)" : "\(baseName)_\(counter).\(ext)"
            candidate = directory.appendingPathComponent(name)
            counter += 1
        }

        return candidate
    }

    private func ensureDirectory(at url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            do {
                try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            } catch {
                throw ArchiveError.archiveDirectoryCreationFailed(url.path)
            }
        }
    }

    // MARK: - Low-Level Xattr

    private func setXattr(key: String, value: String, on url: URL) throws {
        let data = Data(value.utf8)
        let result = data.withUnsafeBytes { buffer in
            setxattr(url.path, key, buffer.baseAddress, buffer.count, 0, 0)
        }
        guard result == 0 else {
            throw ArchiveError.xattrWriteFailed(url.path)
        }
    }

    private func getXattr(key: String, from url: URL) -> String? {
        let length = getxattr(url.path, key, nil, 0, 0, 0)
        guard length > 0 else { return nil }

        var data = Data(count: length)
        let result = data.withUnsafeMutableBytes { buffer in
            getxattr(url.path, key, buffer.baseAddress, length, 0, 0)
        }
        guard result > 0 else { return nil }

        return String(data: data, encoding: .utf8)
    }

    private func removeXattr(key: String, from url: URL) {
        removexattr(url.path, key, 0)
    }
}
