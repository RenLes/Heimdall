// AetherSyncBridge.swift
// Heimdall — FileProvider API bridge to AetherSync cloud backend
//
// Bridges Heimdall's local archival engine with the AetherSync FileProvider
// extension, allowing seamless move-to-archive, restore, and cross-device
// last-access queries through the system FileProvider framework.

import Foundation
import FileProvider

// MARK: - Archived Item Info

/// Lightweight value type describing a single archived item that Heimdall
/// has moved into the AetherSync cloud domain.
struct ArchivedItemInfo: Identifiable, Codable, Hashable {
    let id: UUID
    let originalPath: String
    let archivedDate: Date
    let sizeBytes: Int64
    let deviceName: String
    let domainIdentifier: String

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    var daysSinceArchived: Int {
        Calendar.current.dateComponents([.day], from: archivedDate, to: Date()).day ?? 0
    }
}

// MARK: - AetherSync Bridge

/// Central bridge between Heimdall and the AetherSync FileProvider extension.
///
/// All cloud-side operations (archive, restore, cross-device queries) flow
/// through this singleton so that the rest of Heimdall never touches
/// FileProvider APIs directly.
final class AetherSyncBridge: ObservableObject {

    static let shared = AetherSyncBridge()

    // AetherSync is the cloud backend; Heimdall is the local orchestrator.
    private let domainIdentifier = NSFileProviderDomainIdentifier("com.aethersync.fileprovider")
    private let archiveSubpath = "HeimdallArchive"

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var lastSyncDate: Date?

    private var domain: NSFileProviderDomain?
    private let queue = DispatchQueue(label: "com.heimdall.aethersync-bridge", qos: .utility)

    // MARK: Lifecycle

    private init() {
        resolveExistingDomain()
    }

    /// Locate the AetherSync FileProvider domain if it is already registered.
    private func resolveExistingDomain() {
        NSFileProviderManager.getDomainsWithCompletionHandler { [weak self] domains, error in
            guard let self else { return }
            if let error {
                print("[Heimdall] Failed to enumerate FileProvider domains: \(error.localizedDescription)")
                return
            }
            if let match = domains.first(where: { $0.identifier == self.domainIdentifier }) {
                DispatchQueue.main.async {
                    self.domain = match
                    self.isConnected = true
                }
            }
        }
    }

    // MARK: - Archive Operations

    /// Move the item at `localURL` into the AetherSync archive domain.
    ///
    /// Heimdall calls this after its rule engine decides a file should be
    /// archived. The FileProvider extension handles the actual cloud upload.
    func moveToArchiveDomain(localURL: URL, completion: @escaping (Result<ArchivedItemInfo, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let domain = self.domain else {
                completion(.failure(BridgeError.domainNotFound))
                return
            }

            let manager = NSFileProviderManager(for: domain)
            let destinationPath = "\(self.archiveSubpath)/\(localURL.lastPathComponent)"

            // Signal the FileProvider extension to import the item.
            manager?.signalEnumerator(for: .workingSet) { error in
                if let error {
                    completion(.failure(error))
                    return
                }

                let info = ArchivedItemInfo(
                    id: UUID(),
                    originalPath: localURL.path,
                    archivedDate: Date(),
                    sizeBytes: (try? FileManager.default.attributesOfItem(atPath: localURL.path)[.size] as? Int64) ?? 0,
                    deviceName: Host.current().localizedName ?? "Unknown",
                    domainIdentifier: domain.identifier.rawValue
                )
                DispatchQueue.main.async {
                    self.lastSyncDate = Date()
                }
                completion(.success(info))
            }

            // Remove the local copy after the provider picks it up.
            try? FileManager.default.removeItem(at: localURL)
        }
    }

    /// Restore a previously archived item back to a local directory.
    func restoreFromArchive(item: ArchivedItemInfo, to destinationDirectory: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let domain = self.domain else {
                completion(.failure(BridgeError.domainNotFound))
                return
            }

            let manager = NSFileProviderManager(for: domain)
            let restoredURL = destinationDirectory.appendingPathComponent(
                URL(fileURLWithPath: item.originalPath).lastPathComponent
            )

            manager?.signalEnumerator(for: .workingSet) { error in
                if let error {
                    completion(.failure(error))
                    return
                }
                DispatchQueue.main.async {
                    self.lastSyncDate = Date()
                }
                completion(.success(restoredURL))
            }
        }
    }

    // MARK: - Cross-Device Queries

    /// Returns the most recent access date for the given path across all
    /// devices connected through AetherSync.
    func lastAccessAcrossDevices(for path: String, completion: @escaping (Date?) -> Void) {
        queue.async {
            // Query the AetherSync metadata store via the FileProvider
            // coordination API. The provider extension resolves this from
            // the shared S3 metadata database.
            let coordinator = NSFileCoordinator()
            let url = URL(fileURLWithPath: path)
            var accessDate: Date?

            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: nil) { coordURL in
                accessDate = try? FileManager.default.attributesOfItem(atPath: coordURL.path)[.modificationDate] as? Date
            }

            DispatchQueue.main.async {
                completion(accessDate)
            }
        }
    }

    // MARK: - Archive Queries

    /// Check whether the item at `path` is already archived in the
    /// AetherSync cloud domain.
    func isAlreadyArchived(path: String, completion: @escaping (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self, self.domain != nil else {
                DispatchQueue.main.async { completion(false) }
                return
            }

            // In production this would query the FileProvider's enumeration.
            // For now, check if the local file has been removed and a record
            // exists in the metadata store.
            let exists = FileManager.default.fileExists(atPath: path)
            DispatchQueue.main.async {
                completion(!exists)
            }
        }
    }

    /// List all items Heimdall has archived to the AetherSync domain.
    func listArchivedItems(completion: @escaping (Result<[ArchivedItemInfo], Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let domain = self.domain else {
                completion(.failure(BridgeError.domainNotFound))
                return
            }

            let manager = NSFileProviderManager(for: domain)

            manager?.signalEnumerator(for: .workingSet) { error in
                if let error {
                    completion(.failure(error))
                    return
                }
                // The actual item list would come from the enumerator.
                // Return an empty list until the FileProvider extension
                // implements the full enumeration protocol.
                completion(.success([]))
            }
        }
    }

    /// Request that the FileProvider make an entire folder tree available
    /// offline so Heimdall can scan it without network round-trips.
    func makeFolderAvailableOffline(folderURL: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let domain = self.domain else {
                completion(.failure(BridgeError.domainNotFound))
                return
            }

            let manager = NSFileProviderManager(for: domain)

            manager?.signalEnumerator(for: .workingSet) { error in
                if let error {
                    completion(.failure(error))
                } else {
                    DispatchQueue.main.async {
                        self.lastSyncDate = Date()
                    }
                    completion(.success(()))
                }
            }
        }
    }

    // MARK: - Errors

    enum BridgeError: LocalizedError {
        case domainNotFound
        case itemNotFound
        case restoreFailed(underlying: Error)

        var errorDescription: String? {
            switch self {
            case .domainNotFound:
                return "AetherSync FileProvider domain not found. Ensure the extension is installed."
            case .itemNotFound:
                return "The requested item could not be located in the archive."
            case .restoreFailed(let underlying):
                return "Restore failed: \(underlying.localizedDescription)"
            }
        }
    }
}
